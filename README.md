<div align="center">

# browser-automata

**Your real browser's twin, working for your AI.**

The best browser automation you can get, and it proves it: five
head-to-head tests ship in this repository, and the stock alternative
fails every one of them.

**If it saves you an hour, star it — it helps the next person find it.** ⭐

[![CI](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml/badge.svg)](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude_Code-plugin-7C3aed?style=flat-square)](https://code.claude.com)
[![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20WSL2%20%7C%20macOS-6ba11a?style=flat-square)](#platform-support)
[![Firefox](https://img.shields.io/badge/engine-Firefox%20%C2%B7%20no%20CDP-ff7139?style=flat-square)](#about)

**Free. Keyless. No cloud. No binaries to download by hand.**
One command to install, one to launch.

</div>

## About

**Your browser. Your logins. Your AI driving it.**

browser-automata clones the Firefox you use every day — **cookies,
logins, history, extensions** — and hands it to Claude Code. The site
sees the same browser that has been visiting for months, because it is.
**Nothing is spoofed. There is nothing to spoof.**

Why this beats every other tool:

- **You are already trusted.** Years of cookies and history come along.
  Other tools show up as a stranger with a fake passport.
- **No headless tells.** A real window on a fake monitor, not
  `--headless`. Bot detectors that flag headless browsers find nothing.
- **`navigator.webdriver` reads false.** The bot flag every stock driver
  raises, gone. CreepJS scored this browser **"0% stealth"** — their
  spoof-detector found nothing to catch.
- **Types like a human.** Real OS input: curved mouse paths, per-key
  delays, the occasional typo, corrected. Sites checking `isTrusted`
  get `true`.
- **Never gets stuck on a captcha.** A challenge appears, a window pops
  on your screen, you click once, automation continues. There is even a
  harness-free window for the few checks (4chan class) that can smell a
  debugger.
- **Sees what other tools cannot.** Inside cross-origin iframes, all
  HttpOnly cookies, every request, every console error. No screenshots
  needed, ever.

The engine is Firefox over Marionette/BiDi, so the CDP detection class
that Chrome automation keeps patching does not exist here.

```
you:    "check my email and pull the Walmart order history"
Claude: launches your twin → drives it via MCP → full telemetry on
        → challenge appears → the worker shows itself on your screen, you
          solve it once by hand → automation continues, hidden again
```

## Install

```bash
claude plugin install browser-automata --marketplace giuliocsr/browser-automata
```

**One command. That is the whole install.** The tools land on Claude's
PATH, the [firefox-devtools
MCP](https://github.com/mozilla/firefox-devtools-mcp) is registered, and
a bundled skill teaches Claude the entire operating doctrine.

Your **first launch** self-provisions everything else: the
version-matched Firefox build (~100 MB, official Mozilla tarball) and a
fake in-memory monitor. **No root. No config files. No API keys.**

You need a Firefox profile (snap/deb/flatpak/WSL, auto-detected) and
Python 3. No Firefox? `--fresh-profile` bootstraps one, with a one-time
**Import from Chrome** for your cookies, history and passwords. Not
using Claude Code? `git clone` this repo and run
`bin/ff-auto-launch.sh`.

## Features

| Feature | What it does |
|---|---|
| Real identity | Your full Firefox profile, cloned. Cookies, logins, history, extensions. |
| Real-window rendering | A windowed browser on a fake monitor. No headless tells. |
| Bot-flag stealth | `navigator.webdriver` reads false. Pages cannot port-scan your loopback. |
| Velocity telemetry + tripwires | Every page counted per domain; challenges and 403 walls detected and classified instantly. Never self-limits — sites decide. |
| CAPTCHA handoff ladder | Detects the captcha, picks the right window: reveal for normal checks, a harness-free window for port-detecting ones (4chan class). Never auto-solves. |
| Humanized input | Real OS input: curved paths, per-key delays, typos corrected. `isTrusted` true. |
| Sticky daily identity | One clone reused all day. A returning browser, not a new twin. |
| Multi-worker | Up to 4 twins, per-domain assignment, one shared budget. |
| Deep inspection | `__baInspect()`: cross-origin iframe interiors. `__baCookies()`: HttpOnly cookies. Information no other tool can reach. |
| One status command | `curl 127.0.0.1:2827/status` — counts, events, captcha playbook, handoff timeline. |

## How it compares

| | **browser-automata** | browser-use | Camoucat | playwright-mcp | Stagehand | chrome-devtools-mcp |
|---|---|---|---|---|---|---|
| engine | Firefox · Marionette/BiDi (no CDP leak class) | Chrome · CDP | patched Firefox | any | Chrome · CDP | Chrome only |
| identity | **your real profile, cloned** | your open Chrome | fresh spoofed | fresh profile | userDataDir | fresh profile |
| headless tells | none — real window | mitigations | spoofed | present | present | present |
| tripwire telemetry | **every page counted, challenges classified** | — | — | — | — | — |
| challenges | freeze + human handoff | paid cloud solver | — | — | — | — |
| input | **real OS input** | synthetic | synthetic | synthetic | synthetic | synthetic |
| cloud / keys needed | **none** | CAPTCHA & proxies paid | none | none | cloud features paid | none |

Camoucat is the right pick for fresh anonymous identities. This is the
right pick for automating **yours**. How each project was scored:
[docs/comparison.md](docs/comparison.md).

## Prove it — run the tests

Every claim above carries a measurement. The repo ships a head-to-head
suite: the **same Firefox build**, driven twice — as stock automation
(`--headless`, throwaway profile, raw Marionette) and through
browser-automata:

```bash
./tests/run-showcase.sh        # ~6–10 min, exit 1 if any advantage is missing
```

Last measured run (Firefox 161, 2026-12-30) — [full details](tests/README.md):

| Feature | stock automation | browser-automata |
|---|---|---|
| bot-flag stealth | `navigator.webdriver = true` — the session outs itself | `false` in the page realm |
| loopback shield | page JS reaches services on the machine's loopback | every page→loopback request cancelled |
| tripwire detection | blind: no telemetry, no idea it was challenged | challenge detected, classified, event logged, handoff ready |
| trusted input | script events `isTrusted = false` | OS input: `isTrusted = true` |
| sticky identity | returning marker lost across restarts | marker survives |

## Proven in the wild

Live-run results, Firefox 161, December 2026 — bot detectors, hostile
sites, real sessions:

| What we faced | What happened |
|---|---|
| **[bot.sannysoft.com](https://bot.sannysoft.com)** | **WebDriver: passed** (both rows). `navigator.webdriver` reads `false` in the page realm. |
| **[CreepJS](https://abrahamjuliot.github.io/creepjs/)** | **"0% stealth"** — the spoof-detector found nothing to catch, because nothing is spoofed. |
| **Loopback port-scan** (CreepJS class) | Every page→loopback request cancelled. Probers see a closed machine. |
| **Cloudflare Turnstile** | Passes with the harness attached — verified on the official demo, token issued. |
| **GitHub** | Logged in as the real account, hot-cloned while the user's Firefox was open. |
| **Walmart search** | **76 real results, zero challenges** — the site that soft-blocked the old headless approach. |
| **Reddit · Best Buy · Zillow · Yelp · Nike · Ticketmaster · Supreme · StockX · Instagram · Quora · Opensea** | **12 hostile majors in a row: zero blocks, zero challenges.** |
| **DuckDuckGo** | Search driven entirely by humanized OS input — curved mouse, per-key typing, real Enter. |
| **CNN** | 25 articles read at human pace; the budget tripwire fired exactly on spec. |
| **4chan** | Cloudflare clearance passed via the human handoff; posting captcha solved in the harness-free window. The one site paranoid enough to smell the debugger — and the one the solve-window was built for. |

## Platform support

| | Linux | WSL2 | macOS |
|---|---|---|---|
| identity clone · stealth · pacing · tripwires · handoff | ✅ | ✅ (Windows profiles too) | ✅ |
| hidden real-window rendering (Xvfb) | ✅ | ✅ | windowed fallback |
| humanized OS input | ✅ | ✅ | planned |

Docs: [architecture](docs/architecture.md) · [operations manual](docs/operations.md) ·
[a worked scraping run](examples/scrape-recipe.md) · [changelog](CHANGELOG.md)

## FAQ

**Why Firefox only?** The Marionette/BiDi driver has no CDP, so the
biggest detection surface does not exist — and real-profile cloning is
the whole point. Chrome users start with the one-time Import bridge.

**Do I need Firefox installed?** For cloning *your* identity, yes (any
install type, auto-detected). Otherwise `--fresh-profile` bootstraps.

**Is a Firefox binary bundled?** No — downloaded on demand, official and
unmodified. The repo is kilobytes.

**Can it solve CAPTCHAs?** No, by design — it hands them to you. The
playbook is hardcoded: normal checks get a revealed window you solve in;
port-detecting challenges (4chan class) get a harness-free window. One
solve usually clears the domain for days.

**Multiple workers?** `ff-auto-multi.sh up 4` — four twins, one shared
budget.

## Acceptable use

Automate **your own accounts**, on services you legitimately use. The
tool never self-limits — that judgment is yours: back off at the first
sign of a block, the tripwire telemetry will tell you. Never use this to
misrepresent agency (bulk accounts, credential stuffing, fraud). Clones
hold your complete browser identity; wipe them (`ff-auto-stop.sh
--wipe`) on shared machines.

---

# Meta

giuliocsr — [github.com/giuliocsr](https://github.com/giuliocsr)

MIT — see [LICENSE](LICENSE). Firefox is a trademark of the Mozilla
Foundation; this project downloads unmodified official builds and is not
affiliated with or endorsed by Mozilla. The comparison table above stands
on real projects — go star them too.
