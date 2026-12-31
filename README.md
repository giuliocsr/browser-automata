<div align="center">

# browser-automata

**Your real browser's twin, working for your AI.**

The best browser automation in the world for your own accounts —
and it proves it: [five head-to-head tests](#-prove-it--run-the-tests) ship
in this repository, and the stock alternative fails every one of them.

[![CI](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml/badge.svg)](https://github.com/giuliocsr/browser-automata/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude_Code-plugin-7C3aed?style=flat-square)](https://code.claude.com)
[![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20WSL2%20%7C%20macOS-6ba11a?style=flat-square)](#-platform-support)
[![Firefox](https://img.shields.io/badge/engine-Firefox%20%C2%B7%20no%20CDP-ff7139?style=flat-square)](#the-answer)

Zero cloud. Zero API keys. Zero binaries in the repo.
One command to install, one to launch.

</div>

---

## The problem

You want your AI agent to use the browser the way *you* do: logged into your
email, your stores, your internal tools — the accounts you've had for years.
Every mainstream automation stack fails at this in the same four ways:

1. **It looks like a bot.** `navigator.webdriver = true`, headless rendering,
   pages that can port-scan the machine's loopback and fingerprint the
   debugger ports.
2. **It acts like a bot.** Machine-gun navigation, synthetic input events
   stamped `isTrusted = false`.
3. **It has no memory.** A throwaway profile per run — every session is a
   stranger the site has never seen.
4. **It has no judgment.** When a site pushes back, it hammers harder.

## The answer

**browser-automata clones the browser you actually use every day** — your
cookies, your localStorage, your history, your extensions, months of
accumulated trust — and runs it as a disposable worker for Claude Code:

```
you:    "check my email and pull the Walmart order history"
Claude: launches your twin → drives it via MCP → pacing enforced in-tool
        → challenge appears → the worker shows itself on your screen, you
          solve it once by hand → automation continues, hidden again
```

Anti-detect browsers mint fake identities and fight fingerprint detectors
forever. browser-automata doesn't fight — it shows up as **you**, because
it is your browser. There is nothing to spoof. And since the engine is
Firefox driven over Marionette/BiDi, the entire CDP leak class that Chrome
automation endlessly patches simply does not exist here.

## 🚀 Install

**Claude Code (one command — no clone, no config):**

```bash
claude plugin install browser-automata --marketplace giuliocsr/browser-automata
```

That's everything: the tools land on Claude's Bash PATH, the
[firefox-devtools MCP](https://github.com/mozilla/firefox-devtools-mcp) is
registered, and a bundled skill teaches Claude the launch commands and the
operating discipline. Your first `ff-auto-launch.sh` self-provisions the
rest — version-matched Firefox (~100 MB, official Mozilla tarball) and a
fake monitor, **no root needed**.

**Any other agent, or no agent at all** — plain bash and Python:

```bash
git clone https://github.com/giuliocsr/browser-automata
browser-automata/bin/ff-auto-launch.sh
```

> **No Firefox? No problem.** `--fresh-profile` bootstraps an identity, with
> a one-time **Import from Chrome** bridge (cookies, history, passwords) for
> people whose life lives in Chrome.

## ⚡ 60-second start

```bash
ff-auto-launch.sh     # 1. clone your identity, launch a real-windowed worker
ff-auto-test.sh       # 2. watch it prove stealth + pacing, live
#                      3. ask Claude for the browsing — the skill knows the drill
ff-auto-stop.sh       # 4. done (keeps today's clone: a returning browser)
```

Works with your personal Firefox **running** — the clone is hot-copied with
SQLite WAL repair, never by asking you to close anything.

## ✨ What's inside

| | |
|---|---|
| 🧬 **Real identity inheritance** | Full profile clone (snap/deb/flatpak/WSL, auto-detected) with hot-copy WAL coherence — cookies, logins, history, extensions. |
| 🪟 **Real-window rendering** | A genuine windowed Firefox on an Xvfb monitor, not `--headless`. The headless-detector family has nothing to see. Rootless. |
| 🕵️ **Bot-flag stealth** | `navigator.webdriver = false` in the page realm, plus a loopback shield: pages cannot port-scan your machine. |
| 🚦 **Self-enforced pacing** | Varied 3–8 s gaps (request suspension — the driver just sees a normal page), ~25 loads/domain/12 h, and tripwires: 403/429 walls and challenge pages freeze the domain for hours behind a machine-readable gate. The AI *cannot* hammer a site even if it tries. |
| 🧠 **CAPTCHA handoff** | A challenge makes the worker appear on your screen; you solve it once; it hides again. Auto-solving is never attempted — it trains their detectors and burns your trust. |
| 🖐️ **Humanized input** | Real OS-level input: bezier mouse paths with overshoot, per-key delays with occasional typos, eased scrolling — `isTrusted = true`, like a physical keyboard. |
| 🔁 **Sticky daily identity** | One clone reused all day. A returning browser, not a new twin per session — and data survives restarts. |
| ⚙️ **Multi-worker** | Up to 4 twins, sticky per-domain assignment, one *shared* budget. |
| 📡 **One status surface** | `curl 127.0.0.1:2827/status` — frozen domains, budgets, events. For you or the AI. |

## 🔬 Prove it — run the tests

Every claim above is measured, not asserted. The repository ships a
head-to-head suite: the **same Firefox build**, driven twice — as stock
automation (`--headless`, throwaway profile, raw Marionette) and through
browser-automata:

```bash
./tests/run-showcase.sh        # ~6–10 min, exit 1 if any advantage is missing
```

Last measured run (Firefox 161, 2026-12-30) — [full details](tests/README.md):

| feature | stock automation | browser-automata |
|---|---|---|
| bot-flag stealth | `navigator.webdriver = true` — the session outs itself | `false` in the page realm |
| loopback shield | page JS reaches services on the machine's loopback | every page→loopback request cancelled |
| pacing + tripwire | 5 navigations at **0.07 s** median; a challenge changes nothing | **2.1 s** gated median; challenge → domain frozen → gate page |
| trusted input | script events `isTrusted = false` | OS input: `isTrusted = true` |
| sticky identity | returning marker lost across restarts | marker survives |

## 🥊 How it compares

| | **browser-automata** | browser-use | Camoucat | playwright-mcp | Stagehand | chrome-devtools-mcp |
|---|---|---|---|---|---|---|
| engine | Firefox · Marionette/BiDi (no CDP leak class) | Chrome · CDP | patched Firefox | any | Chrome · CDP | Chrome only |
| identity | **your real profile, cloned** | your open Chrome | fresh spoofed | fresh profile | userDataDir | fresh profile |
| headless tells | none — real window | mitigations | spoofed | present | present | present |
| velocity discipline | **enforced in-tool** | — | — | — | — | — |
| challenges | freeze + human handoff | paid cloud solver | — | — | — | — |
| input | **real OS input** | synthetic | synthetic | synthetic | synthetic | synthetic |
| cloud / keys needed | **none** | CAPTCHA & proxies paid | none | none | cloud features paid | none |

Every tool in the table is good at its own job — Camoucat is *the* choice for
fresh anonymous identities. browser-automata is the choice for automating
**yours**. Full landscape notes: [docs/comparison.md](docs/comparison.md).

## 🗺 Platform support

| | Linux | WSL2 | macOS |
|---|---|---|---|
| identity clone · stealth · pacing · tripwires · handoff | ✅ | ✅ (Windows profiles too) | ✅ |
| hidden real-window rendering (Xvfb) | ✅ | ✅ | windowed fallback |
| humanized OS input | ✅ | ✅ | planned |

## 🧩 How it works

```
your real profile ──(hot clone + WAL repair)──▶ data dir /clones/w1..
                                                    │
                        Xvfb :99 (real window) ◀────┤ Firefox, version-matched
                                                       │ marionette :2828 · BiDi :9222
   Claude Code ── firefox-devtools MCP ───────────────┘
        └──── ff-humanize.py ── xdotool ──▶ OS-level input into the window

   extension: webdriver=false (page realm) · loopback shield · pacing gate ·
              tripwire · machine-readable gate page
   guardian (:2827): shared pacing state · notifications · CAPTCHA handoff
```

Deep dives: [architecture](docs/architecture.md) · [operations manual](docs/operations.md) ·
[a worked scraping run](examples/scrape-recipe.md) · [changelog](CHANGELOG.md)

## ❓ FAQ

**Why Firefox only?** The Marionette/BiDi driver has no CDP, so the biggest
detection surface doesn't exist — and real-profile cloning is the whole
point. Chrome users start with the one-time Import bridge.

**Do I need Firefox installed?** For cloning *your* identity, yes (any
install type, auto-detected). Otherwise `--fresh-profile` bootstraps.

**Is a Firefox binary bundled?** No — downloaded on demand, official and
unmodified. The repo is kilobytes.

**Can it solve CAPTCHAs?** Deliberately no. A challenge means the velocity
budget was blown; the tool freezes and backs off, and hands the solve to
you — once, which usually clears the domain for days.

**Multiple workers?** `ff-auto-multi.sh up 4` — four twins, one shared budget.

## 🤝 Acceptable use

Automate **your own accounts**, on services you legitimately use. Respect the
sites — the pacing guardrails are load-bearing, don't strip them. Never use
this to misrepresent agency (bulk accounts, credential stuffing, fraud).
Clones hold your complete browser identity — wipe them on shared machines.

## 🗑 Uninstall

`claude plugin uninstall browser-automata` (data and identity clones go with
it), or `ff-auto-stop.sh --wipe` + delete the repo and
`~/.local/share/browser-automata`.

---

# Meta

giuliocsr — [github.com/giuliocsr](https://github.com/giuliocsr)

MIT — see [LICENSE](LICENSE). Firefox is a trademark of the Mozilla
Foundation; this project downloads unmodified official builds and is not
affiliated with or endorsed by Mozilla. Built standing on the shoulders of
every project in the comparison table — go star them too.

⭐ If browser-automata saves you an hour, a star helps the next person find it.
