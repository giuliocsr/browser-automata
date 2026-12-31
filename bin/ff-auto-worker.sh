#!/usr/bin/env bash
# ff-auto-worker.sh — (re)start ONE automation worker in a given display mode.
# Single place that knows how to launch Firefox + stealth + window geometry, so
# the launcher, multi-worker orchestrator, watchdog and captcha handoff all
# relaunch IDENTICALLY.
#
# Usage: ff-auto-worker.sh <xvfb|windowed|headless> [slot] [profile-dir] [start-url]
#   slot        1..4 (default 1). Slot 1 keeps the historical ports/paths.
#   profile-dir overrides the slot's clone (used by the seed-profile bootstrap).
# Exit: 0 ok | 2 marionette never came up | 3 stealth install failed
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
MODE="${1:?usage: ff-auto-worker.sh <xvfb|windowed|headless> [slot] [profile-dir]}"
SLOT="${2:-1}"
PROFILE_OVERRIDE="${3:-}"
START_URL="${4:-}"
MCTL="$FF_HOME/bin/mctl.py"
MAR=$(slot_mar "$SLOT")
BIDI=$(slot_bidi "$SLOT")
UNIT=$(slot_unit "$SLOT")
LOG=$(slot_log "$SLOT")
MARKER=/tmp/ff-auto-reviving-w$SLOT
CLONE_DIR="$PROFILE_OVERRIDE"
[ -n "$CLONE_DIR" ] || CLONE_DIR=$(slot_clone "$SLOT")
[ "$SLOT" -ge 1 ] && [ "$SLOT" -le "$FF_MAX_SLOTS" ] || { echo "bad slot: $SLOT (1..$FF_MAX_SLOTS)" >&2; exit 64; }

date +%s > "$MARKER"   # watchdog: a relaunch is in flight, don't double-revive

case "$MODE" in
  xvfb)     DISPLAY_SET=":$(slot_disp "$SLOT")"; HEADLESS="";   RECT="1920 1080 0 0" ;;
  windowed) DISPLAY_SET="${FF_REAL_DISPLAY:-:0}"; HEADLESS="";  RECT="1280 900 $((40 + 80 * (SLOT - 1))) 40" ;;
  headless) DISPLAY_SET="";    HEADLESS="--headless"; RECT="" ;;
  *) echo "bad mode: $MODE" >&2; rm -f "$MARKER"; exit 64 ;;
esac

# --- kill whatever worker is running for THIS slot (never other slots, never
# the user's browser): match the worker by its --profile argument, which is
# unique per slot. --------------------------------------------------------------
systemctl --user stop "$UNIT" 2>/dev/null
systemctl --user reset-failed "$UNIT" 2>/dev/null
# /proc/<pid>/exe resolves symlinks, so match against the REAL build dir
REAL_BUILD_DIR=$(readlink -f "$FF_CURRENT" 2>/dev/null || echo "$FF_CURRENT")
kill_slot() {
  local pid exe
  for pid in $(pgrep -f -- "--profile $CLONE_DIR"); do
    exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
    case "$exe" in "$REAL_BUILD_DIR"/firefox-bin|"$REAL_BUILD_DIR"/firefox) kill "$1" "$pid" 2>/dev/null ;; esac
  done
}
# graceful-first: TERM only the main process so Firefox flushes profile
# storage (localStorage/cookies) before the sweep — the same data-safety
# property KillMode=mixed provides for the systemd path
MAIN=$(pgrep -f -- "--profile $CLONE_DIR" | head -1)
[ -n "$MAIN" ] && kill TERM "$MAIN" 2>/dev/null
for _ in 1 2 3 4 5 6; do pgrep -f -- "--profile $CLONE_DIR" >/dev/null || break; sleep 1; done
kill_slot KILL
# kill -9 leaves stale profile locks; without this the replacement worker
# opens the profile but never brings up marionette/BiDi
rm -f "$CLONE_DIR/lock" "$CLONE_DIR/.parentlock"

# --- launch --------------------------------------------------------------------
# Port layout: BiDi takes an explicit --remote-debugging-port value (the bare
# flag would default to 9222 and collide across slots). Marionette's port is
# PROFILE-PREF driven (--marionette-port is ignored by Firefox) — non-default
# slots get theirs written into the clone's user.js.
if [ "$MAR" != 2828 ]; then
  printf 'user_pref("marionette.port", %s);\n' "$MAR" > "$CLONE_DIR/user.js"
elif [ -f "$CLONE_DIR/user.js" ]; then
  grep -v 'marionette.port' "$CLONE_DIR/user.js" > "$CLONE_DIR/user.js.tmp" && mv "$CLONE_DIR/user.js.tmp" "$CLONE_DIR/user.js"
