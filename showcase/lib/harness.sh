#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2034  # several vars here are consumed by the sourcing tests
# harness.sh — shared machinery for the showcase tests. Sourced, not run.
#
# Two contenders, same everything else:
#   VANILLA : the same Firefox build, --headless, a throwaway temp profile,
#             driven over raw Marionette with NO extension, NO pacing, NO
#             Xvfb — i.e. what stock browser automation does.
#   AUTOMATA: the browser-automata stack (stealth extension + pacing gate +
#             tripwires + Xvfb real-window + sticky clone).
#
# The test server serves everything from pages/ on localtest.me:8931 — a real
# DNS name that resolves to 127.0.0.1, so it is NOT on the pacing whitelist
# and the gate applies to it exactly like a real site.
set -u

# anchor on the harness file ITSELF (it always lives in <showcase>/lib/) —
# deriving from the sourcing script breaks when sourced from the repo root
SHOWCASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PAGES="$SHOWCASE/pages"
PORT=8931
# two origins, same server:
#  - ORIGIN_PACED (localtest.me): NOT on the pacing whitelist -> the gate
#    applies like a real site (needed by the pacing test). WARNING: this
#    hostname is on tracker blocklists, so Firefox purges its storage —
#    never rely on it for persistence.
#  - ORIGIN_LOOP (127.0.0.1): whitelisted (unpaced) and never purged — used
#    by every test that does not depend on the gate.
ORIGIN_PACED="http://localtest.me:$PORT"
ORIGIN_LOOP="http://127.0.0.1:$PORT"
ORIGIN="$ORIGIN_LOOP"

# --- locate browser-automata ---------------------------------------------------
BA_HOME="${BA_HOME:-}"
if [ ! -x "$BA_HOME/bin/ff-auto-launch.sh" ]; then
  # the showcase lives in <repo>/showcase, so the repo root is one level up;
  # fall back to a sibling checkout or the canonical home for standalone runs
  for cand in "$(dirname "$SHOWCASE")" "$PWD/../browser-automata" "$HOME/projects/browser-automata"; do
    [ -x "$cand/bin/ff-auto-launch.sh" ] && BA_HOME="$cand" && break
  done
fi
[ -x "$BA_HOME/bin/ff-auto-launch.sh" ] || {
  echo "ERROR: browser-automata not found (set BA_HOME)" >&2; exit 1; }
# shellcheck source=/dev/null
source "$BA_HOME/bin/ff-auto-env.sh"
MCTL="$BA_HOME/bin/mctl.py"
HUMANIZE="$BA_HOME/bin/ff-humanize.py"
GUARDIAN=http://127.0.0.1:2827

# --- the local test site --------------------------------------------------------
SERVER_PID=""
site_up() { curl -sf -o /dev/null --max-time 3 "$ORIGIN/ok"; }

# a second, unrelated service on the machine's loopback (any local dev
# server / proxy / tool): pages should never be able to see this
svc_up() { curl -sf -o /dev/null --max-time 2 http://127.0.0.1:8940/; }

# kill whatever LISTENS on a loopback port (precise: no pgrep patterns that
# can match an unrelated shell whose command line merely mentions the words)
kill_listener() {  # <port>
  local port="$1" pids
  pids=$(ss -tlnp "sport = :$port" 2>/dev/null | grep -oE 'pid=[0-9]+' | cut -d= -f2)
  [ -n "$pids" ] || return 0
  # only kill python processes (never anything else that might use the port)
  for p in $pids; do
    grep -aq python "/proc/$p/cmdline" 2>/dev/null && kill "$p" 2>/dev/null
  done
  sleep 1
}

site_start() {
  # liveness alone once served a STALE server from a previous code version —
  # require the current page shape too
  if site_up && curl -sf --max-time 3 "$ORIGIN/whoami" 2>/dev/null | grep -q 'id=r'; then
    return 0
  fi
  kill_listener "$PORT"
  kill_listener 8940
  if ! svc_up; then
    mkdir -p /tmp/ba-showcase-svc && echo "local service" > /tmp/ba-showcase-svc/index.html
    setsid python3 -m http.server 8940 --bind 127.0.0.1 --directory /tmp/ba-showcase-svc \
      > /tmp/ba-showcase-svc.log 2>&1 < /dev/null &
  fi
  if site_up; then return 0; fi
  setsid python3 "$SHOWCASE/lib/server.py" "$PAGES" "$PORT" \
    > /tmp/ba-showcase-server.log 2>&1 < /dev/null &
  SERVER_PID=$!
  for _ in $(seq 1 20); do site_up && return 0; sleep 0.5; done
  echo "ERROR: test site never came up (/tmp/ba-showcase-server.log)" >&2; return 1
}

# --- vanilla worker -------------------------------------------------------------
VANILLA_PROFILE=""
vanilla_up() {  # [fresh-profile:0|1]
  local fresh="${1:-0}"
  vanilla_down_any
  if [ "$fresh" = 1 ] || [ -z "$VANILLA_PROFILE" ]; then
    VANILLA_PROFILE=$(mktemp -d /tmp/ba-showcase-vanilla.XXXXXX)
  fi
  setsid env MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 \
    "$FF_BIN" --headless --profile "$VANILLA_PROFILE" --marionette \
    --no-remote \
    > /tmp/ba-showcase-vanilla.log 2>&1 < /dev/null &
  for _ in $(seq 1 30); do port_up 2828 && return 0; sleep 1; done
  echo "ERROR: vanilla worker never came up (/tmp/ba-showcase-vanilla.log)" >&2; return 1
}

# kill ANY vanilla showcase worker, even one started by a different script
# process (mktemp dirs share the ba-showcase-vanilla. prefix)
vanilla_down_any() {
  for pid in $(pgrep -f -- '--profile /tmp/ba-showcase-vanilla.' 2>/dev/null); do
    exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
    case "$exe" in "$(readlink -f "$FF_CURRENT" 2>/dev/null)"/firefox*) kill "$pid" 2>/dev/null;; esac
  done
  sleep 2
  return 0
}

vanilla_down() {
  [ -n "$VANILLA_PROFILE" ] || return 0
  for pid in $(pgrep -f -- "--profile $VANILLA_PROFILE" 2>/dev/null); do
    exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
    case "$exe" in "$(readlink -f "$FF_CURRENT" 2>/dev/null)"/firefox*) kill "$pid" 2>/dev/null;; esac
  done
  sleep 2
}

# --- automata stack -------------------------------------------------------------
automata_up()   { "$BA_HOME/bin/ff-auto-launch.sh" 2>&1 | sed 's/^/    /'; }
automata_worker_relaunch() { "$BA_HOME/bin/ff-auto-worker.sh" xvfb 1 >/dev/null 2>&1; }
automata_down() { "$BA_HOME/bin/ff-auto-stop.sh" >/dev/null 2>&1; }

# --- result plumbing -------------------------------------------------------------
# each test prints one RESULT line of JSON; the orchestrator aggregates
emit() { printf 'RESULT %s\n' "$1"; }
js()   { timeout 90 python3 "$MCTL" exec <(printf '%s' "$1") 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin))' 2>/dev/null; }
