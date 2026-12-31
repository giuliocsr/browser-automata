# Architecture

## The idea in one paragraph

Most "stealth" automation fights fingerprinting: mint a fresh fake identity
per launch, spoof everything, rotate. browser-automata inverts it: clone the
user's **real** daily Firefox profile into a disposable worker, render it as a
**real window** on an in-memory monitor, and drive it through Firefox's native
protocol (Marionette/BiDi — no CDP). To the site, this is the same browser
that has been visiting for months, on a normal desktop. The engineering effort
goes not into spoofing, but into *not acting like a bot*: enforced pacing,
tripwires that back off at the first sign of trouble, and OS-level humanized
input.

## Detection model: the four nets

| net | what sites check | our answer |
|---|---|---|
| 1. where you connect from | IP reputation, request volume | tool-enforced 3–8s varied gaps + per-domain budgets + tripwire freezes ("IP blocking" is mostly volume blocking) |
| 2. what the browser looks like | fingerprint, headless tells | real profile inheritance; real-window Xvfb rendering (default mode is not headless); `navigator.webdriver=false` in the page realm; loopback debug-port probe cancellation |
| 3. how you behave | input/timing patterns | `ff-humanize.py` — XTEST OS input: bezier paths w/ overshoot, per-key delays, typos+correction, eased scroll |
| 4. what they remember | cookies/trust, challenges | sticky daily clone (a returning browser); tripwire freeze; human-only CAPTCHA handoff |

## Component map

```
FF_HOME (repo / plugin dir)                FF_DATA (~/.local/share/browser-automata
  bin/ff-auto-launch.sh                      or ${CLAUDE_PLUGIN_DATA})
  bin/ff-auto-multi.sh                         firefox/<ver>/ + firefox-current -> build
  bin/ff-auto-worker.sh    ── launch ──────▶  clones/w1..w4  (sticky daily clones)
  bin/ff-auto-display.sh   ── Xvfb :99..      seed-profile/  (--fresh-profile identity)
  bin/ff-auto-guardian.py  ── :2827           xvfb/          (rootless Xvfb provision)
  bin/ff-humanize.py, mctl.py
  extension/ (MV2 source, injected per-slot with slot.js)
```

### Launch flow (single worker)

1. `ff-auto-profiles.sh` finds the real profile: parses `profiles.ini` in both
   formats (new `[Install*]`, legacy `[ProfileN] Default=1` used by snap),
   across snap / native / flatpak / WSL `/mnt/c` roots, then picks the
   **most recently used** candidate by `places.sqlite`/`cookies.sqlite` mtime.
2. `ff-auto-ensure-build.sh` provisions the version-matched Firefox build
   under `FF_DATA` (profile's `compatibility.ini` → official Mozilla tarball →
   `firefox-current` symlink swap; old builds pruned). Version mismatch
   silently breaks BiDi/Marionette, which is why this is automatic.
3. Clone with **sticky-daily** semantics: reuse `<24h`, else full tar clone
   (caches and session-restore excluded — restoring dozens of tabs is what
   kills Marionette under load). Live-mode clones get a **SQLite coherence
   pass**: every DB integrity-checked and WAL-checkpointed; torn pairs
   re-copied from the live source with movement detection; auth-critical DBs
   that still fail abort the launch. Reuse gets a cheap WAL checkpoint.
4. The **guardian** starts on 127.0.0.1:2827 (systemd user unit, journald).
5. `ff-auto-display.sh` starts the slot's Xvfb (provisioned without root via
   `apt download` + `dpkg -x` when the system has none).
6. `ff-auto-worker.sh` launches the worker: transient systemd user unit (own
   cgroup — immune to shell/sandbox teardown), real-window mode on Xvfb,
   marionette + BiDi ports per slot, then installs the extension via raw
   Marionette (`Addon:Install`) from a per-slot copy with the slot number
   injected, and sizes the window.
7. Health probe (`mctl.py health`): `navigator.webdriver === false` **in the
   page realm** (Marionette's sandbox always reports the native value — Xray
   wrappers; `window.wrappedJSObject` crosses into what sites actually see)
   plus a pacing self-test (two quick navigations to a paced domain must be
   held).

### Ports and slots

| slot | marionette | BiDi | Xvfb | systemd unit | MCP name |
|---|---|---|---|---|---|
| w1 | 2828 | 9222 | :99 | ff-auto-worker | firefox-devtools |
| w2 | 2838 | 9232 | :98 | ff-auto-worker-w2 | firefox-devtools-w2 |
| w3 | 2848 | 9242 | :97 | ff-auto-worker-w3 | firefox-devtools-w3 |
| w4 | 2858 | 9252 | :96 | ff-auto-worker-w4 | firefox-devtools-w4 |

