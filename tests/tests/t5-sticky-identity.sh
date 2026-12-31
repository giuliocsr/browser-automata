#!/usr/bin/env bash
# t5 — sticky identity (the returning browser).
# Stock automation runs on a throwaway profile per session: every run is a
# stranger with no cookies — the classic "new twin" signal sites weight
# against you. browser-automata reuses the same clone all day: markers set
# in run 1 are still there in run 2.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

if [ "$1" = vanilla ]; then
  vanilla_up 1 >/dev/null 2>&1          # throwaway profile A
  timeout 90 python3 "$MCTL" navigate "$ORIGIN/set-marker" 1 >/dev/null 2>&1
  vanilla_down_any
  vanilla_up 1 >/dev/null 2>&1          # FRESH throwaway profile B — the vanilla pattern
  timeout 90 python3 "$MCTL" navigate "$ORIGIN/whoami" 1 >/dev/null 2>&1
  body=$(js 'document.body.innerText')
  vanilla_down_any
else
  automata_up >/dev/null 2>&1
  timeout 90 python3 "$MCTL" navigate "$ORIGIN/set-marker" 1 >/dev/null 2>&1
  sleep 4   # let Firefox's lazy localStorage flush fire before the stop
  automata_down
  sleep 3
  automata_up >/dev/null 2>&1           # sticky clone reused
  timeout 90 python3 "$MCTL" navigate "$ORIGIN/whoami" 1 >/dev/null 2>&1
  body=$(js 'document.body.innerText')
fi

ret=$(printf '%s' "$body" | python3 -c 'import json,sys; print(str(json.load(sys.stdin).get("returning")).lower())' 2>/dev/null || echo null)
emit "{\"returning\": ${ret:-null}}"
