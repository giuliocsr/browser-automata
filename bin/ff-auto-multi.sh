#!/usr/bin/env bash
# ff-auto-multi.sh — multi-worker orchestration (roadmap #6).
#
# N independent workers, each with its own clone of your identity, its own
# ports/display/profile — throughput only, same IP, so detection-wise this
# changes nothing (which is why it was last on the roadmap). The pacing budget
# is SHARED: every worker's extension reports to one guardian, which
# union-merges per-domain counts, so N workers cannot spend N budgets.
#
# Domain->slot affinity:  ff-auto-multi.sh assign <domain>  asks the guardian
# for a sticky least-loaded assignment. Use it: cookies for a domain stay warm
# on ONE worker, and the budget math stays honest.
#
# Usage:
#   ff-auto-multi.sh up N [--watchdog] [--windowed|--headless] [--fresh]
#   ff-auto-multi.sh status
#   ff-auto-multi.sh assign <domain>
#   ff-auto-multi.sh down [--wipe]
#   ff-auto-multi.sh mcp [--install]
#
# Connect the firefox-devtools MCP per slot: slot 1 uses the default port 2828
# (the plugin/root .mcp.json already registers it); slots >= 2 need their own
# registration — `ff-auto-multi.sh mcp` prints (or --install runs) the
# `claude mcp add` commands with the right --marionettePort.
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"

MODE=xvfb
WATCHDOG=0
FRESH=0
GUARDIAN_URL=http://127.0.0.1:2827

slots_arg() { # parse "up N [flags]" leftovers from $2..
  N="${1:?usage: ff-auto-multi.sh up N [--watchdog] [--windowed|--headless] [--fresh]}"
  shift
  for arg in "$@"; do
    case "$arg" in
      --watchdog) WATCHDOG=1 ;;
      --windowed) MODE=windowed ;;
      --headless) MODE=headless ;;
      --fresh)    FRESH=1 ;;
      *) echo "(unknown flag ignored: $arg)" ;;
    esac
  done
  [ "$N" -ge 1 ] && [ "$N" -le "$FF_MAX_SLOTS" ] || { echo "N must be 1..$FF_MAX_SLOTS" >&2; exit 64; }
}

LIVE_PROFILE=""

clone_one() { # <slot> — sticky full clone of the live profile into the slot
  local slot="$1" clone meta age_h created now
  clone=$(slot_clone "$slot")
  meta="$clone/.ff-auto-meta"
  if [ "$FRESH" = 0 ] && [ -d "$clone" ] && [ -f "$meta" ]; then
    created=$(sed -n 's/^created=//p' "$meta" | head -1); now=$(date +%s)
    age_h=$(( (now - ${created:-0}) / 3600 ))
    if [ "$age_h" -lt "${FF_STICKY_HOURS:-24}" ]; then
      echo "  w$slot: sticky clone reused (age ${age_h}h)"
      # checkpoint leftover WALs so the new worker opens clean DBs
      python3 - "$clone" <<'PYCK' >/dev/null 2>&1 || true
import sqlite3, sys, pathlib
for db in pathlib.Path(sys.argv[1]).rglob("*.sqlite"):
    if pathlib.Path(str(db) + "-wal").exists():
        try:
            c = sqlite3.connect(str(db), timeout=5)
            c.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            c.close()
        except Exception:
            pass
PYCK
      return 0
    fi
  fi
  echo "  w$slot: cloning live profile (~1-2 min)..."
  rm -rf "$clone" && mkdir -p "$clone"
  ( cd "$LIVE_PROFILE" && tar cf - \
      --exclude='cache2' --exclude='startupCache' --exclude='shader-cache' \
      --exclude='minidumps' --exclude='thumbnails' --exclude='crash-reports' \
      --exclude='saved-telemetry-pings' --exclude='./storage/default/*/cache' \
      --exclude='sessionstore.jsonlz4' --exclude='sessionstore-backups' \
      . 2>/dev/null | (cd "$clone" && tar xf -) ) || { echo "  w$slot: CLONE FAILED" >&2; return 1; }
  rm -f "$clone/lock" "$clone/.parentlock"
  printf 'created=%s\n' "$(date +%s)" > "$meta"
}

