# browser-automata

**Your real browser's twin, working for your AI.**

A Firefox worker that carries your *actual* logged-in identity — a full clone
of your real profile: cookies, localStorage, history, extensions, the trust
you accumulated over months — and hands it to Claude Code through the
[firefox-devtools MCP](https://github.com/mozilla/firefox-devtools-mcp).

It renders as a **genuine windowed browser on a fake in-memory monitor** (no
headless-mode tells), enforces its own **scraping velocity discipline** (varied
gaps, per-domain budgets, tripwires that freeze a domain the moment it shows a
challenge), and can type and click like a human at the **OS input level**.

```
you:  "check my email and pull the Walmart order history"
Claude: launches your twin → drives it via MCP → pacing enforced in-tool
        → challenge appears → worker projects itself to your screen, you solve
          it once by hand → automation continues, hidden again
```

## Why this instead of an anti-detect browser?

Anti-detect browsers (Camoucat et al.) mint a *fresh spoofed identity* per
launch and fight fingerprinting head-on. browser-automata does the opposite:
it **harvests the trust your real identity already has**. Your real cookies,
your real history, your real fingerprint — the site has been seeing this exact
browser for months. There is nothing to spoof.

That makes it:

- **unmatched** for *automating your own authenticated accounts* on hostile
  sites (webmail, retail accounts, internal tools, logged-in scraping), and
- **the wrong tool** for anonymous / multi-identity work (use Camoucat).

And because the engine is Firefox driven over Marionette/BiDi, the entire
CDP-detection class (the leak surface Chrome drivers patch endlessly) does
not exist here.

## Install (Claude Code plugin)

```bash
claude plugin install browser-automata --marketplace giuliocsr/browser-automata
```

That's it: the plugin puts the tools on Claude's Bash PATH, registers the
firefox-devtools MCP, and ships a skill so Claude knows the launch commands
and the operating discipline. First launch self-provisions everything else —
it downloads the version-matched Firefox build (~100MB, official Mozilla
tarball) and an Xvfb fake monitor (no root needed).

No Claude Code? Plain git clone works too — the tools in `bin/` are ordinary
bash/python:

```bash
git clone https://github.com/giuliocsr/browser-automata
browser-automata/bin/ff-auto-launch.sh
```

**Requirements:** Linux (full) · WSL2 (full, incl. Windows-side profiles) ·
macOS (pacing/stealth/clone/handoff; windowed instead of hidden-render) ·
Python 3 · curl · your normal Firefox profile. No Firefox at all?
`--fresh-profile` bootstraps one, with a one-time **Import from Chrome**
(cookie/history/password) bridge.

## Quickstart

```bash
ff-auto-launch.sh                    # one command: clone identity, launch worker
ff-auto-test.sh                      # verify: stealth + pacing, end to end
# → connect the firefox-devtools MCP (auto-registered by the plugin)
# → ask Claude for the browsing work; it reads the bundled skill
ff-auto-stop.sh                      # done (keeps today's identity clone)
```

What the launch does, with zero configuration: finds your real Firefox profile
(snap/deb/flatpak/WSL), clones it with hot-copy SQLite WAL repair, starts an
Xvfb monitor, launches a real-windowed worker on it (marionette :2828 / BiDi
:9222), installs the stealth extension, and health-checks that
`navigator.webdriver` reads `false` in the page realm *and* that the pacing
gate is actually holding navigations.

## What's enforced by the tool (not by vibes)

| mechanism | behavior |
|---|---|
| **gaps** | every top-level navigation to a domain is held 3–8s (varied) — the driver just sees a slightly slower page |
| **budget** | ~25 page loads per domain per 12h, union-counted across all workers; over → domain frozen 6h |
| **tripwire** | 403/429/503 walls and challenge pages ("Just a moment…", press-and-hold) freeze the domain for 3–12h, notify you, and park navigations on a machine-readable `FF-AUTO GATE` page so the AI *knows* to stop |
| **CAPTCHA handoff** | on a challenge the worker makes itself visible on your screen; you solve once; it hides again. **Auto-solving is never attempted** — it trains their detectors and burns your identity's trust |
| **sticky identity** | the same clone is reused all day (one returning browser, not a new twin per session); re-cloned after 24h |
| **humanized input** | `ff-humanize.py`: real OS input (XTEST) — bezier mouse paths with overshoot, per-key delays with occasional typos, eased scrolling |

Live state for you or the AI session:
```bash
curl http://127.0.0.1:2827/status    # frozen domains, budgets, events, slots
```

## Multiple workers

```bash
ff-auto-multi.sh up 2                # two twins: ports 2828+2838, displays :99+:98
ff-auto-multi.sh assign walmart.com  # sticky domain→slot (cookies stay warm)
ff-auto-multi.sh mcp --install       # registers firefox-devtools-w2 MCP entry
ff-auto-multi.sh down
```
Throughput only — same IP, and the pacing budget is *shared* across workers,
so two workers cannot double-spend one domain.

## How it works

```
your real profile ──(hot clone + WAL repair)──▶ FF_DATA/clones/w1..
                                                     │
                       Xvfb :99 (real window) ◀─────┤ Firefox 161+
                                                     │ marionette :2828, BiDi :9222
   Claude Code ── firefox-devtools MCP ─────────────┘
        └──── ff-humanize.py ── xdotool ──▶ OS-level input into the window

   extension (MV2): navigator.webdriver=false (page realm) · loopback
   debug-port probe cancel · pacing gate · tripwire · freeze gate page
   guardian (:2827): shared pacing state, notifications, captcha handoff
```

Deep dive: [docs/architecture.md](docs/architecture.md) ·
operations manual: [docs/operations.md](docs/operations.md) ·
landscape comparison: [docs/comparison.md](docs/comparison.md) ·
an example scraping run: [examples/scrape-recipe.md](examples/scrape-recipe.md)

## FAQ

**Does it only work with Firefox?** Yes — by design. Real-profile cloning plus
a driver with no CDP leak class is the whole point. Chrome-family users get a
one-time **Import from Chrome** bridge (cookies, history, passwords, form
data) during `--fresh-profile`; extensions and per-site IndexedDB do not
migrate.

**Does Firefox need to be installed?** For the core value (cloning *your*
identity), you need an existing Firefox profile — any install type. Without
one, `--fresh-profile` starts a seed identity you log into once (visible
session), then everything works as usual.

**Is a Firefox binary bundled in the repo?** No. The launcher downloads the
official Mozilla tarball matching your profile's version and swaps it under
your data directory. The repo stays kilobytes.

**Why does the AI have to obey a gate page?** It doesn't *have* to — the gate
is enforced at the network layer (the request is suspended or the navigation
redirected); the page exists so the AI *understands* what happened and backs
off instead of retrying into a wall.

**Can it solve CAPTCHAs?** No — deliberately. A challenge means the velocity
budget was blown; the correct reaction is to freeze and back off. The handoff
lets *you* solve it once, which usually clears the domain for days.

**Is this against website ToS?** Automating your own authenticated accounts
may or may not be, depending on the site — that's between you and the site.
The tool is built for personal use of your own identity, enforces conservative
velocity, and refuses to auto-solve challenges. Don't use it to deceive anyone
about who is acting. See [Acceptable use](#acceptable-use).

## Acceptable use

- Automate **your own accounts and identities**, on services you legitimately
  use.
- Respect the sites: the tool enforces human-scale pacing for a reason — don't
  strip the guardrails to hammer a domain.
- Never auto-solve challenges; never use the tool to misrepresent agency
  (bulk account creation, credential stuffing, fraud, harassment).
- The clones hold your complete browser identity — wipe them
  (`ff-auto-stop.sh --wipe`) on shared machines.

## Uninstall

Plugin: `claude plugin uninstall browser-automata` — the data directory
(including identity clones) is removed with it. Plain clone:
`ff-auto-stop.sh --wipe`, then delete the repo and
`~/.local/share/browser-automata`.

## License

MIT — see [LICENSE](LICENSE). Firefox is a trademark of the Mozilla
Foundation; this project downloads unmodified official builds and is not
affiliated with or endorsed by Mozilla.
