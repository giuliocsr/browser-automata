#!/usr/bin/env bash
# ff-auto-launch.sh — one-shot authenticated stealth worker launcher (slot 1).
# For several workers at once use ff-auto-multi.sh.
#
# Steps:
#   1. Resolves roots: FF_HOME (this repo, script-relative) and FF_DATA
#      (${CLAUDE_PLUGIN_DATA:-~/.local/share/browser-automata}).
#   2. Finds your REAL Firefox profile automatically (snap / native / flatpak /
#      WSL Windows-side; override with --profile or FF_PROFILE).
#      --fresh-profile instead: bootstrap a seed identity — launches a VISIBLE
#      Firefox you log into (and Import from Chrome if your logins live there);
#      later regular launches clone that seed like any real profile.
#   3. Provisions the version-matched Firefox build under FF_DATA (downloads
#      the official Mozilla tarball; mismatch silently breaks BiDi/Marionette).
#   4. Clones the profile with STICKY-DAILY semantics: the same clone is reused
#      all day (one returning browser, not a new twin per session); re-cloned
#      when >24h old or with --fresh. Live-mode clones get the SQLite
#      coherence pass; reuse gets a WAL checkpoint.
#   5. Starts the guardian (127.0.0.1:2827): durable pacing state, domain->slot
#      assignment, notifications, captcha handoff, curl-able /status.
#   6. REAL-WINDOW rendering: default mode = genuine windowed Firefox on an
#      Xvfb fake monitor (no --headless tells; xdotool-ready for humanize).
#      Provisioned without root. macOS (no X server) falls back to windowed.
#   7. Launches the worker (systemd user unit, own cgroup; marionette :2828,
#      BiDi :9222), installs the stealth extension, sizes the window.
#   8. Health-probes: page-realm navigator.webdriver + PACING self-test.
#   9. Optional --watchdog: revive the worker every 15s if marionette dies.
#
# Exit codes: 0 ok | 1 no profile found / clone unrecoverable | 2 launch failed
#             | 3 stealth failed | 4 firefox build provisioning failed
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"

MODE=xvfb
WATCHDOG=0
SYNC=1
FRESH=0
BOOTSTRAP=0
PROFILE_OVERRIDE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --windowed)      MODE=windowed; echo "(windowed mode: worker will appear on the real display)" ;;
    --headless)      MODE=headless; echo "(headless mode forced — headless tells are back; prefer the default)" ;;
    --watchdog)      WATCHDOG=1 ;;
    --no-sync)       SYNC=0 ;;
    --fresh)         FRESH=1 ;;
    --fresh-profile) BOOTSTRAP=1 ;;
    --profile)       shift; PROFILE_OVERRIDE="${1:-}";;
    --profile=*)     PROFILE_OVERRIDE="${1#--profile=}" ;;
    *) echo "(unknown flag ignored: $1)" ;;
  esac
  shift
done

MCTL="$FF_HOME/bin/mctl.py"
STICKY_HOURS="${FF_STICKY_HOURS:-24}"

# --- auto-slot: each Claude session gets its own worker (clone, ports,
# display). Slot 1 keeps the historical defaults so a single-session setup
# is indistinguishable from before; concurrent sessions get w2, w3, w4.
# Override with FF_SLOT=N to pin a specific slot.
#
# Session key resolution (most-specific first, BEFORE slot selection so
# find_free_slot can read the previous slot):
#   1. FF_AUTO_SESSION_ID env var (set by the MCP wrapper or the caller)
#   2. The controlling TTY (works for interactive terminals only)
#   3. A unique per-invocation key (prevents shared-state collisions)
# GNU tty prints "not a tty" to STDOUT when headless — we check content.
SESSION_TTY=""
if [ -n "${FF_AUTO_SESSION_ID:-}" ]; then
  SESSION_TTY="env_${FF_AUTO_SESSION_ID}"
