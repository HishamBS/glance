#!/bin/bash
# Build, sign and install this fork.
#
# Xcode ad-hoc signs the app but leaves Sparkle.framework with its upstream
# Team ID, and dyld refuses to map two different Team IDs into one process --
# the app then dies at launch with no dialog. Re-sign the frameworks and the
# bundle together, every time.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
DERIVED="${DERIVED:-/tmp/glance-build}"
APP="/Applications/Glance.app"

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

for f in "$APP/Contents/Frameworks/"*.framework; do
  [ -e "$f" ] || continue
  /usr/bin/codesign --force --sign - --timestamp=none "$f" >/dev/null
done
/usr/bin/codesign --force --sign - --timestamp=none "$APP" >/dev/null
/usr/bin/xattr -cr "$APP"

/usr/bin/open -a "$APP"
sleep 3
if /usr/bin/pgrep -x Glance >/dev/null; then
  printf 'installed and running\n'
else
  printf 'installed but did not start -- run %s/Contents/MacOS/Glance to see why\n' "$APP" >&2
  exit 1
fi
