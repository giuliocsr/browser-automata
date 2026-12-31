#!/usr/bin/env bash
# ff-auto-test.sh — end-to-end self-test of a worker slot.
# Checks: worker up, Xvfb real-window rendering, navigation, stealth active in
# the PAGE realm, pacing gate enforcing, speed on two real sites.
# Exits non-zero on any failure. Run BEFORE connecting the firefox-devtools MCP
# (the single marionette session makes these probes SKIP while the MCP is
# connected).
# Usage: ff-auto-test.sh [slot]
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
SLOT="${1:-1}"
MAR=$(slot_mar "$SLOT")
fail=0

echo "== 1. worker (slot $SLOT) =="
if systemctl --user is-active "$(slot_unit "$SLOT")" >/dev/null 2>&1 || port_up "$MAR"; then
  echo "   PASS (worker answering)"
else
  echo "   FAIL (no worker on :$MAR)"; exit 1
fi

echo "== 2. ports + display =="
port_up "$MAR" && echo "   PASS (marionette $MAR)" || { echo "   FAIL (marionette $MAR down)"; fail=1; }
port_up "$(slot_bidi "$SLOT")" && echo "   PASS (BiDi $(slot_bidi "$SLOT"))" || { echo "   FAIL (BiDi down)"; fail=1; }
port_up 2827 && echo "   PASS (guardian 2827)" || echo "   WARN (guardian down — pacing state invisible, notifications off)"
if [ -S "/tmp/.X11-unix/X$(slot_disp "$SLOT")" ]; then
  echo "   PASS (Xvfb :$(slot_disp "$SLOT") up — real-window rendering)"
else
  echo "   WARN (Xvfb down — worker running headless or windowed?)"
fi

echo "== 3. stealth + pacing (mctl health) =="
RESULT=$(timeout 120 python3 "$FF_HOME/bin/mctl.py" --port "$MAR" health 2>/dev/null)
if [ -z "$RESULT" ]; then
  echo "   SKIP/FAIL: marionette not answering (MCP holds the session? run before connecting MCP)"; fail=1
else
  echo "$RESULT" | sed 's/^/   /'
  echo "$RESULT" | grep -q '^stealth: PASS' || fail=1
  echo "$RESULT" | grep -q 'pacing:.*ACTIVE' || echo "   WARN: pacing gate did not enforce on the probe"
fi

echo "== 4. speed =="
for url in https://www.wikipedia.org/ https://example.com/; do
  t0=$(date +%s.%N)
  timeout 45 python3 "$FF_HOME/bin/mctl.py" --port "$MAR" navigate "$url" >/dev/null 2>&1 || { echo "   FAIL ($url)"; fail=1; continue; }
  t1=$(date +%s.%N)
  echo "   $(echo "$t1 $t0" | awk '{printf "%.1fs", $1-$2}')  $url"
done

[ "$fail" = 0 ] && echo "SELF-TEST: ALL PASS" || { echo "SELF-TEST: FAILURES PRESENT"; exit 1; }