do_up() {
  LIVE_PROFILE=$("$FF_HOME/bin/ff-auto-profiles.sh") || {
    echo "ERROR: no Firefox profile found — run ff-auto-launch.sh --fresh-profile first" >&2
    exit 1
  }
  [ "$FF_OS" = Darwin ] && [ "$MODE" = xvfb ] && { MODE=windowed; echo "(macOS: windowed instead of Xvfb)"; }
  "$FF_HOME/bin/ff-auto-ensure-build.sh" "$LIVE_PROFILE" || exit 4

  # guardian FIRST (extensions push to it on boot), with the full slot count
  systemctl --user stop ff-auto-guardian 2>/dev/null
  systemctl --user reset-failed ff-auto-guardian 2>/dev/null
  if command -v systemd-run >/dev/null 2>&1 && systemctl --user is-system-running 2>/dev/null | grep -qE 'running|degraded|starting'; then
    systemd-run --user --unit=ff-auto-guardian --collect \
      --setenv=FF_MODE="$MODE" --setenv=FF_SLOTS="$N" --setenv=NOTIFY_DISPLAY="${NOTIFY_DISPLAY:-:0}" \
      python3 "$FF_HOME/bin/ff-auto-guardian.py" >/dev/null 2>&1 || true
  else
    setsid env FF_MODE="$MODE" FF_SLOTS="$N" NOTIFY_DISPLAY="${NOTIFY_DISPLAY:-:0}" \
      python3 "$FF_HOME/bin/ff-auto-guardian.py" < /dev/null >> /tmp/ff-auto-guardian.log 2>&1 &
  fi
  for _ in $(seq 1 15); do curl -sf "$GUARDIAN_URL/noop" >/dev/null 2>&1 && break; sleep 0.5; done
  curl -sf "$GUARDIAN_URL/noop" >/dev/null 2>&1 || echo "  WARN: guardian not answering"

  echo "bringing up $N worker(s), mode=$MODE..."
  local ok=0 slot slot_mode
  for slot in $(seq 1 "$N"); do
    slot_mode="$MODE"
    if [ "$MODE" = xvfb ]; then
      "$FF_HOME/bin/ff-auto-display.sh" start "$slot" >/dev/null 2>&1 || {
        echo "  w$slot: Xvfb unavailable — headless fallback for this slot"
        slot_mode=headless
      }
    fi
    clone_one "$slot" || continue
    if "$FF_HOME/bin/ff-auto-worker.sh" "$slot_mode" "$slot" >> "$(slot_log "$slot")" 2>&1; then
      echo "  w$slot: UP (marionette $(slot_mar "$slot"), mode $slot_mode)"
      ok=$((ok + 1))
    else
      echo "  w$slot: FAILED (see $(slot_log "$slot"))"
    fi
    [ "$WATCHDOG" = 1 ] && setsid bash "$FF_HOME/bin/ff-auto-watchdog.sh" "$MODE" "$slot" \
      < /dev/null >> "$(slot_log "$slot")" 2>&1 &
  done
  echo "health probes:"
  for slot in $(seq 1 "$N"); do
    port_up "$(slot_mar "$slot")" || continue
    timeout 120 python3 "$FF_HOME/bin/mctl.py" --port "$(slot_mar "$slot")" health 2>/dev/null | sed "s/^/  w$slot: /" || \
      echo "  w$slot: health probe did not answer"
  done
  echo "workers ready. Assign domains with:  ff-auto-multi.sh assign <domain>"
  [ "$N" -ge 2 ] && echo "slots >=2 need their own MCP entries:  ff-auto-multi.sh mcp"
  [ "$ok" -ge 1 ]
}

do_down() {
  local slot pidfile
  for slot in $(seq 1 "$FF_MAX_SLOTS"); do
    pidfile="/tmp/ff-auto-watchdog-w$slot.pid"
    if [ -f "$pidfile" ]; then kill "$(cat "$pidfile")" 2>/dev/null && echo "watchdog w$slot stopped"; rm -f "$pidfile"; fi
    systemctl --user stop "$(slot_unit "$slot")" 2>/dev/null && echo "worker w$slot unit stopped"
  done
  # any worker still alive outside its unit (setsid fallback / handoff relaunch)
  for slot in $(seq 1 "$FF_MAX_SLOTS"); do
    local clone; clone=$(slot_clone "$slot")
    for pid in $(pgrep -f -- "--profile $clone" 2>/dev/null); do
      exe=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
      case "$exe" in "$(readlink -f "$FF_CURRENT" 2>/dev/null)"/firefox*) kill "$pid" 2>/dev/null && echo "killed leftover w$slot pid $pid";; esac
    done
  done
  systemctl --user stop ff-auto-guardian 2>/dev/null && echo "guardian stopped"
  "$FF_HOME/bin/ff-auto-display.sh" stop-all >/dev/null 2>&1 && echo "Xvfb displays stopped"
  if [ "${1:-}" = "--wipe" ]; then
    rm -rf "$FF_CLONES" && echo "ALL profile clones WIPED"
  elif [ -d "$FF_CLONES" ]; then
    echo "profile clones KEPT (sticky; --wipe deletes)"
  fi
  echo "stack down."
}

