#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
OPT="${OPT:--O}"
OUT="$ROOT/build"
OBJ="$OUT/obj"
APP="$OUT/OCleaner.app"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macos13.0"
SDK="$(xcrun --show-sdk-path --sdk macosx)"

rm -rf "$OBJ" "$APP"
mkdir -p "$OBJ" "$APP/Contents/MacOS" "$APP/Contents/Resources"

EXTRA=()
TOOLCHAIN_INCLUDE="$(dirname "$(xcrun --find swiftc)")/../include/swift"
TOOLCHAIN_INCLUDE="${TOOLCHAIN_INCLUDE:A}"
if [[ -f "$TOOLCHAIN_INCLUDE/module.modulemap" && -f "$TOOLCHAIN_INCLUDE/bridging.modulemap" ]]; then
  : > "$OBJ/empty.modulemap"
  cat > "$OBJ/overlay.yaml" <<YAML
{
  "version": 0,
  "case-sensitive": "false",
  "roots": [
    {
      "type": "directory",
      "name": "$TOOLCHAIN_INCLUDE",
      "contents": [
        { "type": "file", "name": "module.modulemap", "external-contents": "$OBJ/empty.modulemap" }
      ]
    }
  ]
}
YAML
  EXTRA=(-vfsoverlay "$OBJ/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$OBJ/overlay.yaml")
fi

swiftc ${=OPT} "${EXTRA[@]}" -sdk "$SDK" -target "$TARGET" -swift-version 5 \
  -parse-as-library -module-name OCleanerCore \
  -emit-module -emit-module-path "$OBJ/OCleanerCore.swiftmodule" \
  -emit-library -static -o "$OBJ/libOCleanerCore.a" \
  "$ROOT"/Sources/OCleanerCore/*.swift

swiftc ${=OPT} "${EXTRA[@]}" -sdk "$SDK" -target "$TARGET" -swift-version 5 \
  -parse-as-library -module-name OCleaner \
  -I "$OBJ" -L "$OBJ" -lOCleanerCore \
  -o "$APP/Contents/MacOS/OCleaner" \
  "$ROOT"/Sources/OCleaner/*.swift

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi

codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "Built $APP"
du -sh "$APP" | awk '{print "Size: " $1}'
