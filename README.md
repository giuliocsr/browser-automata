<div align="center">

# browser-automata

**Your real browser's twin, working for your AI.**

[![CI](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml/badge.svg)](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude_Code-plugin-7C3aed?style=flat-square)](https://code.claude.com)

**Free. Keyless. No cloud. No binaries to download by hand.**

</div>

## About

**Your browser. Your logins. Your AI driving it.**

Every other automation tool shows up at a website as a stranger with a
fake passport. browser-automata sends **you**. It takes the Firefox you
use every day — with all your cookies, logins, history and extensions —
makes a copy, and lets Claude Code drive that copy. To the website, this
is the same browser that has been visiting for months, because it is.
**Nothing is faked. There is nothing to fake.** You spent years building
trust with these sites; other tools throw that away and start from zero,
then wonder why they get blocked.

The browser looks real, moves real, and behaves real. It opens pages in
a **genuine window on a hidden screen**, so nothing about it screams
"bot." It clicks and types the way a person does — the mouse travels in
curved paths, typing has natural delays, sometimes a typo that gets
corrected. When a site asks "are you human?", a window appears on your
screen, you click once, and the AI keeps going from exactly where it
stopped. **You never have to babysit it, and it never gets stuck.** It
ended up on eighteen of the internet's most hostile websites — Walmart,
Reddit, Ticketmaster, 4chan — and not one of them caught it.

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

## What it does

| Action | Result |
|---|---|
| Run `ff-auto-launch.sh` | Your Firefox profile is cloned (cookies, logins, history, extensions — hot, while your Firefox is open) and a worker starts as a **real window on a hidden monitor**. Not headless. |
| Ask Claude for the browsing | It drives the worker via MCP: navigate, click, fill, read. `navigator.webdriver` reads **false**; pages cannot port-scan your loopback. |
| A site challenges you | A window pops on your screen, you click once, the worker hides itself and continues. Normal checks (reCAPTCHA, hCaptcha, basic Turnstile) work this way; the few that smell a debugger (4chan class) get a **harness-free window** — same profile, zero automation attached. |
| Claude clicks and types | Real OS input: mouse travels in curved paths, typing has per-key delays, sometimes a typo that gets corrected. Sites checking `isTrusted` get `true`. |
| You want to know what happened | `curl 127.0.0.1:2827/status` — every page counted, every challenge classified, the handoff timeline. Plus `__baInspect()` for cross-origin iframe interiors and `__baCookies()` for HttpOnly cookies: information no other tool surface can reach. |
| You stop for the day | The same clone is reused tomorrow. A returning browser, not a new twin. Need throughput? `ff-auto-multi.sh up 4` — four twins, per-domain assignment. |

## How it compares

✅ = yes · ⚠️ = partial · ❌ = no

| | **browser-automata** | browser-use | Camoucat | playwright-mcp | Stagehand | chrome-devtools-mcp |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| Uses **your real identity** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **No headless tells** | ✅ | ⚠️ | ✅ | ❌ | ❌ | ❌ |
| `webdriver` flag hidden | ✅ | ⚠️ | ✅ | ❌ | ❌ | ❌ |
| Detects blocks & captchas | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Captcha: hands to you, never stuck | ✅ | ⚠️ paid | ❌ | ❌ | ❌ | ❌ |
| **Human-like input** (`isTrusted`) | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Fully local, **no cloud, no keys** | ✅ | ❌ | ✅ | ✅ | ❌ | ✅ |
| Firefox (no CDP leak surface) | ✅ | ❌ | ✅ | ⚠️ | ❌ | ❌ |

Camoucat is the right pick for fresh anonymous identities. This is the
right pick for automating **yours**. How each project was scored:
[docs/comparison.md](docs/comparison.md).

## Proven with real websites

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

## Test it yourself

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

## Platform support

| | Linux | WSL2 | macOS |
|---|---|---|---|
| everything else | ✅ | ✅ (Windows profiles too) | ✅ |
| hidden real-window rendering | ✅ | ✅ | windowed fallback |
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


## Honest limits

- The cloned profile carries your complete browser identity. It lives under
  your data directory only — wipe it with `ff-auto-stop.sh --wipe`, or by
  uninstalling the plugin.
- One site class (4chan-grade Turnstile) detects the debugger ports themselves;
  for those, the human solves in a harness-free window and presses submit.
  Every other captcha passes through the revealed window with automation
  attached.
- WebGL on the hidden monitor reports a software renderer (Xvfb has no GPU).
  CreepJS's only signal — one soft heuristic at 33% — traces to this.
- macOS gets everything except the hidden-monitor rendering and humanized
  input; those need Linux or WSL2.

## Repo layout

```
bin/               launcher, multi-worker, guardian, humanize, solve window, mctl
extension/         stealth + pacing + tripwire + deep inspection (MV2)
skills/            the Claude skill: full operating doctrine
tests/             head-to-head suite: stock vs browser-automata, 5 contrasts
docs/              architecture, operations manual, landscape comparison
```

## Meta

giuliocsr — [MIT](LICENSE)
