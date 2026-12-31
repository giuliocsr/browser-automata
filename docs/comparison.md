# Landscape: how browser-automata compares (researched Dec 2026)

## MCP / agent browser tools usable from Claude Code

| project | engine | stealth | sessions | notes |
|---|---|---|---|---|
| browser-use 1.0 (~125k★) | Chrome/CDP | ✅ core product (real Chrome + your logins; CAPTCHA/proxies paid cloud) | ✅ your open Chrome | stealth browser infra for AI agents; pin exact versions, API churn |
| chrome-devtools-mcp (~65k★) | Chrome only (CDP) | ❌ wontfix (#553) | △ | telemetry ON by default |
| playwright-mcp (~42k★) | all (Firefox 2nd-class) | ❌ | ✅ best (`--user-data-dir`, `--storage-state`, `--extension`) | most maintained neutral base |
| Stagehand v4 (~26k★) | Chrome local | ❌ local (cloud paid) | ✅ userDataDir | best form semantics: act/extract/observe, self-heal |
| Camoucat (ex-Camoufox, ~15k★) | patched Firefox | ✅ C++-native spoofed fingerprints, per-launch identity | △ persistent ctx | the leader for fresh anonymous identities |
| Steel (~8k★) | Chromium/Docker REST | △ | ✅ | beta; proxy rotation built in |
| mozilla/firefox-mcp (~0.7k★) | Firefox BiDi+Marionette | ❌ | △ dedicated profiles | official analog of our driving layer |
| oss-invisible/playwright_mcp (~0.6k★) | hardened "stealthfox" FF | ✅ | △ | stealthed playwright-mcp fork |

Also-rans observed: agent-browser, obscura, CloakBrowser (license key),
OpenCLI, Skyvern, Nanobrowser, camofox-browser, kitsune.

## Where browser-automata sits

**Stronger than all of them at:** authenticated identity inheritance +
trust harvesting (full daily-profile clone with hot-copy WAL repair) +
Firefox/no-CDP + real-window hidden rendering + tool-enforced pacing with
tripwires and a human-only CAPTCHA handoff + OS-level humanized input +
sticky daily identity — all local, stdlib-only, no cloud, no key.

**Weaker than the leaders at:** parallelism/scale (Steel, Browserbase),
fresh-identity generation (Camoucat — by design, opposite niche),
self-healing/job semantics (Stagehand), and any ML/AI features (deliberately
none — the tool must work fully offline of any AI service; your agent CLI
brings the intelligence).

## Stealth-library notes (why the Firefox bet matters)

Patchright / rebrowser-patches exist to close CDP-side leaks
(`Runtime.enable` artifacts, flag hygiene) — a permanent arms race on the
Chrome driver side. nodriver does raw CDP + an OpenCV Cloudflare clicker
(auto-solving — burns trust, opposite philosophy). undetected-chromedriver
and puppeteer-extra-stealth are dormant and burned against 2026 detectors.
Anti-detect desktop suites (Donut Browser, Moltskin, ShardBrowser, Geekez)
manage multi-profiles but none import/clone a daily profile.

On Firefox + Marionette/BiDi, the CDP leak class does not exist at all; the
remaining surfaces are headless tells (answered: real-window Xvfb rendering),
input behavior (answered: XTEST humanize), and volume (answered: enforced
pacing + tripwires).

## Research pointers

arXiv 2005.00890 (BeCAPTCHA-Mouse), 2410.18233 (DMTG diffusion mouse
trajectories), 1905.11831 (adversarial mouse dynamics); SigmaDrift
(biomechanical cursor synthesis). Nobody ships learned behavior — scripted
curves remain the sane engineering choice, and that is what ff-humanize does.
browser-use's browser-infra-stealth-bench proves a screenshot+text
block-classifier works; our tripwire event stream is exactly the feed such a
classifier would consume (an optional future local-model feature).