fi
ENVS=(MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 MOZ_ALLOW_DOWNGRADE=1 GDK_BACKEND=x11)
[ -n "$DISPLAY_SET" ] && ENVS+=("DISPLAY=$DISPLAY_SET")
# xvfb/headless run under a systemd user unit (cgroup isolation, journald).
# WINDOWED workers deliberately run OUTSIDE it: the unit has no GPU access,
# so WebGL context-loses in a loop there (breaks Cloudflare Turnstile and
# any GPU-using page); with the session environment the real GPU works.
if [ "$MODE" != windowed ] && command -v systemd-run >/dev/null 2>&1 && systemctl --user is-system-running 2>/dev/null | grep -qE 'running|degraded|starting'; then
  SETENVS=()
  for e in "${ENVS[@]}"; do SETENVS+=("--setenv=$e"); done
  # KillMode=mixed: on stop, SIGTERM goes ONLY to the main process so Firefox
  # can shut down gracefully and flush profile storage (localStorage, cookies)
  # — the default croup-wide TERM aborts content processes mid-flush and the
  # sticky identity silently loses data written near the end of a session.
  systemd-run --user --unit="$UNIT" --collect --property=KillMode=mixed "${SETENVS[@]}" \
    "$FF_BIN" $HEADLESS --profile "$CLONE_DIR" --marionette \
    --remote-debugging-port "$BIDI" --no-remote > "$LOG" 2>&1
else
  setsid env "${ENVS[@]}" \
    "$FF_BIN" $HEADLESS --profile "$CLONE_DIR" --marionette \
    --remote-debugging-port "$BIDI" --no-remote >> "$LOG" 2>&1 < /dev/null &
fi

for _ in $(seq 1 30); do
  port_up "$MAR" && break
  sleep 1
done
if ! port_up "$MAR"; then
  echo "ERROR: marionette :$MAR never came up (slot $SLOT mode=$MODE, see $LOG)" >&2
  rm -f "$MARKER"; exit 2
fi

# --- stealth extension (temporary addons die with the process) -----------------
# Install from a per-slot copy with the slot number injected, so pacing events
# can name the worker and the guardian can hand off the RIGHT one.
EXTCOPY="/tmp/ff-auto-ext-w$SLOT"
rm -rf "$EXTCOPY" && cp -r "$FF_EXT_SRC" "$EXTCOPY"
printf 'var FF_SLOT = %s;\n' "$SLOT" > "$EXTCOPY/slot.js"
ADDON_ID=$(timeout 60 python3 "$MCTL" --port "$MAR" addon-install "$EXTCOPY" 2>/dev/null)
if [ -z "$ADDON_ID" ]; then
  echo "ERROR: stealth extension install failed — worker runs WITHOUT the webdriver patch" >&2
  rm -f "$MARKER"; exit 3
fi

# --- window geometry (real window modes) ----------------------------------------
[ -n "$RECT" ] && timeout 30 python3 "$MCTL" --port "$MAR" rect $RECT >/dev/null 2>&1

# --- open ON the page that needs a human (CAPTCHA handoff): the projected
# window must arrive ready-to-solve, never on a blank tab -------------------------
if [ -n "$START_URL" ]; then
  timeout 60 python3 "$MCTL" --port "$MAR" navigate "$START_URL" 1 >/dev/null 2>&1 || true
fi

# --- reveal-based handoff support: a windowed worker can run HIDDEN by
# parking its window offscreen; the handoff then just moves it into view —
# no process restart, so the live page state (a mounted captcha, a filled
# form) survives and the human takes over the EXACT session the driver had.
MODEFILE="/tmp/ff-auto-wmode-w$SLOT"
if [ "$MODE" = windowed ] && [ "${FF_OFFSCREEN:-0}" = 1 ]; then
  echo "windowed-offscreen" > "$MODEFILE"
  ( sleep 2; DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool search --class '[Ff]irefox' 2>/dev/null | while read -r wid; do
      geo=$(DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool getwindowgeometry --shell "$wid" 2>/dev/null | grep -E '^(WIDTH|HEIGHT)' | tr '\n' ' ')
      case "$geo" in *WIDTH=12[0-9][0-9]*) DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowmove "$wid" 2400 100 2>/dev/null ;; esac
    done ) &
elif [ -n "$MODE" ]; then
  echo "$MODE" > "$MODEFILE"
fi

# --- surface the window when projected normally (user's own windows can
# otherwise sit on top and hide the captcha the human must solve)
if [ "$MODE" = windowed ] && [ "${FF_OFFSCREEN:-0}" != 1 ] && command -v xdotool >/dev/null 2>&1; then
  ( sleep 2; DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool search --class '[Ff]irefox' 2>/dev/null | while read -r wid; do
      geo=$(DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool getwindowgeometry --shell "$wid" 2>/dev/null | grep -E '^(WIDTH|HEIGHT)' | tr '\n' ' ')
      case "$geo" in *WIDTH=12[0-9][0-9]*) DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowactivate "$wid" 2>/dev/null; DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowraise "$wid" 2>/dev/null ;; esac
    done ) &
fi

rm -f "$MARKER"
echo "worker w$SLOT up (mode=$MODE, marionette=$MAR, stealth=$ADDON_ID)"
