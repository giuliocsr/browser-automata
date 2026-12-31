#!/usr/bin/env bash
# run-showcase.sh — the head-to-head: vanilla browser automation vs browser-automata.
#
# Phase VANILLA: same Firefox build, --headless, throwaway profile, raw
#                Marionette, no extension, no pacing — stock automation.
# Phase AUTOMATA: the full browser-automata stack.
#
# Each test (tests/t*.sh) runs once per phase and prints RESULT <json>. This
# script aggregates both sides into one table where every row should read
# "vanilla EXPOSED/LOST ... automata PROTECTED/KEPT ...". A row where
# automata does NOT win fails the showcase (exit 1).
set -u
SHOWCASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$SHOWCASE/lib/harness.sh"

OUT="$SHOWCASE/results/showcase.json"
mkdir -p "$SHOWCASE/results"
: > "$OUT"

phase() {  # <vanilla|automata> <test...>
  local variant="$1"; shift
  echo "------------------------------------------------------------------"
  echo " PHASE: $variant"
  echo "------------------------------------------------------------------"
  for t in "$@"; do
    name=$(basename "$t" .sh)
    line=$(bash "$SHOWCASE/tests/$t" "$variant" 2>/tmp/ba-showcase-test.err | grep '^RESULT ')
    payload="${line#RESULT }"
    if [ -z "$payload" ]; then
      payload="{\"error\":\"no result\"}"
      echo "  $name produced no result; stderr tail:" >&2
      tail -5 /tmp/ba-showcase-test.err | sed 's/^/    /' >&2
    fi
    echo "  $name: $payload"
    python3 - "$variant" "$name" "$payload" "$OUT" <<'PYJ'
import json, sys
variant, name, payload, out = sys.argv[1:5]
try:
    obj = json.loads(payload)
except ValueError:
    obj = {"error": payload}
obj["_variant"] = variant
with open(out, "a") as f:
    f.write(json.dumps({name: obj}) + "\n")
PYJ
  done
}

echo "==== browser-automata showcase: vanilla vs automata ===="
site_start || exit 1

# t5 restarts its browser, so it runs last; t3 freezes localtest.me in the
# automata phase, so the unfreeze between t3 and t5 is load-bearing
vanilla_up || exit 1
phase vanilla t1-stealth-webdriver.sh t2-loopback-shield.sh t4-trusted-input.sh t3-pacing-tripwire.sh t5-sticky-identity.sh
vanilla_down

automata_up || exit 1
phase automata t1-stealth-webdriver.sh t2-loopback-shield.sh t4-trusted-input.sh t3-pacing-tripwire.sh
curl -sf -X POST -H 'Content-Type: application/json' -d '{"domain":"localtest.me"}' \
     "$GUARDIAN/unfreeze" >/dev/null 2>&1 || true
phase automata t5-sticky-identity.sh
automata_down

echo ""
echo "=================================================================="
python3 - "$OUT" <<'PYT'
import json, sys

rows = {}
for line in open(sys.argv[1]):
    rec = json.loads(line)
    for name, obj in rec.items():
        rows.setdefault(name, {})[obj.pop("_variant", "?")] = obj

def get(row, v, k):
    return (row.get(v) or {}).get(k)

CONTRAST = {
    "t1-stealth-webdriver": lambda r: (
        get(r, "vanilla", "webdriver") == "true" and get(r, "automata", "webdriver") == "false",
        f"webdriver={get(r,'vanilla','webdriver')} -> {get(r,'automata','webdriver')}"),
    "t2-loopback-shield": lambda r: (
        get(r, "vanilla", "svc8940") == "ANSWERED" and get(r, "automata", "svc8940") == "refused"
        and get(r, "automata", "control") == "refused",
        f"page can reach a loopback service: {get(r,'vanilla','svc8940')} -> {get(r,'automata','svc8940')} "
        f"(closed-port control: {get(r,'automata','control')})"),
    "t3-pacing-tripwire": lambda r: (
        (get(r, "vanilla", "median_interval_s") or 99) < 1.5
        and (get(r, "automata", "median_interval_s") or 0) >= 2.0
        and get(r, "vanilla", "gate_seen") is False
        and get(r, "automata", "gate_seen") is True
        and get(r, "automata", "frozen") is True,
        f"median back-to-back nav: {get(r,'vanilla','median_interval_s')}s -> {get(r,'automata','median_interval_s')}s; "
        f"challenge froze domain+gate: {get(r,'vanilla','gate_seen')} -> {get(r,'automata','frozen')}/{get(r,'automata','gate_seen')}"),
    "t4-trusted-input": lambda r: (
        get(r, "vanilla", "keyTrusted") is False and get(r, "automata", "keyTrusted") is True
        and get(r, "automata", "clickTrusted") is True,
        f"event.isTrusted (key/click): {get(r,'vanilla','keyTrusted')}/{get(r,'vanilla','clickTrusted')} -> "
        f"{get(r,'automata','keyTrusted')}/{get(r,'automata','clickTrusted')}"),
    "t5-sticky-identity": lambda r: (
        get(r, "vanilla", "returning") is False and get(r, "automata", "returning") is True,
        f"returning-visitor cookie across restarts: {get(r,'vanilla','returning')} -> {get(r,'automata','returning')}"),
}

ORDER = ["t1-stealth-webdriver", "t2-loopback-shield", "t3-pacing-tripwire",
         "t4-trusted-input", "t5-sticky-identity"]
LABEL = {
    "t1-stealth-webdriver": "bot-flag stealth",
    "t2-loopback-shield": "debug-port shield",
    "t3-pacing-tripwire": "pacing + tripwire",
    "t4-trusted-input": "trusted (real) input",
    "t5-sticky-identity": "sticky identity",
}

fails = 0
print(f"| {'feature':<22} | vanilla browser automation      | browser-automata |")
print(f"|{'-'*24}|{'-'*33}|{'-'*20}|")
for name in ORDER:
    if name not in rows:
        print(f"| {LABEL[name]:<22} | MISSING                         | MISSING            |")
        fails += 1
        continue
    ok, detail = CONTRAST[name](rows[name])
    print(f"| {LABEL[name]:<22} | {'FAILS — ' + detail:<31} | {'WINS' if ok else 'NO WIN':<18} |")
    if not ok:
        fails += 1
print()
if fails:
    print(f"SHOWCASE: {fails} row(s) did not demonstrate the advantage — investigate results/showcase.json")
    sys.exit(1)
print("SHOWCASE: every feature demonstrates vanilla failing where browser-automata succeeds.")
PYT
