#!/usr/bin/env bash
# ff-auto-watchdog.sh — keeps ONE worker slot alive (OPT-IN, --watchdog).
# Started (detached, via setsid) by the launcher or ff-auto-multi.sh. Exits
# when that slot's clone dir is deleted (= session over). Revival is delegated
# to ff-auto-worker.sh so the launcher, watchdog and captcha handoff all
# relaunch identically (display mode, stealth reinstall, window geometry).
#
# Args: MODE (xvfb|windowed|headless) SLOT [PIDFILE]
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
MODE="${1:?usage: ff-auto-watchdog.sh <xvfb|windowed|headless> SLOT [pidfile]}"
SLOT="${2:?usage: ff-auto-watchdog.sh <mode> SLOT [pidfile]}"
PIDFILE="${3:-/tmp/ff-auto-watchdog-w$SLOT.pid}"
MAR=$(slot_mar "$SLOT")
CLONE_DIR=$(slot_clone "$SLOT")
LOG=$(slot_log "$SLOT")
MARKER=/tmp/ff-auto-reviving-w$SLOT

echo $$ > "$PIDFILE"
FAILS=0

ts() { date '+%Y-%m-%d %H:%M:%S'; }

while [ -d "$CLONE_DIR" ]; do
  sleep 15

  # a relaunch is in flight (launcher / handoff / a previous revival) — the
  # worker is SUPPOSED to be down; don't double-revive
  if [ -f "$MARKER" ] && [ $(( $(date +%s) - $(cat "$MARKER" 2>/dev/null || echo 0) )) -lt 90 ]; then
    continue
  fi

  # Xvfb first: a dead fake monitor wedges the windowed worker invisibly
  if [ "$MODE" = xvfb ] && [ ! -S "/tmp/.X11-unix/X$(slot_disp "$SLOT")" ]; then
    echo "$(ts) watchdog(w$SLOT): Xvfb :$(slot_disp "$SLOT") gone — restarting it" >> "$LOG"
    "$FF_HOME/bin/ff-auto-display.sh" start "$SLOT" >> "$LOG" 2>&1 || true
  fi

  if timeout 20 python3 "$FF_HOME/bin/mctl.py" --port "$MAR" status >/dev/null 2>&1; then
    FAILS=0
    continue
  fi

  # grace: a worker younger than 45s may still be opening its ports
  NEWEST=$(pgrep -f -- "--profile $CLONE_DIR" | while read -r p; do
    exe=$(readlink /proc/$p/exe 2>/dev/null) || continue
    case "$exe" in "$(readlink -f "$FF_CURRENT" 2>/dev/null)"/firefox*) echo $p;; esac
  done | xargs -r ps -o pid=,etimes= 2>/dev/null | sort -k2 -n | head -1 | awk '{print $2}')
  if [ -n "${NEWEST:-}" ] && [ "$NEWEST" -lt 45 ]; then
    echo "$(ts) watchdog(w$SLOT): unhealthy but worker only ${NEWEST}s old - granting grace" >> "$LOG"
    continue
  fi

  FAILS=$((FAILS + 1))
  if [ "$FAILS" -gt 3 ]; then
    echo "$(ts) watchdog(w$SLOT): $FAILS consecutive failures - backing off 120s (kill-loop?)" >> "$LOG"
    sleep 120
  fi
  echo "$(ts) watchdog(w$SLOT): marionette unhealthy, reviving (streak $FAILS, mode $MODE)" >> "$LOG"
  "$FF_HOME/bin/ff-auto-worker.sh" "$MODE" "$SLOT" >> "$LOG" 2>&1
done
rm -f "$PIDFILE"
echo "$(ts) watchdog(w$SLOT): clone gone, exiting" >> "$LOG"
