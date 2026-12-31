# browser-automata — reference (architecture, quirks, internals)

Read when something misbehaves, when changing the code, or before answering
"how does X work". SKILL.md covers daily operation; this is the deep manual.

## What it is (positioning)

A personal stealth browser-automation stack for Claude Code: a disposable
Firefox worker carrying the user's REAL logged-in identity — a full clone of
the real profile (cookies, localStorage, IndexedDB, history, extensions) —
driven through the `firefox-devtools` MCP.

The deliberate tradeoff: the tool shows the user's *real* fingerprint and
*real* accumulated trust (months of cookies and history) to harvest trust from
bot filters. This is the OPPOSITE of anti-detect browsers (Camoucat etc.),
which show a fresh spoofed identity per launch. Unbeatable for "automate MY
accounts on hostile sites"; the wrong tool for anonymous/multi-identity work.

Why Firefox: the driver is Marionette/BiDi — no CDP, so the entire
CDP-detection class (Runtime.enable leaks, devtools-protocol tells that
Patchright/rebrowser-patches chase) simply does not exist here.

## The four detection nets, and where this tool stands

1. **Where you connect from** (IP reputation/volume) → addressed by
   tool-enforced pacing + budgets + tripwires (net "IP blocking" is mostly
   volume blocking).
2. **What the browser looks like** (fingerprint; headless tells) → real
   profile inheritance + real-window rendering on Xvfb (no headless mode by
   default) + `navigator.webdriver=false` in the page realm + loopback
   debug-port probe cancellation.
3. **How you behave** (input/timing patterns) → `ff-humanize.py` real
   OS-level input (XTEST), curved paths, typing jitter, eased scrolling.
4. **What they remember** (cookies/trust; challenges) → sticky daily clone
   (one returning browser), tripwire freeze-and-back-off, human-only CAPTCHA
   handoff.

## Components and data flow

```
ff-auto-launch.sh ─┬─ ff-auto-profiles.sh     (find the real profile)
                   ├─ ff-auto-ensure-build.sh (download/swap Firefox under FF_DATA)
                   ├─ clone (sticky daily) → $FF_DATA/clones/w1..
                   ├─ ff-auto-display.sh      (Xvfb per slot, provisioned w/o root)
                   ├─ ff-auto-guardian.py     (127.0.0.1:2827 — shared state)
                   └─ ff-auto-worker.sh       (launch + stealth ext + window rect)
                                              │
the firefox-devtools MCP ── marionette :2828 ─┤ per slot: 2828/2838/2848/2858
ff-humanize.py ── xdotool → Xvfb display ─────┘ displays  :99/:98/:97/:96
mctl.py ── raw Marionette CLI (health, addons, rect, exec)

extension/ (MV2, injected per-slot with slot.js):
  stealth.js   document_start — navigator.webdriver=false in the PAGE realm
  background.js loopback webRequest cancel (debug-port probes), exemptions
  pacing.js    THE GATE: per-domain varied 3-8s gaps by request suspension
               (async blocking webRequest — Firefox-only, still works ≥Fx161),
               25/12h sliding budget, freeze + guardian push, redirect-gate
               fallback if suspension is unavailable
  tripwire.js  document_idle challenge-DOM detection ("Just a moment...",
               cf-challenge elements, short-body marker text)
  gate.html    machine-readable freeze/wait page the driver lands on
```

`FF_HOME` = the repo (script-relative; moves with the plugin).
`FF_DATA` = `${CLAUDE_PLUGIN_DATA:-~/.local/share/browser-automata}` — Firefox
builds (`firefox/<ver>` + `firefox-current` symlink), clones, seed profile,
local Xvfb. Plugin uninstall wipes `CLAUDE_PLUGIN_DATA`, i.e. the identity
clones — that is intentional.

## Worker slots

| slot | marionette | BiDi | Xvfb | unit / MCP |
|---|---|---|---|---|
| w1 | 2828 | 9222 | :99 | ff-auto-worker / firefox-devtools |
| w2 | 2838 | 9232 | :98 | ff-auto-worker-w2 / firefox-devtools-w2 |
| w3 | 2848 | 9242 | :97 | ... |
| w4 | 2858 | 9252 | :96 | ... |

