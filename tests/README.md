# tests — vanilla automation vs browser-automata, head to head

Five automated, per-feature comparisons. Each one runs the **same Firefox
build, driven over raw Marionette**, twice:

- **vanilla** — `--headless`, throwaway temp profile, no extension, no
  pacing: exactly what stock browser automation does;
- **automata** — the [browser-automata](https://github.com/giuliocsr/browser-automata)
  stack (stealth extension, pacing gate, tripwires, Xvfb real-window,
  sticky identity).

Every test asserts that vanilla exhibits the failure and automata does not.
The suite exits non-zero if any row fails to demonstrate the advantage.

## Run it

```bash
./tests/run-showcase.sh     # ~6-10 min (two full worker lifecycles per side)
```
Part of this repository — no extra checkout needed (override with `BA_HOME`
for a standalone copy). Requires the Firefox profile browser-automata
clones. Everything
else (test site, decoy loopback service, vanilla workers) is self-provisioned
on loopback. Raw per-test JSON lands in `results/head-to-head.json`.

## The board (measured 2026-12-30, Firefox 161, same machine, same build)

| feature | vanilla browser automation | browser-automata |
|---|---|---|
| **bot-flag stealth** (t1) | FAILS — a detector page reads `navigator.webdriver = true`; the session outs itself | WINS — page realm reads `false` |
| **loopback shield** (t2) | FAILS — page JS reaches a service on the machine's loopback (`ANSWERED`); pages can port-scan your machine and fingerprint the debug ports | WINS — every page→loopback request cancelled (`refused`; closed-port control behaves identically) |
| **pacing + tripwire** (t3) | FAILS — 5 back-to-back navigations at **0.07s** median (the volume signal that gets IPs blocked), and a challenge page changes nothing: it just keeps going | WINS — median back-to-back nav **2.1s** (gate holds 3–8s), the challenge page trips the wire: domain frozen 12h and the next navigation lands on the machine-readable `FF-AUTO GATE` |
| **trusted input** (t4) | FAILS — script-driven events carry `isTrusted = false` (key and click); sites flag or reject them | WINS — OS-level input through the humanize layer: `isTrusted = true` for both |
| **sticky identity** (t5) | FAILS — fresh profile per run: the returning-visitor marker set in run 1 is gone in run 2 (every session is a stranger) | WINS — the sticky daily clone keeps the marker across worker restarts |

## How each test works

- **t1**: a page reads `navigator.webdriver` into the DOM. Marionette sessions
  set it true by W3C definition; the stealth extension redefines it to false
  *in the page realm* (what sites see).
- **t2**: the page fires `no-cors` fetches at loopback ports — a real local
  service (8940) and a closed control. Vanilla resolves against the live
  service (the page can enumerate your machine's loopback); automata's
  extension cancels all page→loopback requests, so live and closed ports are
  indistinguishable. (Notably, Firefox itself now also hard-blocks page
  fetches to port 9222 specifically — the shield covers the *entire* class,
  not one port.)
- **t3**: five navigations as fast as the driver can issue them, then a
  realistic "Just a moment…" challenge page, then one more navigation —
  which in automata never reaches the site: it lands on the gate.
- **t4**: vanilla dispatches synthetic DOM events from script (the standard
  automation technique); automata clicks/types through `ff-humanize.py`
  (xdotool/XTEST into the Xvfb window = real OS input). The page records
  `event.isTrusted` for each.
- **t5**: run 1 stores a returning-visitor marker (localStorage); the browser
  is stopped and started again — vanilla on a fresh throwaway profile (its
  standard pattern), automata on its sticky clone. Run 2 reads the marker.

## Honest caveats

- "vanilla" here is the *same Firefox binary* driven stock — this isolates
  exactly what browser-automata adds (extension + pacing + Xvfb + sticky
  clone). Chrome-based stacks have the same t1/t3/t4/t5 failure modes and a
  *worse* t2 (CDP's debug port famously answers).
- The input test compares script-synthesized events (what Marionette/Selenium
  `execute_script` produce) against real OS input; sites treat
  `isTrusted=false` as a strong automation signal.
- Everything runs against local loopback test doubles — no third-party site
  is hammered by this suite.

## Layout

```
run-showcase.sh          orchestrator: phases, aggregation, verdict table
lib/harness.sh           locate browser-automata; site/decoy/vanilla/automata lifecycles
lib/server.py            the local test site (paced pages, challenge page, markers)
pages/                   detector pages (webdriver check, loopback probe, input trust)
tests/t1..t5             one self-contained contrast test per feature
results/head-to-head.json    raw per-side results of the last run
```
