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

A disposable Firefox worker carrying the user's REAL logged-in identity (full
profile clone), rendered as a genuine window on a fake in-memory monitor (no
headless tells), with velocity discipline enforced IN-TOOL. Never launch or
attach anything to the user's personal browser.

## Launch (one command)

```bash
ff-auto-launch.sh            # profile auto-detected; Xvfb real-window mode
```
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

## Pacing & tripwires are ENFORCED by the tool — cooperate with them

- Every top-level navigation to a domain is held 3–8s (driver-transparent:
  pages just load slower — don't fight it, plan timeouts accordingly).
- Budget: ~25 page loads per domain per 12h, UNION-counted across all
  workers. Over budget → domain frozen 6h.
- Tripwire: 403/429/503 walls or challenge pages ("Just a moment…",
  press-and-hold) freeze the domain for hours and notify the user.
- **If a page titled `FF-AUTO GATE` appears: the domain is frozen — STOP it.**
  That is the tripwire firing, not an error. The gate page embeds the state
  JSON (reason, frozen-until). Its "continue anyway" link is a logged manual
  override for false positives ONLY — never a way to push through a real
  block.
- Live state: `curl http://127.0.0.1:2827/status` (frozen domains, budgets,
  assignments, events).
- On a challenge, the worker projects itself onto the user's screen by itself
  (CAPTCHA handoff); the user solves it manually. **NEVER auto-solve.**
- Config: `~/.config/browser-automata/pacing.json` (unlimited-domain list,
  gaps, budgets).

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

## Standing rules

- Never restart/attach the user's personal Firefox; the worker is separate.
- Prefer ONE deep page (JSON-LD, `__NEXT_DATA__`, products.json) over ten
  shallow ones.
- Respect the gate; switch domains instead of pushing budgets.
- Logs: `journalctl --user -u ff-auto-worker` (worker), `/tmp/ff-auto-guardian.log`
  (pacing/tripwires). Full manual: `docs/operations.md`.
