#!/usr/bin/env bash
# t4 — trusted input.
# Script-driven automation synthesizes DOM events; every listener sees
# isTrusted=false (sites reject or flag them). browser-automata's humanize
# layer injects REAL OS input (xdotool/XTEST into the Xvfb window), so
# events arrive with isTrusted=true, exactly like a physical keyboard/mouse.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
timeout 90 python3 "$MCTL" navigate "$ORIGIN/input-trust.html" 1 >/dev/null 2>&1

if [ "$1" = vanilla ]; then
  # what stock automation does: synthesize the events from script
  js '(function(){const q=document.getElementById("q");
      q.dispatchEvent(new MouseEvent("click",{bubbles:true}));
      q.dispatchEvent(new KeyboardEvent("keydown",{key:"a",bubbles:true}));
      return 1})()' >/dev/null
else
  # real OS input through the humanize layer
  read -r OX OY DPR <<< "$(js '[window.mozInnerScreenX, window.mozInnerScreenY, window.devicePixelRatio||1].join(" ")')"
  read -r RX RY RW RH <<< "$(js '(()=>{const r=document.getElementById("q").getBoundingClientRect(); return [r.x,r.y,r.width,r.height].join(" ")})()')"
  cx=$(python3 -c "print(int($OX + ($RX + $RW/2) * $DPR))")
  cy=$(python3 -c "print(int($OY + ($RY + $RH/2) * $DPR))")
  python3 "$HUMANIZE" click "$cx" "$cy"
  python3 "$HUMANIZE" type "hi"
fi
r=$(js 'document.getElementById("r").textContent')
python3 - "$r" <<'PY'
import json, sys
raw = sys.argv[1].strip()
o = json.loads(raw[raw.index("{"):raw.rindex("}")+1])
print("RESULT " + json.dumps({"clickTrusted": o.get("clickTrusted"), "keyTrusted": o.get("keyTrusted")}))
PY
