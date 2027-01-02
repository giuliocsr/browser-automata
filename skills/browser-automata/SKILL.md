---
name: browser-automata
description: Launch and drive the user's stealthed authenticated Firefox worker (browser-automata)
  for any browser automation, scraping, or logged-in web flow. Use whenever browser work is
  needed — before reaching for any other browser tool. Covers launch, the firefox-devtools MCP
  connection, pacing/tripwire discipline, humanized input, multi-worker, and teardown.
when_to_use: browser automation, scraping, web flow, logged-in session, firefox worker,
  bot detection, humanized input, multiple workers
allowed-tools: Bash(ff-auto-launch.sh*), Bash(ff-auto-multi.sh*), Bash(ff-auto-stop.sh*),
  Bash(ff-auto-status.sh*), Bash(ff-auto-test.sh*), Bash(ff-humanize.py*), Bash(mctl.py*),
  Bash(curl http://127.0.0.1:2827/*), mcp__firefox-devtools__*
---

# browser-automata — operating the user's Firefox twin

## The canonical loop (this is ALL you normally do)

1. `ff-auto-launch.sh` — one bash command.
2. Drive and inspect EVERYTHING through the firefox-devtools MCP
   (navigate, snapshot, evaluate, click). No shell needed.
3. `curl http://127.0.0.1:2827/status` when you want telemetry (one command,
   like reading a gauge).
4. Captcha: do nothing — the product pops ONE notification, puts the window
   on the user's screen, and resumes the worker after the solve. You simply
   reconnect/list pages via the MCP when it returns.
5. `ff-auto-stop.sh` when done.

Drop to shell/xdotool ONLY to debug a broken run (worker died, handoff
misfired) — if that happens, fix the bug in the repo instead of repeating
the workaround.

A disposable Firefox worker carrying the user's REAL logged-in identity (full
profile clone), rendered as a genuine window on a fake in-memory monitor (no
headless tells), with full velocity telemetry and a human captcha handoff. Never launch or
attach anything to the user's personal browser.

## Launch (one command)

```bash
ff-auto-launch.sh            # profile auto-detected; Xvfb real-window mode
```

**Concurrent sessions — CRITICAL, read this before launching:**

The launcher auto-detects free slots: if another Claude session already
holds slot 1, yours gets slot 2 (own clone, own ports, own Xvfb display).
**But the firefox-devtools MCP defaults to port 2828 (slot 1)** — if
another session is running, YOUR MCP will connect to THEIR worker and
steal their marionette session (and vice versa). This is the #1 source
of "EOF: worker connection lost" and mysterious session drops.

**Rules for concurrent sessions:**
1. Run `ff-auto-launch.sh` — note the slot number and port it gives you
2. For ALL `mctl.py` calls: pass `--port <your-port>` (or rely on the
   auto-detected port from `/tmp/ff-auto-my-port`, which the launcher
   wrote for you)
3. For MCP: if you are NOT on slot 1, do NOT use the default
   firefox-devtools MCP — use mctl exclusively, or start a session-scoped
   MCP instance with `--marionettePort <your-port>`
4. Pin a slot with `FF_SLOT=N` if you need a specific one
5. Stop only your own slot: `ff-auto-worker.sh xvfb <your-slot>` replaces
   it; `ff-auto-multi.sh down` stops ALL slots (only if you own them all)
- Requires the user's Firefox profile (snap/deb/flatpak/WSL auto-detected).
  No profile yet? `ff-auto-launch.sh --fresh-profile` (visible session to log
  in / import from Chrome) — then a normal launch.
- Flags: `--windowed` (visible) · `--headless` (avoid) · `--fresh` (re-clone)
  · `--watchdog` (long unattended runs) · `--profile <dir>`.
- Exit codes: 0 ok · 1 no profile / clone unrecoverable (close Firefox, re-run)
  · 2 launch failed · 3 stealth failed (**do NOT scrape**) · 4 build failed.
- First run downloads Firefox (~100MB) + provisions Xvfb without root.

Then connect the `firefox-devtools` MCP (already registered by the plugin;
connects to marionette :2828). Verify before serious work: `ff-auto-test.sh`.

## Telemetry & tripwires — the tool LISTENS, never self-limits

- **Observe mode (default, user policy)**: every navigation is counted per
  domain, every 403/429/503 wall and challenge page is DETECTED and
  reported — but nothing is ever delayed or blocked. The site decides what
  is bot behavior; the tool reports what it sees.
