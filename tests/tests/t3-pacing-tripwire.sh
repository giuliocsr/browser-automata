#!/usr/bin/env bash
# t3 — velocity telemetry and tripwire detection (observe mode).
# (a) five rapid navigations: by design the tool NEVER self-limits (user
#     policy 2026-12-31: sites decide) — fast navs are correct behavior;
#     the telemetry must still COUNT them.
# (b) a challenge page: vanilla is blind; browser-automata DETECTS it,
#     emits the event, and has the handoff ready — without blocking.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

: > /tmp/ba-t3-intervals.txt
for _ in 1 2 3 4 5; do
  t0=$(date +%s.%N)
  timeout 90 python3 "$MCTL" navigate "$ORIGIN_PACED/ok" 0 >/dev/null 2>&1
  t1=$(date +%s.%N)
  d=$(echo "$t1 $t0" | awk '{printf "%.2f", $1-$2}')
  echo "$d" >> /tmp/ba-t3-intervals.txt
done
median=$(sort -n /tmp/ba-t3-intervals.txt | awk '{a[NR]=$1} END {print (NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2}')
median=${median:-999}

# (b) challenge -> DETECTED (event in guardian), never blocked
timeout 90 python3 "$MCTL" navigate "$ORIGIN_PACED/challenge" 1 >/dev/null 2>&1
detected=false
for _ in $(seq 1 24); do
  if curl -sf "$GUARDIAN/status" 2>/dev/null | python3 -c '
import json, sys
s = json.load(sys.stdin)
ok = any(e.get("type") in ("challenge", "http-block") and e.get("domain") == "localtest.me"
        for e in (s.get("events") or []))
sys.exit(0 if ok else 1)'; then
    detected=true; break
  fi
  sleep 0.5
done
# nothing self-blocked: the return navigation must reach the site
timeout 90 python3 "$MCTL" navigate "$ORIGIN_PACED/ok" 1 >/dev/null 2>&1
href=$(js 'location.href')
not_blocked=$( [[ "$href" == *":8931/ok"* ]] && echo true || echo false )

emit "{\"median_interval_s\": ${median}, \"detected\": ${detected}, \"not_blocked\": ${not_blocked}}"