else
  _TTY_RAW=$(tty 2>/dev/null)
  case "$_TTY_RAW" in
    /dev/*) SESSION_TTY=$(echo "$_TTY_RAW" | tr '/' '_') ;;
    *) SESSION_TTY="" ;;
  esac
fi
[ -z "$SESSION_TTY" ] && SESSION_TTY="pid_$$"
SESSION_DIR="/tmp/ff-auto-sessions"
mkdir -p "$SESSION_DIR"

find_free_slot() {
  local s prev
  # prefer this session's previous slot (keeps the sticky clone warm)
  if [ -f "$SESSION_DIR/$SESSION_TTY.slot" ]; then
    prev=$(cat "$SESSION_DIR/$SESSION_TTY.slot" 2>/dev/null)
    if [ -n "$prev" ] && [ "$prev" -ge 1 ] && [ "$prev" -le 4 ]; then
      echo "$prev"
      return
    fi
  fi
  for s in 1 2 3 4; do
    port_up "$(slot_mar $s)" || { echo "$s"; return; }
  done
  echo 1  # all ports busy — reuse slot 1
}
SLOT="${FF_SLOT:-$(find_free_slot)}"
CLONE_DIR=$(slot_clone "$SLOT")
META="$CLONE_DIR/.ff-auto-meta"
LOG=$(slot_log "$SLOT")
WATCHDOG_PIDFILE=/tmp/ff-auto-watchdog-w$SLOT.pid
MAR=$(slot_mar "$SLOT")
mkdir -p "$FF_DATA" "$FF_CLONES" "$FF_BUILD_ROOT"

# reap zombie MCP processes that hold a session on our port
for pid in $(pgrep -f "firefox-devtools-mcp.*connect-existing" 2>/dev/null); do
  if ss -tnp 2>/dev/null | grep ":$MAR " | grep -q "pid=$pid,"; then
    kill "$pid" 2>/dev/null
    echo "(reaped zombie MCP process $pid holding :$MAR)"
  fi
done

echo "$MAR" > "$SESSION_DIR/$SESSION_TTY.port"
echo "$SLOT" > "$SESSION_DIR/$SESSION_TTY.slot"

if [ "$SLOT" != 1 ]; then
  echo "(concurrent session detected: slot $SLOT — marionette :$MAR, clone $CLONE_DIR, tty $(tty 2>/dev/null || echo none))"
fi

# --- macOS guard: no X server -> real-window mode becomes windowed ------------
if [ "$FF_OS" = Darwin ] && [ "$MODE" = xvfb ]; then
  echo "(macOS has no X server: running WINDOWED instead of Xvfb — the window will be visible)"
  MODE=windowed
fi
[ "${FF_WSL:-0}" = 1 ] && echo "(WSL detected: real-display mode uses WSLg; Windows-side profiles are auto-detected)"

# ==============================================================================
#  --fresh-profile: bootstrap a seed identity (visible session, no cloning yet)
# ==============================================================================
if [ "$BOOTSTRAP" = 1 ]; then
  LIVE_PROFILE="$FF_SEED"
  mkdir -p "$FF_SEED"
  "$FF_HOME/bin/ff-auto-ensure-build.sh" latest || exit 4
  echo ""
  echo "======================================================================"
  echo " Bootstrap: a VISIBLE Firefox is starting on the SEED profile."
  echo " 1. Log in to the accounts you want to automate."
  if ls -d "$HOME/.config/google-chrome" "$HOME/.config/chromium" \
        "$HOME/.config/BraveSoftware/Brave-Browser" "$HOME/.config/microsoft-edge" \
        "$HOME/Library/Application Support/Google/Chrome" >/dev/null 2>&1; then
    echo " 2. Your Chrome/Chromium/Brave/Edge profile was detected: import it now"
    echo "    (Firefox menu -> Bookmarks -> Import bookmarks and settings ->"
    echo "     Chrome...; brings cookies, history, passwords)."
  fi
  echo " 3. When done, stop it (ff-auto-stop.sh or close the window). The next"
  echo "    regular ff-auto-launch.sh clones THIS seed like a real profile."
  echo "======================================================================"
  "$FF_HOME/bin/ff-auto-worker.sh" windowed 1 "$FF_SEED" || exit 2
  echo "seed session running. Stop it when your logins/import are done."
  exit 0
fi

# --- 1. find the live profile ---------------------------------------------------
LIVE_PROFILE=$("$FF_HOME/bin/ff-auto-profiles.sh" ${PROFILE_OVERRIDE:+--profile "$PROFILE_OVERRIDE"})
if [ -z "$LIVE_PROFILE" ]; then
  echo "ERROR: no Firefox profile found (looked in snap/native/flatpak/WSL locations)." >&2
  echo "       Install Firefox and use it once, or bootstrap an identity with:" >&2
  echo "         ff-auto-launch.sh --fresh-profile" >&2
  exit 1
fi
echo "(live profile: $LIVE_PROFILE)"
LIVE_PERSONAL=0
if pgrep -af firefox | grep -v "bash -c" | grep -v pgrep | grep -v browser-automata | grep -qv firefox-devtools-mcp; then
  LIVE_PERSONAL=1
  echo "(live mode: personal Firefox is running — hot clone + SQLite verification)"
fi

# --- 2. kill leftover slot-1 worker + watchdog ----------------------------------
if [ -f "$WATCHDOG_PIDFILE" ]; then
  kill "$(cat "$WATCHDOG_PIDFILE")" 2>/dev/null
  rm -f "$WATCHDOG_PIDFILE"
fi

# --- 3. provision the version-matched Firefox build under FF_DATA ---------------
if [ "$SYNC" = 1 ]; then
  "$FF_HOME/bin/ff-auto-ensure-build.sh" "$LIVE_PROFILE" || exit 4
else
  [ -x "$FF_BIN" ] || { echo "ERROR: no Firefox build at $FF_BIN — run without --no-sync" >&2; exit 4; }
fi

# --- 4. profile clone: sticky-daily (reuse) or full clone + verify ----------------
clone_age_h() {
  [ -f "$META" ] || { echo 999999; return; }
  CREATED=$(sed -n 's/^created=//p' "$META" | head -1)
  NOW=$(date +%s)
  echo $(( (NOW - ${CREATED:-0}) / 3600 ))
}

if [ "$FRESH" = 0 ] && [ -d "$CLONE_DIR" ] && [ "$(clone_age_h)" -lt "$STICKY_HOURS" ]; then
  AGE=$(clone_age_h)
  echo "[1/4] sticky clone: reusing today's profile (age ${AGE}h < ${STICKY_HOURS}h)"
  echo "      checkpointing any leftover WAL journals from the last run..."
  CKOUT=$(python3 - "$CLONE_DIR" <<'PYCK'
import sqlite3, sys, pathlib
bad = []
for db in pathlib.Path(sys.argv[1]).rglob("*.sqlite"):
    wal = pathlib.Path(str(db) + "-wal")
    if not wal.exists():
        continue
    try:
        c = sqlite3.connect(str(db), timeout=5)
        c.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        c.close()
    except Exception:
        bad.append(str(db))
print(",".join(bad))
PYCK
  ) || CKOUT=CRASH
  if [ -n "$CKOUT" ] && [ "$CKOUT" != CRASH ]; then
    echo "      some databases unreadable — re-cloning to be safe"
    FRESH=1
  elif [ "$CKOUT" = CRASH ]; then
    echo "      checkpoint pass crashed — re-cloning to be safe"
    FRESH=1
  fi
fi

if [ "$FRESH" = 1 ] || [ ! -d "$CLONE_DIR" ]; then
  if [ "$LIVE_PERSONAL" = 1 ]; then
    echo "[1/4] cloning profile while Firefox is running (live mode, ~1-2 min)..."
  else
    echo "[1/4] cloning live profile (this takes ~1 min)..."
  fi
  rm -rf "$CLONE_DIR" && mkdir -p "$CLONE_DIR"
  ( cd "$LIVE_PROFILE" && tar cf - \
      --exclude='cache2' --exclude='startupCache' --exclude='shader-cache' \
      --exclude='minidumps' --exclude='thumbnails' --exclude='crash-reports' \
      --exclude='saved-telemetry-pings' --exclude='./storage/default/*/cache' \
      --exclude='sessionstore.jsonlz4' --exclude='sessionstore-backups' \
      . 2>/dev/null | (cd "$CLONE_DIR" && tar xf -) ) || { echo "ERROR: clone failed" >&2; exit 2; }
  rm -f "$CLONE_DIR/lock" "$CLONE_DIR/.parentlock"
  printf 'created=%s\n' "$(date +%s)" > "$META"

  # SQLite coherence pass (fresh LIVE-mode clones only): torn WAL pairs are
  # re-copied from the live source with movement detection; auth-critical DBs
  # that still fail -> abort. Only the disposable CLONE is touched.
  if [ "$LIVE_PERSONAL" = 1 ]; then
    echo "      verifying SQLite coherence of hot clone..."
    VERIFIED=0; REPAIRED=0; FAILED=""
    while IFS= read -r -d '' db; do
      ok=0
      for attempt in 1 2 3 4; do
        if python3 - "$db" <<'PYV'
