<div align="center">

# browser-automata

**You automate your own accounts with the browser they already trust — and it proves it.**

[![CI](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml/badge.svg)](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude_Code-plugin-7C3aed?style=flat-square)](https://code.claude.com)

A Firefox worker for Claude Code. MIT, no cloud, no API keys.

</div>

## About

You want:

```
"check my email and pull the Walmart order history"
```

Stock automation opens a fresh headless browser with no cookies, no
history, no logins. It types like a machine and flags itself with
`navigator.webdriver = true`. The site blocks it in thirty seconds.

browser-automata clones the Firefox you actually use — cookies, logins,
history, extensions, the trust you built over years — and lets Claude
Code drive the copy. To the site, this is the same browser that has been
visiting for months, because it is. Nothing is spoofed; there is nothing
to spoof.

The worker opens pages in a genuine window on a hidden screen, clicks
with curved mouse paths, types with per-key delays and the occasional
corrected typo. When a site asks "are you human?", a window appears on
your screen, you click once, and the AI continues from exactly where it
stopped. Eighteen of the internet's most hostile websites — Walmart,
Reddit, Ticketmaster, 4chan — and not one of them caught it.

What ships is **not just a Claude Code skill**. It is a full harness: a
real Firefox binary it downloads and version-matches to your install, a
hot clone of your actual browser profile (cookies, logins, history,
extensions), a fake in-memory monitor so the worker renders as a genuine
window, a Firefox extension it injects on every launch, a local daemon
that tracks every navigation and orchestrates captcha handoffs, and a
humanized input layer that drives the mouse and keyboard at the OS level.
The skill is just the last mile — the machinery underneath is the
product.

```
you:    "check my email and pull the Walmart order history"
Claude: launches your twin → drives it via MCP → full telemetry on
        → challenge appears → the worker shows itself on your screen, you
          solve it once by hand → automation continues, hidden again
```

## Install

```sh
claude plugin install browser-automata --marketplace giuliocsr/browser-automata
```

Then in any session: ask Claude for the browsing. The tools land on its
PATH, the [firefox-devtools
MCP](https://github.com/mozilla/firefox-devtools-mcp) is registered, and
a bundled skill teaches it the whole operating doctrine. First launch
self-provisions the rest — version-matched Firefox (~100 MB, official
tarball) and a hidden monitor. No root, no config files, no API keys.

You need a Firefox profile (snap/deb/flatpak/WSL, auto-detected) and
Python 3. No Firefox? `--fresh-profile` bootstraps one, with a one-time
Import from Chrome for cookies, history and passwords.

Not on Claude Code? `git clone` this repo and run
`bin/ff-auto-launch.sh`.

## Features

| Action | Result |
|---|---|
| Run `ff-auto-launch.sh` | Your profile is cloned hot (while Firefox is open) and a worker starts as a **real window on a hidden monitor** — not headless. |
| `navigator.webdriver` | Reads **false** in the page realm. Pages cannot port-scan your loopback either. |
| Claude clicks and types | Real OS input: curved paths, per-key delays, occasional corrected typo. Sites checking `isTrusted` get `true`. |
| A site challenges you | One window pops on your screen, you click once, the worker hides itself and continues. Normal checks (reCAPTCHA, hCaptcha, basic Turnstile) work this way; the few that smell a debugger (4chan class) get a harness-free window. |
| Something gets blocked | You know instantly: every page counted per domain, challenges and 403 walls classified the moment they appear. The tool never self-limits — sites decide, it reports. |
| You stop for the day | The same clone is reused tomorrow: a returning browser, not a new twin. |
| Another Claude session starts | It automatically gets its own worker (own clone, ports, display) — up to 4 concurrent sessions with no conflicts. Need manual control? `ff-auto-multi.sh up 4` — four twins, per-domain assignment. |
| You need to see inside | `__baInspect()` reads cross-origin iframe interiors; `__baCookies()` reads HttpOnly cookies. `curl 127.0.0.1:2827/status` for counts, events and the handoff timeline. |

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


---

# Meta

giuliocsr — [MIT](LICENSE). Firefox is a trademark of the Mozilla
Foundation; this project downloads unmodified official builds and is not
affiliated with or endorsed by Mozilla.
