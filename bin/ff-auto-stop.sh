#!/usr/bin/env bash
# ff-auto-stop.sh — tear the automation stack down cleanly (all worker slots).
#   - stops every watchdog and worker unit (+ leftover worker processes by exe)
#   - stops the guardian daemon and every Xvfb fake monitor
#   - KEEPS the profile clones by default (sticky-daily: the same warm identity
#     is reused until it ages past 24h) — use --wipe to delete them NOW
#     (they hold your full browser identity!)
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
WIPE=0
[ "${1:-}" = "--wipe" ] && WIPE=1

if [ "$WIPE" = 1 ]; then
  exec "$FF_HOME/bin/ff-auto-multi.sh" down --wipe
else
  exec "$FF_HOME/bin/ff-auto-multi.sh" down
fi
