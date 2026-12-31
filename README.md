<div align="center">

# browser-automata

**Your real browser's twin, working for your AI.**

[![CI](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml/badge.svg)](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude_Code-plugin-7C3aed?style=flat-square)](https://code.claude.com)
[![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20WSL2%20%7C%20macOS-6ba11a?style=flat-square)](#platform-support)

A Firefox worker that carries your **actual logged-in identity** — a full clone
of your real profile: cookies, localStorage, history, extensions, months of
accumulated trust — and hands it to Claude Code through the
[firefox-devtools MCP](https://github.com/mozilla/firefox-devtools-mcp).

It renders as a **genuine windowed browser on a fake in-memory monitor** (no
headless tells), enforces **human-scale pacing on itself** (varied gaps,
per-domain budgets, tripwires that freeze a domain the moment it shows a
challenge), and can type and click like a human at the **OS input level**.

*The best browser automation in the world for your own accounts — and we can prove it: [test it yourself](#dont-take-our-word-for-it-test-it).*

</div>

## The one idea

Every other stealth automation tool fights fingerprinting: mint a fresh fake
identity per launch, spoof everything, rotate. **browser-automata inverts
it.** It clones the browser you actually use every day and sends *that* — your
real cookies, your real history, your real fingerprint. The site has been
seeing this exact browser for months. There is nothing to spoof.

Anti-detect browsers win the anonymous-identity game. browser-automata wins
the one that matters when you automate **your own accounts**: webmail, retail
accounts, internal tools, logged-in scraping. And because the engine is
Firefox over Marionette/BiDi, the entire CDP-detection class — the leak
surface Chrome drivers patch endlessly — does not exist here.

```
you:    "check my email and pull the Walmart order history"
Claude: launches your twin → drives it via MCP → pacing enforced in-tool
        → challenge appears → the worker shows itself on your screen, you
          solve it once by hand → automation continues, hidden again
```

## Install

**With Claude Code (recommended)** — one command, no clone, no config:

```bash
claude plugin install browser-automata --marketplace giuliocsr/browser-automata
```

The plugin puts the tools on Claude's Bash PATH, registers the
firefox-devtools MCP, and ships a skill so Claude already knows the launch
commands and the operating discipline. First launch self-provisions the rest
— it downloads the version-matched Firefox build (~100 MB, official Mozilla
tarball) and an Xvfb fake monitor, no root needed.

**Without Claude Code** — plain tools, ordinary bash/python:

```bash
git clone https://github.com/giuliocsr/browser-automata
browser-automata/bin/ff-auto-launch.sh
```

**Requirements:** a normal Firefox profile (snap/deb/flatpak/WSL —
auto-detected; none at all? `--fresh-profile` bootstraps one, with a one-time
**Import from Chrome** bridge that brings your cookies, history and
passwords), Python 3, curl. See [platform support](#platform-support).

## Quick start

```bash
ff-auto-launch.sh            # one command: clone your identity, launch the worker
ff-auto-test.sh              # verify end to end: stealth + pacing, live
# → connect the firefox-devtools MCP (auto-registered by the plugin)
# → ask Claude for the browsing work — the bundled skill knows the drill
ff-auto-stop.sh              # done (keeps today's identity clone)
```

## Features

| | what you get |
|---|---|
| **Real identity inheritance** | Full clone of your daily profile with hot-copy SQLite WAL repair — cookies, logins, history, extensions. Works while your personal Firefox is running. |
| **Real-window rendering** | A genuine windowed Firefox on an Xvfb monitor, not `--headless` — the whole headless-detection family has nothing to see. Provisioned without root. |
| **Bot-flag stealth** | `navigator.webdriver` reads `false` in the page realm, and every page→loopback request is cancelled, so pages cannot port-scan your machine or fingerprint debug ports. |
| **Self-enforced pacing** | Varied 3–8 s gaps between navigations (request suspension — the driver just sees a slower page), a ~25-loads/12 h budget per domain, and tripwires: 403/429/503 walls and challenge pages freeze the domain for hours and park navigations on a machine-readable gate page. The AI *cannot* hammer a site even if it tries. |
| **CAPTCHA handoff** | On a challenge, the worker projects itself onto your screen, you solve it once by hand, it hides again. Auto-solving is never attempted — it trains detectors and burns your identity. |
| **Humanized input** | Real OS-level input (XTEST): curved mouse paths with overshoot, per-key typing delays with occasional typos, eased scrolling. Events arrive with `isTrusted = true`, exactly like a physical keyboard. |
| **Sticky daily identity** | The same clone is reused all day — one returning browser, not a new twin per session. Data survives restarts (graceful-shutdown flush). |
| **Multi-worker** | Up to 4 twins with per-domain sticky assignment and a *shared* budget — throughput without double-spending velocity. |
| **One observability surface** | `curl 127.0.0.1:2827/status` — frozen domains, budgets, events, assignments — for you or the AI. |

## Don't take our word for it — test it

Every claim above is backed by an automated head-to-head: the **same Firefox
build**, driven twice — once as vanilla stock automation (`--headless`,
throwaway profile, raw Marionette), once through browser-automata. Five
per-feature tests, all green (measured 2026-12-30, Firefox 161):

| feature | vanilla automation | browser-automata |
|---|---|---|
| bot-flag stealth | detector page reads `navigator.webdriver = true` | `false` in the page realm |
| loopback shield | page JS reaches services on the machine's loopback | every page→loopback request cancelled |
| pacing + tripwire | 5 navigations at **0.07 s** median; a challenge page changes nothing | **2.1 s** gated median; challenge → domain frozen 12 h → `FF-AUTO GATE` |
| trusted input | script events carry `isTrusted = false` | OS input: `isTrusted = true` |
| sticky identity | fresh profile per run: returning marker lost | marker survives worker restarts |

Run the suite yourself: [browser-automata-showcase](https://github.com/giuliocsr/browser-automata-showcase).
Or start small with the built-in self-test after your first launch:

```bash
ff-auto-test.sh    # stealth in the page realm + pacing gate, verified live
```

## How it compares

| | **browser-automata** | browser-use | Camoucat | playwright-mcp | Stagehand | chrome-devtools-mcp |
|---|---|---|---|---|---|---|
| engine | Firefox / Marionette-BiDi (no CDP leak class) | Chrome / CDP | patched Firefox | any (FF 2nd-class) | Chrome / CDP | Chrome only |
| identity | **your real profile, cloned** | your open Chrome | fresh spoofed per launch | fresh profile | userDataDir | fresh profile |
| headless tells | none (real window on fake monitor) | mitigations | spoofed | present | present | present |
| velocity discipline | **enforced in-tool** (gaps, budgets, tripwire freeze) | — | — | — | — | — |
| challenge handling | freeze + human-only handoff | paid cloud solver | — | — | — | — |
| input realism | **real OS input** (XTEST, `isTrusted`) | synthetic | synthetic | synthetic | synthetic | synthetic |
| local / no cloud | ✅ fully | CAPTCHA & proxies paid | ✅ | ✅ | cloud features paid | ✅ |
| Claude Code integration | plugin + MCP + skill | library | — | MCP | MCP | MCP |

(Full landscape notes with sources: [docs/comparison.md](docs/comparison.md).
Every tool in the table is good at its own job — Camoucat is the right choice
for fresh anonymous identities; browser-automata is the right choice for
automating *yours*.)

## Platform support

| | Linux | WSL2 | macOS |
|---|---|---|---|
| identity clone + stealth + pacing + tripwires + handoff | ✅ | ✅ (Windows-side profiles too) | ✅ |
| hidden real-window rendering (Xvfb) | ✅ | ✅ | windowed fallback (no X server) |
| humanized OS input | ✅ | ✅ | roadmap |

## How it works

```
your real profile ──(hot clone + WAL repair)──▶ ~/.local/share/browser-automata/clones
                                                      │
                        Xvfb :99 (real window) ◀──────┤ Firefox, version-matched
                                                       │ marionette :2828 · BiDi :9222
   Claude Code ── firefox-devtools MCP ───────────────┘
        └──── ff-humanize.py ── xdotool ──▶ OS-level input into the window

   extension: webdriver=false (page realm) · loopback shield · pacing gate ·
              tripwire · machine-readable gate page
   guardian (:2827): shared pacing state, notifications, CAPTCHA handoff
```

Deep dive: [docs/architecture.md](docs/architecture.md) · operations manual:
[docs/operations.md](docs/operations.md) · a worked scraping run:
[examples/scrape-recipe.md](examples/scrape-recipe.md)

## FAQ

**Why Firefox only?** The driver has no CDP, so the biggest detection surface
simply does not exist — and real-profile cloning is the whole point. Chrome
users get a one-time **Import from Chrome** bridge (cookies, history,
passwords; extensions and per-site IndexedDB do not migrate).

**Do I need Firefox installed?** For the core value (cloning *your* identity),
yes — any install type, auto-detected. Otherwise `--fresh-profile` bootstraps
a seed identity you log into once.

**Is a Firefox binary bundled?** No — the launcher downloads the official
Mozilla tarball matching your profile and swaps it in your data directory.
The repo is kilobytes.

**Can it solve CAPTCHAs?** Deliberately no. A challenge means the velocity
budget was blown; the correct reaction is to freeze and back off. The handoff
lets *you* solve once, which usually clears the domain for days.

**Multi-worker?** `ff-auto-multi.sh up 4` — four twins, sticky per-domain
assignment, one shared budget.

## Acceptable use

Automate **your own accounts and identities**, on services you legitimately
use. Respect the sites — the pacing guardrails are there for a reason; don't
strip them to hammer a domain. Never use the tool to misrepresent agency
(bulk account creation, credential stuffing, fraud). The clones hold your
complete browser identity — wipe them (`ff-auto-stop.sh --wipe`) on shared
machines.

## Uninstall

Plugin: `claude plugin uninstall browser-automata` (the data directory,
including identity clones, goes with it). Plain clone: `ff-auto-stop.sh
--wipe`, then delete the repo and `~/.local/share/browser-automata`.

# Meta

giuliocsr — [github.com/giuliocsr](https://github.com/giuliocsr)

MIT — see [LICENSE](LICENSE). Firefox is a trademark of the Mozilla
Foundation; this project downloads unmodified official builds and is not
affiliated with or endorsed by Mozilla. Inspired by the craft of every tool
in the comparison table above — go star them too.
