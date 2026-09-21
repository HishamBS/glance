#!/bin/bash
# Build, sign and install this fork.
#
# Two signing problems, both fatal in different ways:
#
# 1. Xcode ad-hoc signs the app but leaves Sparkle.framework with its upstream
#    Team ID, and dyld refuses to map two Team IDs into one process -- the app
#    dies at launch with no dialog. Re-sign frameworks and bundle together.
#
# 2. An ad-hoc signature carries no stable identity, so TCC keys the app's
#    Calendar/Location/Bluetooth grants to its CDHash -- which changes on every
#    build. That is why the permission prompts came back after each rebuild.
#    Signing with a real identity gives TCC something that survives.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
DERIVED="${DERIVED:-/tmp/glance-build}"
APP="/Applications/Glance.app"

# Prefer a real identity so TCC grants persist across rebuilds; fall back to
# ad-hoc, which still runs but re-prompts for permissions every time.
IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null \
    | /usr/bin/awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
fi
[ -n "$IDENTITY" ] || IDENTITY="-"

cd "$ROOT"
printf 'building...\n'
xcodebuild -project Glance.xcodeproj -scheme Glance -configuration Release \
  -derivedDataPath "$DERIVED" build 2>&1 | /usr/bin/grep -E 'error:|BUILD (SUCCEEDED|FAILED)' || true

BUILT="$DERIVED/Build/Products/Release/Glance.app"
[ -d "$BUILT" ] || { printf 'build produced no app\n' >&2; exit 1; }

/usr/bin/pkill -x Glance 2>/dev/null || true
sleep 1
/bin/rm -rf "$APP"
/bin/cp -R "$BUILT" "$APP"

printf 'signing as: %s\n' "$IDENTITY"
for f in "$APP/Contents/Frameworks/"*.framework; do
  [ -e "$f" ] || continue
  /usr/bin/codesign --force --sign "$IDENTITY" --timestamp=none "$f" >/dev/null
done
/usr/bin/codesign --force --sign "$IDENTITY" --timestamp=none "$APP" >/dev/null
/usr/bin/xattr -cr "$APP"

/usr/bin/open -a "$APP"
sleep 3
if /usr/bin/pgrep -x Glance >/dev/null; then
  printf 'installed and running\n'
else
  printf 'installed but did not start -- run %s/Contents/MacOS/Glance to see why\n' "$APP" >&2
  exit 1
fi
