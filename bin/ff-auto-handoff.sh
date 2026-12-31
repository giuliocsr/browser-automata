#!/usr/bin/env bash
# ff-auto-handoff.sh — CAPTCHA handoff to the human, for ONE worker slot.
#
# Called by the guardian when a challenge page is detected on that slot:
#   to-screen [slot] : relaunch that worker VISIBLE on the real display with
#                      the same clone/ports/stealth, and notify the user. The
#                      human solves the challenge ONCE by hand. We NEVER
#                      auto-solve — every auto-solved captcha trains their
#                      detectors and burns the profile's accumulated trust.
#   to-xvfb   [slot] : after the extension reports the domain cleared, relaunch
#                      the worker back onto its hidden Xvfb display.
#
# Guard: refuses to (re)launch anything unless that slot's marionette is up —
# if the user already tore the stack down mid-solve we must not resurrect it.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
DIR="${1:?usage: ff-auto-handoff.sh <to-screen|to-xvfb> [slot] [url]}"
SLOT="${2:-1}"
URL="${3:-}"
MAR=$(slot_mar "$SLOT")

worker_alive() { port_up "$MAR"; }
notify() { DISPLAY="${NOTIFY_DISPLAY:-:0}" notify-send -t 30000 -u critical "$1" "$2" 2>/dev/null || true; }

MODEFILE="/tmp/ff-auto-wmode-w$SLOT"
find_worker_window() {
  DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool search --class '[Ff]irefox' 2>/dev/null | while read -r wid; do
    geo=$(DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool getwindowgeometry --shell "$wid" 2>/dev/null | grep -E '^(WIDTH|HEIGHT)' | tr '\n' ' ')
    case "$geo" in *WIDTH=12[0-9][0-9]*) echo "$wid"; return;;
    esac
  done
}

if [ "$(cat "$MODEFILE" 2>/dev/null)" = "windowed-offscreen" ]; then
  # SAME-SESSION handoff: the worker already runs windowed on the real
  # display with its window parked offscreen. Reveal it — no restart, the
  # live page state (mounted captcha, filled form) carries over untouched.
  case "$DIR" in
    to-screen)
      worker_alive || { echo "handoff: no live worker on w$SLOT"; exit 0; }
      # THE one notification: captcha detected, window spawned
      notify "CAPTCHA — solve it in the Firefox window (worker $SLOT)" \
        "The browser window is on your screen; it hides itself when done."
      WID=$(find_worker_window | head -1)
      if [ -n "$WID" ]; then
        DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowmove "$WID" 40 40 2>/dev/null
        DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowactivate --sync "$WID" 2>/dev/null
        DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowraise "$WID" 2>/dev/null
        echo "revealed window $WID (same session, no restart)"
      else
        echo "handoff: worker window not found on the real display" >&2; exit 1
      fi
      exit 0 ;;
    to-xvfb)
      WID=$(find_worker_window | head -1)
      [ -n "$WID" ] && DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowmove "$WID" 2400 100 2>/dev/null
      echo "window parked offscreen again"  # silent by policy: no popup
      exit 0 ;;
  esac
fi

case "$DIR" in
  to-screen)
    worker_alive || { echo "handoff: no live worker on w$SLOT — nothing to hand off"; exit 0; }
    notify "ff-auto: CAPTCHA needs you (worker $SLOT)" \
      "A challenge page came up. A Firefox window is opening on your screen — solve it once, the automation returns to hiding afterwards."
    # shellcheck disable=SC2086  # START_URL is a single token or empty
    "$FF_HOME/bin/ff-auto-worker.sh" windowed "$SLOT" "" $URL || {
      notify "ff-auto: handoff FAILED" "worker w$SLOT relaunch on the real display failed — see $(slot_log "$SLOT")"
      exit 1; }
    notify "ff-auto: window ready" "Solve the challenge in the Firefox window. It closes itself when the page clears."
    ;;
  to-xvfb)
    worker_alive || { echo "handoff: no live worker on w$SLOT — staying down"; exit 0; }
    # make sure the fake monitor is still there before hiding the worker again
    "$FF_HOME/bin/ff-auto-display.sh" start "$SLOT" >/dev/null 2>&1 || {
      notify "ff-auto: staying visible" "Xvfb could not be restarted — worker w$SLOT left on screen."; exit 1; }
    "$FF_HOME/bin/ff-auto-worker.sh" xvfb "$SLOT" || {
      echo "handoff relaunch failed (see $(slot_log "$SLOT"))" >&2
      exit 1; }
    ;;
  *) echo "usage: $0 <to-screen|to-xvfb> [slot]" >&2; exit 64 ;;
esac
