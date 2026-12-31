#!/usr/bin/env bash
# ff-auto-display.sh — provision and manage the per-worker Xvfb fake monitors.
#
# The worker renders into a REAL window on an in-memory display instead of
# --headless: the whole "headless browser" detection family has nothing to see,
# and xdotool can later type/move REAL OS input into that window (humanize).
# Each worker slot gets its own display (w1 :99, w2 :98, ...) so windows never
# overlap and humanize coordinates stay unambiguous.
#
# No root needed on Linux: if Xvfb isn't installed system-wide we download the
# distro debs (apt download needs no privileges) and extract them under
# $FF_DATA/xvfb — all shared libs resolve from the system.
# macOS has no X server: ensure/start fail with exit 1 and the launcher falls
# back to windowed mode.
#
# Usage:
#   ff-auto-display.sh ensure               provision if needed; prints the Xvfb path
#   ff-auto-display.sh start   [slot]       ensure + (re)start the slot's display
#   ff-auto-display.sh stop    [slot]       stop that slot's display (default 1)
#   ff-auto-display.sh stop-all             stop every browser-automata Xvfb
#   ff-auto-display.sh status  [slot]       up/down + binary in use
#
# Env: FF_XVFB_SIZE (default 1920x1080x24)
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
SIZE="${FF_XVFB_SIZE:-1920x1080x24}"

disp_for() { echo ":$(slot_disp "${1:-1}")"; }
pidfile_for() { echo "/tmp/ff-auto-xvfb-$(disp_for "$1" | tr -d ':').pid"; }

system_xvfb() { command -v Xvfb 2>/dev/null; }

prefix_xvfb() {
  [ -x "$FF_XVFB_PREFIX/root/usr/bin/Xvfb" ] || return 1
  echo "$FF_XVFB_PREFIX/root/usr/bin/Xvfb"
}

alive() { [ -S "/tmp/.X11-unix/X$(disp_for "$1" | tr -d ':')" ]; }

# --- ensure: provision the local prefix if no system Xvfb ----------------------
do_ensure() {
  if SYSBIN=$(system_xvfb); then echo "$SYSBIN"; return 0; fi
  if PFXBIN=$(prefix_xvfb); then echo "$PFXBIN"; return 0; fi
  if [ "$FF_OS" = Darwin ]; then
    echo "ERROR: macOS has no X server — Xvfb mode is unavailable; use --windowed/--headless" >&2
    return 1
  fi
  echo "(no system Xvfb — provisioning a local copy (no root needed)...)" >&2
  command -v apt >/dev/null 2>&1 || { echo "ERROR: no apt and no Xvfb (Debian/Ubuntu/WSL only)" >&2; return 1; }
  TMPD=$(mktemp -d) || return 1
  if ! (cd "$TMPD" && apt download xvfb xserver-common >/dev/null 2>&1); then
    echo "ERROR: apt download xvfb failed (offline? no apt?)" >&2
    rm -rf "$TMPD"; return 1
  fi
  mkdir -p "$FF_XVFB_PREFIX/root"
  for deb in "$TMPD"/*.deb; do dpkg -x "$deb" "$FF_XVFB_PREFIX/root/" || { rm -rf "$TMPD" "$FF_XVFB_PREFIX"; return 1; }; done
  rm -rf "$TMPD"
  PFXBIN=$(prefix_xvfb) || { echo "ERROR: extraction produced no Xvfb" >&2; return 1; }
  # capability smoke test on a scratch display (never a worker display)
  if ! smoke_ok "$PFXBIN"; then
    echo "ERROR: provisioned Xvfb failed its smoke test" >&2; return 1
  fi
  echo "$PFXBIN"
}

smoke_ok() {  # bin
  launch_xvfb "$1" ":90"
  sleep 1.5
  local ok=0
  xdpyinfo -display :90 >/dev/null 2>&1 && ok=1
  kill_display ":90"
  [ "$ok" = 1 ]
}

launch_xvfb() {  # bin display
  local bin="$1" disp="$2"
  if [ "$(basename "$bin")" = Xvfb ] && [ "${bin#"$FF_XVFB_PREFIX"}" != "$bin" ]; then
    LD_LIBRARY_PATH="$FF_XVFB_PREFIX/root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
      XKB_BINDIR=/usr/bin \
      setsid "$bin" "$disp" -screen 0 "$SIZE" -nolisten tcp \
      >/tmp/ff-auto-xvfb.log 2>&1 < /dev/null &
  else
    setsid "$bin" "$disp" -screen 0 "$SIZE" -nolisten tcp \
    >/tmp/ff-auto-xvfb.log 2>&1 < /dev/null &
  fi
}

kill_display() {  # display string like :99 — kills ONLY that display's Xvfb
  local disp="$1" pid args
  for pid in $(pgrep -x Xvfb); do
    args=$(ps -o args= -p "$pid" 2>/dev/null) || continue
    printf '%s\n' "$args" | grep -qw -- "$disp" || continue
    kill "$pid" 2>/dev/null
  done
}

do_start() {
  local slot="${1:-1}"
  alive "$slot" && { echo "Xvfb already up on $(disp_for "$slot")"; return 0; }
  ENSURE_OUT=$(do_ensure)   # provisioning messages went to stderr already
  BIN=$(printf '%s\n' "$ENSURE_OUT" | tail -1)
  if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
    echo "ERROR: Xvfb unavailable (see messages above)" >&2
    return 1
  fi
  kill_display "$(disp_for "$slot")" 2>/dev/null   # stale socket/zombie
  launch_xvfb "$BIN" "$(disp_for "$slot")"
  for _ in $(seq 1 20); do alive "$slot" && break; sleep 0.5; done
  alive "$slot" && echo "Xvfb up on $(disp_for "$slot") ($SIZE, slot $slot)" || {
    echo "ERROR: Xvfb never came up (see /tmp/ff-auto-xvfb.log)" >&2; return 1; }
}

do_stop() {
  kill_display "$(disp_for "${1:-1}")"
  rm -f "$(pidfile_for "${1:-1}")"
  sleep 0.5
  alive "${1:-1}" || echo "Xvfb $(disp_for "${1:-1}") down"
}

do_stop_all() {
  local n
  for n in $(seq 1 "$FF_MAX_SLOTS"); do
    kill_display "$(disp_for "$n")" 2>/dev/null
    rm -f "$(pidfile_for "$n")"
  done
  echo "all browser-automata Xvfb displays stopped"
}

do_status() {
  local slot="${1:-1}"
  if alive "$slot"; then echo "up on $(disp_for "$slot")"; else echo "down"; fi
  echo "binary: $(system_xvfb || prefix_xvfb || echo 'NOT provisioned')"
}

case "${1:-}" in
  ensure)   do_ensure ;;
  start)    shift; do_start "${1:-1}" ;;
  stop)     shift; do_stop "${1:-1}" ;;
  stop-all) do_stop_all ;;
  status)   shift; do_status "${1:-1}" ;;
  *) echo "usage: $0 ensure|start [slot]|stop [slot]|stop-all|status [slot]" >&2; exit 64 ;;
esac