import sqlite3, sys
try:
    c = sqlite3.connect(sys.argv[1], timeout=5)
    r = c.execute("PRAGMA integrity_check").fetchone()[0]
    try: c.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    except Exception: pass
    c.close()
    sys.exit(0 if r == "ok" else 1)
except Exception:
    sys.exit(1)
PYV
        then ok=1; break; fi
        srcdb="$LIVE_PROFILE/${db#"$CLONE_DIR"/}"
        [ -f "$srcdb" ] || break
        [ "$attempt" -eq 1 ] || REPAIRED=$((REPAIRED+1))
        s1="$(stat -c '%s:%Y' "$srcdb" 2>/dev/null)|$(stat -c '%s:%Y' "$srcdb-wal" 2>/dev/null)"
        cp -f "$srcdb" "$db" 2>/dev/null
        if [ -f "$srcdb-wal" ]; then cp -f "$srcdb-wal" "$db-wal" 2>/dev/null; else rm -f "$db-wal"; fi
        rm -f "$db-shm"
        s2="$(stat -c '%s:%Y' "$srcdb" 2>/dev/null)|$(stat -c '%s:%Y' "$srcdb-wal" 2>/dev/null)"
        [ "$s1" = "$s2" ] || sleep 1   # source moved mid-copy; re-copy on next round
      done
      if [ "$ok" = 1 ]; then VERIFIED=$((VERIFIED+1)); continue; fi
      rel="${db#"$CLONE_DIR"/}"
      FAILED="$FAILED $rel"
      rm -f "$db" "$db-wal" "$db-shm"
    done < <(find "$CLONE_DIR" -type f -name '*.sqlite' -print0)
    CRIT_FAILED=""
    for rel in $FAILED; do
      case "$rel" in
        cookies.sqlite|webappsstore.sqlite|storage/*) CRIT_FAILED="$CRIT_FAILED $rel" ;;
      esac
    done
    if [ -n "$CRIT_FAILED" ]; then
      echo "ERROR: auth-critical DB(s) unreadable even after repair:$CRIT_FAILED" >&2
      echo "       Close personal Firefox and re-run for a clean clone." >&2
      exit 1
    fi
    echo "      $VERIFIED databases verified clean, $REPAIRED pair re-copies${FAILED:+, dropped for rebuild:${FAILED}}"
  fi
fi
du -sh "$CLONE_DIR"

# --- 5. guardian (durable pacing state, notifications, handoff) ------------------
 guardian_running_slots() {
  curl -sf http://127.0.0.1:2827/status 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin).get('slots',0))" 2>/dev/null || echo 0
}
if [ "$(guardian_running_slots)" -ge 2 ]; then
  echo "      guardian already running in multi-worker mode — leaving it alone"
else
  systemctl --user stop ff-auto-guardian 2>/dev/null
  systemctl --user reset-failed ff-auto-guardian 2>/dev/null
  if command -v systemd-run >/dev/null 2>&1 && systemctl --user is-system-running 2>/dev/null | grep -qE 'running|degraded|starting'; then
    systemd-run --user --unit=ff-auto-guardian --collect \
      --setenv=FF_MODE="$MODE" --setenv=FF_SLOTS=1 --setenv=NOTIFY_DISPLAY="${NOTIFY_DISPLAY:-:0}" \
      python3 "$FF_HOME/bin/ff-auto-guardian.py" >/dev/null 2>&1 || true
  else
    setsid env FF_MODE="$MODE" FF_SLOTS=1 NOTIFY_DISPLAY="${NOTIFY_DISPLAY:-:0}" \
      python3 "$FF_HOME/bin/ff-auto-guardian.py" < /dev/null >> /tmp/ff-auto-guardian.log 2>&1 &
  fi
fi
for _ in $(seq 1 15); do
  curl -sf http://127.0.0.1:2827/noop >/dev/null 2>&1 && break
  sleep 0.5
done
curl -sf http://127.0.0.1:2827/noop >/dev/null 2>&1 \
  && echo "      guardian up (state: curl http://127.0.0.1:2827/status)" \
  || echo "      WARN: guardian not answering — pacing falls back to extension defaults"

# --- 6. display: Xvfb real-window rendering (default mode) ------------------------
if [ "$MODE" = xvfb ]; then
  if ! "$FF_HOME/bin/ff-auto-display.sh" start "$SLOT"; then
    echo "      WARN: Xvfb unavailable — falling back to HEADLESS (headless tells are back!)" >&2
    MODE=headless
  fi
fi

# --- 7. launch worker + stealth + window geometry ---------------------------------
echo "[2/4] launching worker (mode=$MODE)..."
"$FF_HOME/bin/ff-auto-worker.sh" "$MODE" "$SLOT"
rc=$?
if [ "$rc" != 0 ]; then
  [ "$rc" = 3 ] && exit 3
  exit 2
fi
echo "      marionette on :$MAR, BiDi on :$(slot_bidi "$SLOT")"

# --- 8. health probe: stealth + pacing self-test -----------------------------------
echo "[3/4] health probe (navigate + page-realm webdriver + pacing gate)..."
HEALTH=$(timeout 120 python3 "$MCTL" --port "$MAR" health 2>/dev/null)
if [ -n "$HEALTH" ]; then
  echo "$HEALTH" | sed 's/^/      /'
  echo "$HEALTH" | grep -q '^stealth: PASS' || echo "      WARN: stealth check did not pass — investigate $LOG"
else
  echo "      WARN: health probe did not answer (worker may still be usable; investigate $LOG)"
fi

# --- 9. watchdog: OPT-IN only (default off) ----------------------------------------
# A worker dying is a bug to diagnose, not to auto-restart: journald on the
# systemd unit records the exact exit signal:
#   journalctl --user -u ff-auto-worker
if [ "$WATCHDOG" = 1 ]; then
  setsid bash "$FF_HOME/bin/ff-auto-watchdog.sh" "$MODE" "$SLOT" \
    < /dev/null >> "$LOG" 2>&1 &
  sleep 1
  if [ -f "$WATCHDOG_PIDFILE" ] && kill -0 "$(cat "$WATCHDOG_PIDFILE")" 2>/dev/null; then
    echo "      watchdog: on (pid $(cat "$WATCHDOG_PIDFILE"), checks every 15s)"
  else
    echo "      watchdog: FAILED to start (see $LOG)"
  fi
fi

# BUG 7 fix: verify the worker is still alive 5s after "ready"
sleep 5
if ! port_up "$MAR"; then
  echo "[4/4] WARNING: worker died within 5s of launch — check $(slot_log "$SLOT")" >&2
else
  echo "[4/4] done. Worker ready (verified alive after 5s):"
fi
echo "      mode    : $MODE (humanized input: ff-humanize.py --help)"
echo "      profile : $CLONE_DIR  (sticky for $(clone_age_h)h; ff-auto-stop.sh keeps it, --wipe deletes)"
echo "      pacing  : enforced in-extension; tripwires freeze domains (curl 127.0.0.1:2827/status)"
echo "      verify  : navigator.webdriver should read false on any page"
