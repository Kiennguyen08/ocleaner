#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
OUT="$ROOT/build"
APP="$OUT/OCleaner.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

if [[ "${SKIP_BUILD:-0}" != "1" || ! -d "$APP" ]]; then
  SIGN_IDENTITY="$SIGN_IDENTITY" "$ROOT/scripts/build-app.sh"
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
ARCH="$(lipo -archs "$APP/Contents/MacOS/OCleaner" | tr ' ' '-')"
DMG="$OUT/OCleaner-$VERSION-$ARCH.dmg"
STAGING="$(mktemp -d "$OUT/dmg-staging.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

ditto "$APP" "$STAGING/OCleaner.app"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
hdiutil create \
  -volname "OCleaner $VERSION" \
  -srcfolder "$STAGING" \
  -fs HFS+ \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  "$DMG" >/dev/null

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$DMG"
fi

hdiutil verify "$DMG" >/dev/null
echo "Created $DMG"
du -h "$DMG" | awk '{print "Size: " $1}'