do_status() {
  echo "== workers =="
  local slot mar
  for slot in $(seq 1 "$FF_MAX_SLOTS"); do
    mar=$(slot_mar "$slot")
    if port_up "$mar"; then st="UP  "; else st="down"; fi
    clone=$(slot_clone "$slot")
    age=""
    [ -f "$clone/.ff-auto-meta" ] && age="clone $(( ($(date +%s) - $(sed -n 's/^created=//p' "$clone/.ff-auto-meta")) / 3600 ))h"
    printf "  w%s  marionette :%-5s %s  %s  %s\n" "$slot" "$mar" "$st" ":$(slot_disp "$slot")" "$age"
  done
  echo "== guardian =="
  if curl -sf "$GUARDIAN_URL/status" >/tmp/ff-multi-status.json 2>/dev/null; then
    python3 - <<'PYEOF'
import json, time
s = json.load(open("/tmp/ff-multi-status.json"))
now = time.time() * 1000
print(f"  mode={s.get('mode')} slots={s.get('slots')} pacing={s.get('pacing_mode')} uptime={s.get('uptime_s')}s")
assign = s.get("assignments") or {}
if assign:
    print("  assignments: " + ", ".join(f"{d}->w{n}" for d, n in sorted(assign.items(), key=lambda kv: kv[1])))
frozen = {d: st.get("freezeReason") or "?" for d, st in (s.get("domains") or {}).items()
          if (st.get("frozenUntil") or 0) > now}
print("  frozen domains: " + (", ".join(f"{d} [{r}]" for d, r in frozen.items()) or "none"))
PYEOF
  else
    echo "  down"
  fi
}

do_assign() {
  local domain="${1:?usage: ff-auto-multi.sh assign <domain>}"
  curl -sf -X POST -H 'Content-Type: application/json' -d "{\"domain\":\"$domain\"}" "$GUARDIAN_URL/assign" | python3 -c '
import json, sys
a = json.load(sys.stdin)
print("domain %s -> worker slot %s" % (a["domain"], a["slot"]))
print("  marionette :%s   MCP name: %s" % (a["marionette_port"], a["mcp"]))' || {
    echo "ERROR: guardian not reachable (start the stack first: ff-auto-multi.sh up N)" >&2; exit 1; }
}

do_mcp() {
  local install="${1:-}"
  echo "# per-slot firefox-devtools MCP registrations (slot 1 = default port, plugin covers it)"
  local slot
  for slot in $(seq 2 "$FF_MAX_SLOTS"); do
    cmd=(claude mcp add "$(slot_mcp "$slot")" --scope user -- npx -y @mozilla/firefox-devtools-mcp@latest --connect-existing --marionettePort "$(slot_mar "$slot")")
    if [ "$install" = "--install" ]; then
      "${cmd[@]}" && echo "  registered $(slot_mcp "$slot")"
    else
      printf '  %s\n' "$(printf '%q ' "${cmd[@]}")"
    fi
  done
  [ "$install" = "--install" ] || echo "# run with --install to execute them"
}

case "${1:-}" in
  up)     shift; slots_arg "$@"; do_up ;;
  down)   shift; do_down "${1:-}" ;;
  status) do_status ;;
  assign) do_assign "${2:?usage: ff-auto-multi.sh assign <domain>}" ;;
  mcp)    do_mcp "${2:-}" ;;
  *) cat >&2 <<'EOF'
usage: ff-auto-multi.sh <command>
  up N [--watchdog] [--windowed|--headless] [--fresh]   bring N workers up (1..4)
  status                                               per-slot + guardian overview
  assign <domain>                                      sticky domain->slot assignment
  down [--wipe]                                        stop everything (keep/wipe clones)
  mcp [--install]                                      per-slot MCP registration commands
EOF
     exit 64 ;;
esac
