# Changelog

## 0.1.0 — 2026-12-30

First public release.

- **Identity inheritance**: full clone of the daily Firefox profile (snap /
  native / flatpak / WSL auto-detected, both `profiles.ini` formats,
  most-recently-used selection) with a hot-copy SQLite coherence pass that
  verifies and repairs WAL pairs while the personal browser is running.
- **Firefox build provisioning**: version-matched official Mozilla tarball
  downloaded on demand and swapped under the data directory — the repo ships
  no binaries.
- **Real-window rendering**: genuine windowed Firefox on a per-worker Xvfb
  monitor (rootless provisioning via `apt download`), not `--headless`.
- **Stealth**: `navigator.webdriver = false` in the page realm; loopback
  debug-port probe cancellation.
- **Pacing as code**: per-domain varied 3–8 s gaps via request suspension
  (async blocking webRequest, with a redirect-gate fallback), sliding
  25/12 h budgets, union-merged across workers; 403/429/503 walls and
  challenge-page DOMs trip a multi-hour domain freeze; frozen navigations
  land on a machine-readable `FF-AUTO GATE` page with a logged manual
  override.
- **CAPTCHA handoff**: per-worker projection onto the real screen for a
  human solve, automatic return to the hidden display; never auto-solves.
- **Sticky daily identity**: clones reused for 24 h with WAL checkpointing;
  graceful-shutdown flush (`KillMode=mixed`) so late-session storage
  survives restarts.
- **Humanized input**: xdotool/XTEST into the worker window — bezier mouse
  paths with overshoot, per-key gaussian delays with typo correction,
  eased scrolling, reading pauses.
- **Multi-worker orchestration**: up to 4 slots (per-slot ports, displays,
  clones, units), sticky least-loaded domain assignment, shared budgets,
  per-slot MCP registration helpers.
- **Guardian daemon**: localhost:2827 — durable pacing state, notifications,
  assignment, handoff orchestration, curl-able `/status`.
- **Packaging**: Claude Code plugin + marketplace in one repo (skill carries
  the operating discipline, root `.mcp.json` registers the firefox-devtools
  MCP), `--fresh-profile` bootstrap with the Import-from-Chrome bridge,
  macOS/WSL guards, CI (shellcheck, JS/Python syntax, plugin validation).
