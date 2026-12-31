#!/usr/bin/env bash
# ff-auto-solvewindow.sh — the CLEAN SOLVE WINDOW: the last-resort CAPTCHA handoff.
#
# Some challenges (4chan's Turnstile, verified live 2026-12-31) detect the
# driver's loopback debug ports (marionette/BiDi) and loop forever, even with
# the stealth extension shielding them. The answer is to hand the SAME profile
# to the human in a window with ZERO automation attached: no debug ports, no
# extension, no driver — indistinguishable from their personal browser.
#
# Flow (driven by the guardian or by hand):
#   1. kills the driven worker (profile lock; cookies live in the profile)
#   2. opens a visible, port-less Firefox on <url> (the challenge/post page)
#   3. waits for the human: either they close the window themselves, or the
#      watcher sees the clearance cookie (cf_clearance|cf_chl) land in the jar
#   4. relaunches the driven worker (same profile: the solve persists)
#
# Usage: ff-auto-solvewindow.sh <url> [slot]
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
URL="${1:?usage: ff-auto-solvewindow.sh <url> [slot]}"
SLOT="${2:-1}"
CLONE=$(slot_clone "$SLOT")
MODE_BEFORE=$(cat "/tmp/ff-auto-wmode-w$SLOT" 2>/dev/null || echo xvfb)
REAL_BUILD_DIR=$(readlink -f "$FF_CURRENT" 2>/dev/null || echo "$FF_CURRENT")

notify() { DISPLAY="${NOTIFY_DISPLAY:-:0}" notify-send -t 0 -u critical "$1" "$2" 2>/dev/null || true; }

# 1. stop the driven worker on this slot (graceful, flushes cookies)
kill_mine() {
  for pid in $(pgrep -f -- "--profile $CLONE"); do
    exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
    case "$exe" in "$REAL_BUILD_DIR"/firefox*) kill "$1" "$pid" 2>/dev/null ;; esac
  done
}
MAIN=$(pgrep -f -- "--profile $CLONE" | head -1)
[ -n "$MAIN" ] && kill TERM "$MAIN" 2>/dev/null
for _ in 1 2 3 4 5; do pgrep -f -- "--profile $CLONE" >/dev/null || break; sleep 1; done
kill_mine KILL
rm -f "$CLONE/lock" "$CLONE/.parentlock"

# 2. clean solve window: same profile, NO marionette, NO BiDi, NO extension
notify "Solve it by hand — clean window" "This Firefox has no automation attached. Solve the challenge (and submit, if you are posting); it closes itself when you are done."
setsid env DISPLAY="${FF_REAL_DISPLAY:-:0}" GDK_BACKEND=x11 \
  "$FF_BIN" --profile "$CLONE" --no-remote "$URL" \
  >/tmp/ff-auto-solvewindow.log 2>&1 < /dev/null &
sleep 3
# surface it above whatever the user has fullscreen
DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool search --class '[Ff]irefox' 2>/dev/null | while read -r wid; do
  geo=$(DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool getwindowgeometry --shell "$wid" 2>/dev/null | grep -E '^(WIDTH|HEIGHT)' | tr '\n' ' ')
  case "$geo" in *WIDTH=1[0-9][0-9][0-9]*) DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowactivate --sync "$wid" 2>/dev/null; DISPLAY="${FF_REAL_DISPLAY:-:0}" xdotool windowraise "$wid" 2>/dev/null ;; esac
done

# 3. wait for the human: window closed by them, or a clearance cookie landed
cookie_epoch() {  # newest mtime among clearance-ish cookies in the jar
  python3 - "$CLONE" <<'PYP' 2>/dev/null || echo 0
import sqlite3, shutil, tempfile, os, sys
src = os.path.join(sys.argv[1], "cookies.sqlite")
tmp = tempfile.mkdtemp()
for ext in ("", "-wal", "-shm"):
    try: shutil.copy(src + ext, os.path.join(tmp, "c" + ext))
    except FileNotFoundError: pass
try:
    c = sqlite3.connect(os.path.join(tmp, "c"))
    row = c.execute("SELECT MAX(creationTime) FROM moz_cookies WHERE name IN ('cf_clearance','cf_chl_cv_n_2')").fetchone()
    print(int(row[0] or 0) // 1000000)  # creationTime is MICROseconds
except Exception:
    print(0)
PYP
}
START=$(date +%s)
while true; do
  pgrep -f -- "--profile $CLONE" >/dev/null || { echo "solve window closed by user"; break; }
  CE=$(cookie_epoch); [ "$CE" -ge "$START" ] 2>/dev/null && { echo "clearance cookie landed (epoch $CE)"; sleep 5; break; }
  sleep 3
done

# 4. close the solve window (if still open) and resume the driven worker
kill_mine TERM; sleep 2; kill_mine KILL
rm -f "$CLONE/lock" "$CLONE/.parentlock"
if [ "$MODE_BEFORE" = "windowed-offscreen" ]; then
  FF_OFFSCREEN=1 "$FF_HOME/bin/ff-auto-worker.sh" windowed "$SLOT"
else
  "$FF_HOME/bin/ff-auto-worker.sh" "$MODE_BEFORE" "$SLOT"
fi
echo "driven worker resumed ($MODE_BEFORE)"