- Live state: `curl http://127.0.0.1:2827/status` — per-domain load counts,
  events, frozen domains (only in enforce mode), assignments, and the
  **captcha playbook** (below).
- Opt-in enforcement (self-gating gaps/budgets/freezes) exists via
  `"enforce": true` in `~/.config/browser-automata/pacing.json` — off by
  default; do not turn it on unless the user asks.

### CAPTCHA playbook — which handoff a challenge needs (hardcoded, proven live)

Read `captcha_playbook` from the guardian status. Summary:

- **reveal** (automation may stay attached): reCAPTCHA v2/v3, hCaptcha,
  Cloudflare "Just a moment" clearance interstitials. The worker projects
  itself windowed on the user's screen; the user solves; automation
  continues and can even submit afterward.
- **clean window** (automation MUST be absent): interactive Turnstile on
  port-paranoid sites (4chan class) — these detect the marionette/BiDi
  loopback ports and loop forever even with perfect stealth. The guardian
  escalates REPEATED challenges automatically to
  `ff-auto-solvewindow.sh`: same profile, no ports, no extension, no
  driver. The user solves AND presses submit there; the driven worker
  auto-resumes with everything earned (cookies/clearances persist).
- **NEVER auto-solve** any challenge.

### Notifications (user policy)

Exactly ONE desktop notification exists: "CAPTCHA — solve it in the
window", each time a captcha is detected and a window is spawned. Nothing
else pops up; tripwires and budgets only log (see /status).

## Humanized input (use it on hostile sites)

`ff-humanize.py` injects REAL OS input into the worker's X window (xdotool):
curved mouse paths with overshoot, per-key typing delays with occasional
typos, eased scrolling, reading pauses.

Coordinate mapping (compute via the MCP):
1. `evaluate_script`: `[window.mozInnerScreenX, window.mozInnerScreenY,
   window.devicePixelRatio]` and the element's `getBoundingClientRect()`.
2. screen_x = mozInnerScreenX + clientX * dpr (same for y; Xvfb dpr=1).
3. `ff-humanize.py click X Y` / `move` / `type "text"` / `scroll N` /
   `pause` (see `--help`; runs on display :99 = worker 1).

Prefer the MCP's UID-based click/fill for ordinary sites; use humanize when
input fingerprints plausibly matter.

## Multiple workers (throughput; same IP, shared budget)

```bash
ff-auto-multi.sh up 2          # two workers: marionette 2828 + 2838, displays :99 + :98
ff-auto-multi.sh assign <domain>   # sticky domain->slot (cookies stay warm per worker)
ff-auto-multi.sh mcp [--install]  # registers firefox-devtools-w2/w3/w4 MCP entries
ff-auto-multi.sh status / down [--wipe]
```
Assign a domain to one worker and keep it there.

## Teardown

```bash
ff-auto-stop.sh               # stops everything; KEEPS today's clones (sticky daily identity)
ff-auto-stop.sh --wipe        # also deletes the clones (they hold the user's full identity!)
```


## Deep-inspection API (in every page, injected by the extension)

Call these via MCP evaluate_script when you need MORE than the DOM:

- `await window.__baInspect(selector?, depth?)` — DOM report from INSIDE
  every iframe, including **cross-origin** ones (payment widgets, embedded
  apps) that evaluate_script cannot reach. Returns one report per frame:
  origin, URL, title, element tree, all form fields (name/type/value/
  visibility), and links.
- `await window.__baCookies(domain?)` — the full cookie jar including
  **HttpOnly** cookies (invisible to all page JS). Use for auth-state
  debugging: are we logged in, is the session token present/expiring.
- Guardian events include `handoff` entries, so the timeline shows when a
  captcha window opened/closed even while the MCP was disconnected.

These are the only three things the tool knows that the MCP cannot see
by itself; everything else is already covered by snapshots, evaluate,
network and console tools.

## Standing rules

- Never restart/attach the user's personal Firefox; the worker is separate.
- Prefer ONE deep page (JSON-LD, `__NEXT_DATA__`, products.json) over ten
  shallow ones.
- Back off yourself at the first sign of a block (the tool reports it;
  the judgment stays yours).
- Logs: `journalctl --user -u ff-auto-worker` (worker), `/tmp/ff-auto-guardian.log`
  (pacing/tripwires). Full manual: `docs/operations.md`.
