#!/usr/bin/env bash
# ff-auto-profiles.sh — find the user's REAL Firefox profile (the identity we clone).
#
# Resolution order (first hit wins):
#   1. FF_PROFILE env var / --profile <dir> (explicit override)
#   2. snap Firefox        ~/snap/firefox/common/.mozilla/firefox/profiles.ini
#   3. native/deb/tarball  ~/.mozilla/firefox/profiles.ini
#   4. flatpak             ~/.var/app/org.mozilla.firefox/.mozilla/firefox/profiles.ini
#   5. WSL: Windows-side   /mnt/c/Users/<u>/AppData/Roaming/Mozilla/Firefox/profiles.ini
#   6. the browser-automata seed profile ($FF_DATA/seed-profile), if it exists
#      (created by --fresh-profile; see ff-auto-launch.sh)
#
# profiles.ini parsing: newest [Install*] section's Default= key (absolute path,
# or relative to the ini's directory). Fallback when no ini: newest
# *.default-release/ dir under the same root.
#
# Prints: "<profile-dir>"   and exits 0
# Prints nothing           and exits 1 when no profile exists at all.
# Flags: --list (print all candidates), --chromium (also report Chromium-family
#        profile dirs for the import bridge).
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"

LIST=0; CHROMIUM=0; OVERRIDE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) LIST=1 ;;
    --chromium) CHROMIUM=1 ;;
    --profile) shift; OVERRIDE="${1:-}" ;;
    --profile=*) OVERRIDE="${1#--profile=}" ;;
    *) echo "unknown arg: $1" >&2; exit 64 ;;
  esac; shift
done

ini_roots() {
  cat <<EOF
$HOME/snap/firefox/common/.mozilla/firefox
$HOME/.mozilla/firefox
$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox
EOF
  # WSL: Windows-side Firefox profiles (drvfs — cloning across it is slow but works)
  if [ "${FF_WSL:-0}" = 1 ] && [ -d /mnt/c/Users ]; then
    for u in /mnt/c/Users/*/; do
      [ -d "${u}AppData/Roaming/Mozilla/Firefox" ] && echo "${u}AppData/Roaming/Mozilla/Firefox"
    done
  fi
}

# Parse one profiles.ini. Firefox has TWO formats in the wild:
#   new:    [InstallC3A6...]   Default=<path>   Locked=1
#   legacy: [ProfileN]  IsRelative=1  Path=<rel>  Default=1     (snap installs!)
# Returns the default profile dir (absolute), or nothing.
from_ini() {  # <ini-dir>
  local inidir="$1" ini line rel="" locked=0 is_default=0 best=""
  ini="$inidir/profiles.ini"
  [ -f "$ini" ] || return 1
  _flush() {
    if [ -n "$rel" ]; then
      local abs="$rel"
      case "$rel" in /*) ;; *) abs="$inidir/$rel" ;; esac
      if [ -d "$abs" ]; then
        # [Install*]: Default= IS the path (Locked marks the active install);
        # [ProfileN]: Default=1 marks the default profile
        if [ "$is_default" = 1 ] || { [ "$locked" = 1 ] && [ -z "$rel_defaulted" ]; }; then
          best="$abs"; rel_defaulted=1
        fi
        [ -z "$best" ] && best="$abs"
      fi
    fi
    rel=""; locked=0; is_default=0
  }
  local rel_defaulted=0
  while IFS= read -r line; do
    case "$line" in
      \[*) _flush ;;
      Default=*)
        case "${line#Default=}" in
          0|1) is_default="${line#Default=}" ;;    # legacy [ProfileN] flag
          /*|*.*) rel="${line#Default=}" ;;        # new [Install*] path
        esac ;;
      Path=*)   [ -z "$rel" ] && rel="${line#Path=}" ;;
      Locked=1) locked=1 ;;
    esac
  done < "$ini"
  _flush
  [ -n "$best" ] && echo "$best"
  return 0
}

# usage recency of a profile dir: newest of places.sqlite / cookies.sqlite —
# when several profiles exist (snap + native), the RECENTLY USED one is the
# identity worth cloning.
profile_recency() {  # <dir> -> epoch
  local d="$1" f t newest=0
  for f in places.sqlite cookies.sqlite; do
    [ -f "$d/$f" ] || continue
    t=$(stat -c %Y "$d/$f" 2>/dev/null || stat -f %m "$d/$f" 2>/dev/null || echo 0)
    [ "$t" -gt "$newest" ] && newest=$t
  done
  [ "$newest" -gt 0 ] || newest=$(stat -c %Y "$d" 2>/dev/null || stat -f %m "$d" 2>/dev/null || echo 0)
  echo "$newest"
}

newest_release_dir() {  # <root> — no-ini fallback: newest *.default* dir
  [ -d "$1" ] || return 1
  ls -dt "$1"/*.default* 2>/dev/null | head -1 || true
}

candidates=""
if [ -n "$OVERRIDE" ]; then
  [ -d "$OVERRIDE" ] && candidates="$OVERRIDE"
elif [ -n "${FF_PROFILE:-}" ]; then
  [ -d "$FF_PROFILE" ] && candidates="$FF_PROFILE"
else
  while IFS= read -r root; do
    [ -d "$root" ] || continue
    p=$(from_ini "$root" 2>/dev/null) || p=""
    [ -n "$p" ] || p=$(newest_release_dir "$root")
    [ -n "$p" ] && candidates="$candidates$p"$'\n'
  done < <(ini_roots)
  # seed profile as a LOW-priority candidate (only wins if nothing real exists)
  [ -d "$FF_SEED" ] && [ -f "$FF_SEED/compatibility.ini" ] && candidates="${candidates}${FF_SEED}"$'\n'
  # pick the most recently USED profile (e.g. snap vs native installs)
  if [ -n "$candidates" ]; then
    candidates=$(printf '%s' "$candidates" | while IFS= read -r c; do
      [ -d "$c" ] && echo "$(profile_recency "$c") $c"
    done | sort -rn | head -1 | cut -d' ' -f2-)
  fi
fi

candidates=$(printf '%s' "$candidates" | grep -v '^$' || true)

if [ "$CHROMIUM" = 1 ]; then
  echo "== Chromium-family profiles (one-time Import-from-Chrome bridge) ==" >&2
  for d in "$HOME/.config/google-chrome" "$HOME/.config/chromium" \
           "$HOME/.config/BraveSoftware/Brave-Browser" "$HOME/.config/microsoft-edge" \
           "$HOME/Library/Application Support/Google/Chrome"; do
    [ -d "$d" ] && echo "  $d" >&2
  done
fi

if [ "$LIST" = 1 ]; then
  printf '%s\n' "$candidates"
  exit 0
fi

first=$(printf '%s\n' "$candidates" | head -1)
if [ -n "$first" ]; then
  echo "$first"
  exit 0
fi
exit 1
