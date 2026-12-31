# Operations manual

Everything an operator (you, or the AI session driving the worker) needs day
to day. Architecture rationale lives in [architecture.md](architecture.md).

## Daily driver

```bash
ff-auto-launch.sh            # launch worker 1 (profile auto-detected)
ff-auto-test.sh              # end-to-end verify (run BEFORE connecting the MCP)
ff-auto-status.sh            # health at a glance
ff-auto-stop.sh              # stop (keeps today's clone)  |  --wipe (deletes)
```

First launch downloads Firefox (~100MB) and provisions Xvfb (no root) —
expect a few extra minutes. Subsequent launches reuse the sticky clone
(~15s) until it is 24h old.

### Flags

| flag | effect |
|---|---|
| `--windowed` | worker visible on the real display |
| `--headless` | force headless mode (headless tells return — avoid) |
| `--fresh` | re-clone the identity now |
| `--watchdog` | auto-revive the worker every 15s (long unattended runs) |
| `--no-sync` | skip Firefox build version check |
| `--profile <dir>` | clone this profile instead of the auto-detected one |
| `--fresh-profile` | bootstrap a seed identity: visible session to log in / import from Chrome; later launches clone it |

`FF_PROFILE`, `FF_DATA`, `FF_STICKY_HOURS`, `FF_XVFB_SIZE`, `FF_PLATFORM`
environment overrides exist for all of the above.

### Exit codes (launcher)

`0` ok · `1` no profile found, or live clone unrecoverable (close personal
Firefox, re-run) · `2` launch failed · `3` stealth failed — **do not scrape**
· `4` Firefox build provisioning failed.

## Driving the worker

Connect the `firefox-devtools` MCP (`--connect-existing`, marionette :2828 —
the plugin registers it). The MCP holds the single marionette session while
connected; its `--idleTimeout` (default 1800s) releases it so the CLI tools
below can interleave.

CLI probes (no MCP needed):

```bash
mctl.py status                       # deep liveness (round-trip, not just TCP)
mctl.py navigate <url> [wait]        # navigate
mctl.py exec <file.js|->             # evaluate an EXPRESSION in the page
mctl.py health                       # stealth + pacing self-test
```

Humanized input (worker 1 runs on display :99):

```bash
ff-humanize.py click 962 900         # curved move + focus + press
ff-humanize.py type "hello world"
ff-humanize.py scroll 5              # eased notches; negative = up
ff-humanize.py pause                 # reading pause 1.5–7s
ff-humanize.py window                # diagnose the target window
```
Coordinates: MCP-evaluate `[window.mozInnerScreenX, window.mozInnerScreenY]`,
add the element's client coords (dpr=1). See `ff-humanize.py --help`.

## Pacing state and tripwires

```bash
curl http://127.0.0.1:2827/status
```
Shows: slots + liveness, domain→slot assignments, frozen domains (with
reasons and until-when), window load counts, pacing mode, the last events.

When a navigation lands on the **`FF-AUTO GATE`** page: the domain is frozen
(budget blown / 403-429 wall / challenge detected). The correct action is to
stop working that domain. The gate's "continue anyway" link clears the freeze
(a logged override) — use only for certain false positives:

```bash
curl -X POST -H 'Content-Type: application/json' \
     -d '{"domain":"example.com"}' http://127.0.0.1:2827/unfreeze
```

Config: `~/.config/browser-automata/pacing.json`
```json
{ "pacing": {
    "min_gap_ms": 3000, "max_gap_ms": 8000, "global_gap_ms": 1500,
    "budget": 25, "window_hours": 12,
    "cooldown_http_hours": 3, "cooldown_challenge_hours": 12,
    "cooldown_budget_hours": 6,
    "unlimited": ["google.com", "github.com"] } }
```
`unlimited` = domains where you are an authenticated first-party user and
paging around is normal (webmail, accounts, code hosting) — gaps and budgets
do not apply there.

### CAPTCHA handoff

When a challenge trips, the affected worker makes itself **visible on your
screen** and a desktop notification appears. Solve it by hand, once — when
the page clears, the worker hides itself again automatically. Nothing is
ever auto-solved. If a handoff misfires: `ff-auto-worker.sh xvfb 1` puts
worker 1 back, or `curl -X POST -d '{"slot":1}' .../handoff-back`.

Preferred (same-session) variant: run the worker `FF_OFFSCREEN=1
ff-auto-worker.sh windowed 1` — windowed on the real display but parked
offscreen. The handoff then just moves the window into view: no restart,
the live page state (mounted captcha, filled form) carries over, and the
human takes over the exact session the driver had. Sites that gate their
captcha on a real user gesture still need `ff-humanize.py` for the
button press.

## Multiple workers

```bash
ff-auto-multi.sh up 2 [--watchdog] [--fresh] [--windowed|--headless]
ff-auto-multi.sh status
ff-auto-multi.sh assign <domain>        # sticky domain→slot routing
ff-auto-multi.sh mcp [--install]        # firefox-devtools-w2.. MCP registrations
ff-auto-multi.sh down [--wipe]
```
Slots: w1 2828/:99 · w2 2838/:98 · w3 2848/:97 · w4 2858/:96. Per-worker MCP:
`npx @mozilla/firefox-devtools-mcp --connect-existing --marionettePort <port>`.
The pacing budget is union-merged across slots; assignments keep a domain's
cookies warm on one worker. Throughput only — same IP, detection posture
unchanged.

## Prove it works (head-to-head suite)

`./tests/run-showcase.sh` runs the five vanilla-vs-browser-automata
contrast tests documented in [tests/README.md](../tests/README.md) —
same Firefox build both sides, exit non-zero if any advantage is not
demonstrated.

## Troubleshooting

| symptom | meaning / fix |
|---|---|
| exit 3, "stealth failed" | worker up but unstealthed — **do not scrape**; check `journalctl --user -u ff-auto-worker` |
| `marionette never came up` | stale profile lock after a hard kill — worker.sh clears locks, but check the log; worst case remove `<clone>/lock` `.parentlock` |
| MCP connected, `mctl` says EOF | the MCP holds the single marionette session — use the MCP's own tools, or wait for its idle timeout |
| worker wedged (page hang) | relaunch the slot: `ff-auto-worker.sh xvfb 1` |
| pacing "NOT ENFORCED" in health | extension not gating — check guardian log, then relaunch |
| `FF-AUTO GATE` everywhere for a domain you own | false positive or a real block — read the gate JSON, then unfreeze via curl if certain |
| Xvfb won't start | see `/tmp/ff-auto-xvfb.log`; provisioning needs apt + network once |
| Firefox download 404 | your platform dir name differs — set `FF_PLATFORM` (see ensure-build error text) |
| Turnstile captcha "stuck looping" | WebGL context-loss loop when the worker runs windowed under the systemd user unit on the real display (stable on Xvfb) — open issue; classic captchas (reCAPTCHA v2) are unaffected |

## Logs

- worker: `journalctl --user -u ff-auto-worker` (+ `ff-auto-worker-wN`), `/tmp/ff-auto-worker*.log`
- guardian/pacing: `journalctl --user -u ff-auto-guardian`, `/tmp/ff-auto-guardian.log`
- Xvfb: `/tmp/ff-auto-xvfb.log`

## Privacy and teardown

Profile clones hold your **complete browser identity**. They live under
`FF_DATA` only, are reused for at most 24h, and are wiped by
`ff-auto-stop.sh --wipe` — or automatically when the plugin is uninstalled
(`${CLAUDE_PLUGIN_DATA}` is removed). On shared machines, wipe after use.
