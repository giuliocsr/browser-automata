#!/usr/bin/env bash
# t1 — the bot flag every stock driver raises.
# A detector page reads navigator.webdriver. Marionette-driven Firefox
# reports true (W3C: an active session => automation). The stealth extension
# redefines it to false IN THE PAGE REALM.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
timeout 90 python3 "$MCTL" navigate "$ORIGIN/webdriver-check.html" 1 >/dev/null 2>&1
v=$(js 'document.getElementById("r").textContent')
case "$v" in
  *true*)  w=true ;;
  *false*) w=false ;;
  *)       w="unreadable:$v" ;;
esac
emit "{\"webdriver\": \"$w\"}"
