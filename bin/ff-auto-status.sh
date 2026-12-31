#!/usr/bin/env bash
# ff-auto-status.sh — one-glance health of the automation stack.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"

"$FF_HOME/bin/ff-auto-multi.sh" status

echo "== guardian port =="
port_up 2827 && echo "  :2827 LISTENING" || echo "  :2827 DOWN"
echo "== displays =="
for slot in $(seq 1 "$FF_MAX_SLOTS"); do
  d=$(slot_disp "$slot")
  [ -S "/tmp/.X11-unix/X$d" ] && echo "  :$d UP (w$slot)" || true
done
true
echo "== stealth (live navigation check, slot 1) =="
if port_up 2828; then
  timeout 30 python3 "$FF_HOME/bin/mctl.py" navigate https://example.com/ 1 >/dev/null 2>&1 \
    && echo "  navigation OK (full check: bin/ff-auto-test.sh before connecting the MCP)" \
    || echo "  marionette not answering to new clients (MCP may hold the session — that's alive)"
else
  echo "  skipped (worker down)"
fi
echo "== last worker journal entries =="
journalctl --user -u ff-auto-worker -n 3 --no-pager 2>/dev/null | tail -3 || true
