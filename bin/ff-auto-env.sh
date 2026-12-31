#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2034  # vars here are consumed by the sourcing scripts
# ff-auto-env.sh — shared environment for all browser-automata scripts.
# Source this from any bin/ script; it must NOT execute anything with side
# effects. It resolves the two roots and the per-worker slot table.

# --- the two roots -------------------------------------------------------------
# FF_HOME: the toolkit itself (this repo / plugin dir). Always derived from the
# sourcing script's location, never hard-coded — the repo can live anywhere and
# ${CLAUDE_PLUGIN_ROOT} relocates it on every plugin update.
# FF_DATA: everything machine-generated and disposable-but-persistent: the
# downloaded Firefox builds, profile clones, the seed profile, local Xvfb.
# Defaults to ~/.local/share/browser-automata; when running as a Claude Code
# plugin, CLAUDE_PLUGIN_DATA is honored (it is wiped on plugin uninstall,
# which is exactly the hygiene we want for identity clones).
_ff_env_source="${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}"
FF_HOME="$(cd "$(dirname "$_ff_env_source")/.." && pwd)"
FF_DATA="${CLAUDE_PLUGIN_DATA:-${FF_DATA:-$HOME/.local/share/browser-automata}}"
FF_EXT_SRC="$FF_HOME/extension"
FF_BUILD_ROOT="$FF_DATA/firefox"          # firefox-<ver>/ build dirs live here
FF_CURRENT="$FF_DATA/firefox-current"     # symlink -> active build dir
FF_BIN="$FF_CURRENT/firefox"
FF_CLONES="$FF_DATA/clones"
FF_SEED="$FF_DATA/seed-profile"           # fresh-profile bootstrap identity
FF_XVFB_PREFIX="$FF_DATA/xvfb"
FF_MAX_SLOTS=4

# --- platform ------------------------------------------------------------------
FF_OS="$(uname -s)"
FF_ARCH="$(uname -m)"
case "$FF_OS" in
  Darwin) FF_PLATFORM="macos-aarch64" ;;   # Apple Silicon default
  Linux)
    FF_PLATFORM="linux-x86_64"
    [ "$FF_ARCH" = "aarch64" ] && FF_PLATFORM="linux-aarch64"
    if grep -qi microsoft /proc/version 2>/dev/null; then FF_WSL=1; else FF_WSL=0; fi
    ;;
  *) FF_PLATFORM="unsupported-$FF_OS-$FF_ARCH" ;;
esac
# Intel Macs: override with FF_PLATFORM=macos-x86-64 if Mozilla ships that dir.

# --- per-worker slot table -----------------------------------------------------
# w1 keeps the historical ports so existing muscle memory and MCP configs work.
slot_mar()   { echo $(( 2828 + 10 * ($1 - 1) )); }   # marionette
slot_bidi()  { echo $(( 9222 + 10 * ($1 - 1) )); }   # BiDi / remote debugging
slot_disp()  { echo $(( 100  - $1 )); }               # Xvfb display number: 99 98 97 96
slot_unit()  { [ "$1" = 1 ] && echo ff-auto-worker || echo "ff-auto-worker-w$1"; }
slot_log()   { [ "$1" = 1 ] && echo /tmp/ff-auto-worker.log || echo "/tmp/ff-auto-worker-w$1.log"; }
slot_clone() { echo "$FF_CLONES/w$1"; }
slot_mcp()   { [ "$1" = 1 ] && echo firefox-devtools || echo "firefox-devtools-w$1"; }

# portable "is anything listening on this loopback TCP port" (ss is Linux-only)
port_up() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
