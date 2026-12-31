#!/usr/bin/env bash
# t2 — the debug-port probe.
# Pages fetch loopback ports and distinguish "refused" from "a remote
# debugger answered". Stock automation leaves the BiDi HTTP server on :9222
# wide open to page JS. The extension cancels all page->loopback requests,
# so every probe looks like nothing is listening.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
timeout 90 python3 "$MCTL" navigate "$ORIGIN/loopback-probe.html" 2 >/dev/null 2>&1
r=$(js 'document.getElementById("r").textContent')
python3 - "$r" <<'PY' || emit '{"error":"probe page did not answer"}'
import json, sys
raw = sys.argv[1].strip()
o = json.loads(raw[raw.index("{"):raw.rindex("}")+1])
emit = {"svc8940": o.get("svc8940"), "marionette2828": o.get("marionette2828"),
        "control": o.get("closed59999")}
print("RESULT " + json.dumps(emit))
PY