BiDi takes an explicit `--remote-debugging-port <n>` (the bare flag always
means 9222 and collides across slots). Marionette's port cannot be set from
the CLI (Firefox ignores `--marionette-port`) — non-default slots get
`user_pref("marionette.port", N)` written into their clone's `user.js`.
Workers are killed per-slot by matching `--profile <clone-dir>` in the process
cmdline, double-checked against the exe's resolved build directory — never by
name, so the user's personal Firefox is untouchable.

## The pacing gate (extension/)

MV2 extension, injected per launch. Background scripts: `slot.js`
(identity), `background.js`, `pacing.js`.

- **Gaps**: `onBeforeRequest` (blocking) sees every top-level navigation;
  per-domain varied 3–8s since the last one, plus a small global floor.
  Enforcement is **request suspension** — the listener returns a Promise that
  resolves after the wait (Firefox-only async blocking webRequest; verified
  working ≥ Fx 161). The driver simply sees a slower page. A boot-time
  capability probe measures whether suspension actually holds; if not, the
  gate falls back to redirecting to `gate.html` for the wait. Suspensions are
  hard-capped at 12s so a bug can never wedge navigation forever.
- **Budget**: sliding window of main_frame timestamps per domain
  (25 / 12h default). Over budget → freeze (6h default).
- **Tripwire**: `onHeadersReceived` 403/429/503 → freeze (3h);
  `tripwire.js` (content, document_idle, top frame) detects challenge DOMs —
  strong Cloudflare elements always trip; text markers on the title always,
  on the body only when the body is short (challenge pages are tiny) → freeze
  (12h). The frozen domain's own pages may still reload (so a solve can
  happen); driver-initiated navigations land on the gate page.
- **Gate page** (`gate.html`): machine-readable JSON (domain, reason,
  frozen-until) + a logged manual-override link for false positives.
- **State**: `storage.local` (ephemeral per temporary-install) mirrored to the
  guardian, which **union-merges** nav counts across workers and echoes state
  back on boot — so freezes and budgets survive worker relaunches (the CAPTCHA
  handoff restart) and are shared across slots.
- **Loopback shield**: `background.js` cancels page→loopback webRequests (the
  "debug port answered" probe class) with exemptions for the extension's own
  guardian traffic and top-frame navigations.

## The guardian (bin/ff-auto-guardian.py)

localhost:2827, stdlib-only Python, systemd user unit. Endpoints: `/status`
(slots alive via TCP probe, assignments, frozen domains, pacing mode, event
ring — the AI-facing surface), `/config` (from
`~/.config/browser-automata/pacing.json`), `/assign` (sticky least-loaded
domain→slot), `/event` (extension push; origin-checked: moz-extension:// or
local curl only), `/unfreeze`, `/handoff-back` (admin). Desktop notifications
via notify-send.

**CAPTCHA handoff**: a `challenge` event from worker N spawns
`ff-auto-handoff.sh to-screen N` — that worker relaunches VISIBLE on the real
display with the same clone/ports/stealth, the user solves by hand, and the
`cleared` report (the extension sends it when a challenge-frozen domain loads
clean) returns the worker to its hidden display. Debounced: ≥60s on screen,
≤2 handoffs/hour/slot. Auto-solving is never attempted — it trains detectors
and burns identity trust.

## Humanized input (bin/ff-humanize.py)

xdotool (XTEST) into the slot's Xvfb window — real OS input, not synthetic
DOM events. Curved bezier paths with perpendicular bow, ease-in-out velocity,
overshoot + correcting hop; click = focus (no WM on Xvfb: `windowfocus`, never
`--sync`) + arrival dwell + press dwell; typing = per-key gaussian delays
(40–260ms) with ~2% neighbor-typo + backspace correction and sentence pauses;
scroll = accelerated/decelerated notches with micro reading pauses. Coordinate
mapping: `window.mozInnerScreenX/Y + client coords` (dpr=1 on Xvfb). Picks
the LARGEST firefox-class window (Firefox also exposes a 10x10 utility
window).

## Safety model

- The user's personal browser is never touched: separate binary, profile,
  ports; kills match by profile-arg + exe-resolved-into-build-dir.
- Identity clones live only under `FF_DATA`; plugin uninstall (which wipes
  `${CLAUDE_PLUGIN_DATA}`) or `ff-auto-stop.sh --wipe` removes them.
- All local endpoints bind 127.0.0.1 only and carry no secrets; POSTs are
  origin-checked.
- The browser build is the unmodified official Mozilla tarball.
