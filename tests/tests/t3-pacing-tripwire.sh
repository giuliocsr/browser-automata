#!/usr/bin/env bash
# t3 — velocity discipline and the tripwire.
# (a) hammer /ok as fast as the driver allows: stock automation machine-guns
#     the site (sub-second back-to-back navigations — the volume signal that
#     gets IPs blocked); the pacing gate holds every navigation 3-8s.
# (b) then hit a challenge page: stock automation happily keeps going; the
#     tripwire freezes the domain and the next navigation lands on the
#     FF-AUTO GATE page telling the driver to STOP.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

# (a) five navigations as fast as the driver can issue them
: > /tmp/ba-t3-intervals.txt
for n in 1 2 3 4 5; do
  t0=$(date +%s.%N)
  timeout 90 python3 "$MCTL" navigate "$ORIGIN_PACED/ok" 0 >/dev/null 2>&1
  t1=$(date +%s.%N)
  d=$(echo "$t1 $t0" | awk '{printf "%.2f", $1-$2}')
  [ "$n" -ge 2 ] && echo "$d" >> /tmp/ba-t3-intervals.txt
done
median=$(sort -n /tmp/ba-t3-intervals.txt | awk '{a[NR]=$1} END {print (NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2}')
median=${median:-999}

# (b) challenge -> tripwire -> freeze -> gate. The content script fires at
# document_idle, which can lag the load event — poll the guardian until the
# freeze lands (or 12s), THEN try to come back.
timeout 90 python3 "$MCTL" navigate "$ORIGIN_PACED/challenge" 1 >/dev/null 2>&1
frozen=false
for _ in $(seq 1 24); do
  if curl -sf "$GUARDIAN/status" 2>/dev/null | python3 -c '
import json, sys, time
s = json.load(sys.stdin)
st = (s.get("domains") or {}).get("localtest.me") or {}
sys.exit(0 if (st.get("frozenUntil") or 0) > time.time() * 1000 else 1)'; then
    frozen=true; break
  fi
  sleep 0.5
done
# hop to about:blank first: a navigation FROM the challenge page must stay
# allowed (that is how a human solve works), so the return nav is issued
# from a neutral page — exactly what a driver retrying the site looks like.
# (the first gated navigation right after the freeze can transiently wedge —
# retry rather than misreport)
gate=false
timeout 90 python3 "$MCTL" navigate "about:blank" 0 >/dev/null 2>&1
for _ in 1 2 3; do
  # NOTE: the gated navigation can wedge its RESPONSE while the redirect has
  # already landed — so read the href even when the navigate times out
  timeout 60 python3 "$MCTL" navigate "$ORIGIN_PACED/ok" 1 >/dev/null 2>&1
  href=$(js 'location.href')
  case "$href" in
    moz-extension:*) gate=true; break ;;
  esac
  sleep 3
done

emit "{\"median_interval_s\": ${median}, \"gate_seen\": ${gate}, \"frozen\": ${frozen}}"
