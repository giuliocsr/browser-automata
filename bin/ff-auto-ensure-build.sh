#!/usr/bin/env bash
# ff-auto-ensure-build.sh — provision the Firefox build under FF_DATA.
#
# The browser binary NEVER lives in the repo (300MB + license/maintenance
# burden); it is downloaded from Mozilla on demand and swapped under
# $FF_DATA/firefox-<ver>/ with a stable symlink $FF_DATA/firefox-current.
# Keeping the build version-matched to the user's profile matters: a mismatch
# silently breaks BiDi/Marionette (navigate times out, MCP dies mid-session).
#
# Usage: ff-auto-ensure-build.sh <profile-dir|latest>
#   profile-dir  desired version = the profile's compatibility.ini LastVersion
#   latest       desired version = Mozilla product-details LATEST_FIREFOX_VERSION
# Exit: 0 ok (build ready) | 4 provisioning failed
set -u
source "$(dirname "${BASH_SOURCE[0]}")/ff-auto-env.sh"
WANT="${1:?usage: ff-auto-ensure-build.sh <profile-dir|latest>}"

current_version() {
  [ -f "$FF_CURRENT/firefox/application.ini" ] || return 1
  sed -n 's/^Version=//p' "$FF_CURRENT/firefox/application.ini" | head -1
}

desired_version() {
  if [ "$WANT" != latest ] && [ -f "$WANT/compatibility.ini" ]; then
    # format: 161.0_20261123170731/20261123170731 -> 161.0 (strip the buildid)
    sed -n 's/^LastVersion=\([0-9.]*\).*/\1/p' "$WANT/compatibility.ini" | head -1
  else
    curl -sf --max-time 20 https://product-details.mozilla.org/1.0/firefox_versions.json 2>/dev/null | \
      python3 -c 'import json,sys; print(json.load(sys.stdin)["LATEST_FIREFOX_VERSION"])' 2>/dev/null
  fi
}

HAVE=$(current_version || echo "")
DESIRED=$(desired_version)
[ -n "$DESIRED" ] || { echo "ERROR: cannot determine desired Firefox version" >&2; exit 4; }

have_major=${HAVE%%.*}; want_major=${DESIRED%%.*}
if [ -n "$HAVE" ] && [ "$have_major" = "$want_major" ] && [ -x "$FF_BIN" ]; then
  exit 0   # same major: BiDi/Marionette-compatible; nothing to do
fi

echo "[build] provisioning Firefox $DESIRED ($FF_PLATFORM) under $FF_DATA..."
TARGET="$FF_BUILD_ROOT/firefox-$DESIRED"
if [ ! -x "$TARGET/firefox" ]; then
  TARBALL="/tmp/firefox-$DESIRED.tar.xz"
  URL_BASE="https://ftp.mozilla.org/pub/firefox/releases/$DESIRED/$FF_PLATFORM/en-US"
  if ! curl -sfL -o "$TARBALL" "$URL_BASE/firefox-$DESIRED.tar.xz"; then
    # macOS releases are sometimes only .tar.bz2 / .dmg
    TARBALL="/tmp/firefox-$DESIRED.tar.bz2"
    curl -sfL -o "$TARBALL" "$URL_BASE/firefox-$DESIRED.tar.bz2" || {
      echo "ERROR: could not download Firefox $DESIRED for $FF_PLATFORM from Mozilla." >&2
      echo "       Check https://ftp.mozilla.org/pub/firefox/releases/$DESIRED/ for the" >&2
      echo "       right directory name (set FF_PLATFORM to override), or place a build" >&2
      echo "       at $TARGET manually." >&2
      rm -f /tmp/firefox-$DESIRED.tar.xz /tmp/firefox-$DESIRED.tar.bz2
      exit 4
    }
  fi
  mkdir -p "$TARGET"
  case "$TARBALL" in
    *.tar.xz)  tar -xJf "$TARBALL" -C "$TARGET" --strip-components=1 || { echo "ERROR: tarball extract failed" >&2; rm -rf "$TARGET"; exit 4; } ;;
    *.tar.bz2) tar -xjf "$TARBALL" -C "$TARGET" --strip-components=1 || { echo "ERROR: tarball extract failed" >&2; rm -rf "$TARGET"; exit 4; } ;;
  esac
  rm -f "$TARBALL"
fi

# atomic swap of the current-build pointer (link lives in FF_DATA, builds are
# one level down in FF_BUILD_ROOT — the relative target must say so)
ln -sfn "firefox/firefox-$DESIRED" "$FF_CURRENT.tmp" && mv -Tf "$FF_CURRENT.tmp" "$FF_CURRENT" 2>/dev/null || ln -sfn "firefox/firefox-$DESIRED" "$FF_CURRENT"
[ -x "$FF_BIN" ] || { echo "ERROR: $FF_CURRENT/firefox not executable (dangling symlink?)" >&2; exit 4; }

# prune: keep the current build + one previous
ls -dt "$FF_BUILD_ROOT"/firefox-* 2>/dev/null | tail -n +3 | while read -r old; do
  [ "$(readlink "$FF_CURRENT")" = "$(basename "$old")" ] || rm -rf "$old"
done
echo "[build] Firefox $DESIRED ready ($FF_CURRENT)"