BiDi port is a CLI arg; the MARIONETTE port is profile-pref driven (Firefox
ignores `--marionette-port`) — non-default slots get `user_pref("marionette.port",
N)` written into their clone's `user.js`. Slot-scoped worker killing matches
`--profile <clone>` in the process cmdline, then checks the exe resolves into
the current build dir.

## Guardian (127.0.0.1:2827)

- `GET /status` — slots alive (TCP probe), assignments, frozen domains,
  pacing mode, event ring. **This is the AI-facing surface.**
- `POST /event` — extensions push pacing state + events (worker-tagged);
  guardian UNION-merges nav counts (two workers cannot double-spend a budget)
  and echoes merged state for the extension to re-merge on boot (freezes
  survive worker relaunches).
- `POST /assign {domain}` — sticky least-loaded slot assignment.
- `POST /unfreeze`, `POST /handoff-back` — admin (curl).
- POSTs accepted only from `moz-extension://` origins or Origin-less local
  curl; the extension also cancels page→loopback requests.
- Orchestration: challenge on slot N → `ff-auto-handoff.sh to-screen N`
  (worker relaunches VISIBLE, same clone/ports/stealth); cleared → back to
  Xvfb. Debounced ≥60s on screen, ≤2/hour. NEVER auto-solves.

## Known quirks (each one verified the hard way)

- Marionette `ExecuteScript` runs in a privileged sandbox (Xray wrappers) —
  verify page-realm values via `window.wrappedJSObject`. `mctl.py exec`
  wraps scripts as `return (<expr>)` — pass EXPRESSIONS, not statements.
- A Gmail interstitial once wedged the MCP connection — relaunch the worker
  (`ff-auto-worker.sh xvfb 1`).
- `cookies.sqlite-shm` may not exist mid-write: copy `.sqlite` + `-wal`, never
  `&&`-chain those copies.
- No window manager on Xvfb: `xdotool windowfocus` (never `--sync`) before
  typing; clicks deliver via XTEST regardless. Firefox also exposes a 10x10
  hidden utility window — ff-humanize picks the LARGEST firefox window.
- xdotool (3.2016) has NO global `-display` flag — set the DISPLAY env var.
  `search` uses POSIX regex only.
- Firefox ignores `--marionette-port`; bare `--remote-debugging-port` always
  means 9222 — pass the port explicitly per slot.
- The extension suspends paced navigations 3–8s: driver `navigate` calls are
  simply slower; MCP default timeouts are fine.
- `profiles.ini` has two formats in the wild (`[Install*]` new, `[ProfileN]
  Default=1` legacy/snap); the helper parses both and picks the
  most-recently-used profile by places/cookies mtime.
- `LastVersion` in compatibility.ini carries a `_buildid` suffix — strip it
  before building download URLs.
- Temporary extensions get fresh storage per install — durable pacing state
  must live in the guardian, not the extension.
- macOS: no X server (launcher auto-falls back to windowed); humanize needs
  xdotool → Linux/WSL only for now (cliclick support is roadmap).

## Config

`~/.config/browser-automata/pacing.json`:
```json
{ "pacing": {
    "min_gap_ms": 3000, "max_gap_ms": 8000, "global_gap_ms": 1500,
    "budget": 25, "window_hours": 12,
    "cooldown_http_hours": 3, "cooldown_challenge_hours": 12,
    "cooldown_budget_hours": 6,
    "unlimited": ["google.com", "github.com", "..."] } }
```
`unlimited` = domains where you are an authenticated first-party user and
paging around is normal human behavior (webmail, code hosting...).

## Platform support

| | Linux | WSL2 | macOS |
|---|---|---|---|
| profile clone + pacing + tripwires | ✅ | ✅ (Windows profile via /mnt/c) | ✅ |
| real-window hidden render (Xvfb) | ✅ | ✅ | — (windowed fallback) |
| humanized input | ✅ xdotool | ✅ | roadmap (cliclick) |
| CAPTCHA handoff | ✅ | ✅ | ✅ (notify + windowed) |

Firefox build download covers linux-x86_64 and macos-aarch64 (override with
`FF_PLATFORM`). Linux-aarch64: check availability on Mozilla's ftp for your
version. aarch64 macs only; Intel macs set `FF_PLATFORM=macos-x86-64` if
Mozilla ships it.
