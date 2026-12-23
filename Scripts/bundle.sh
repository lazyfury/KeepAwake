#!/bin/bash
# Builds Agent Helper and assembles dist/AgentHelper.app without requiring Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
VERSION="${MARKETING_VERSION:-2.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-2}"
IDENTITY="${CODE_SIGN_IDENTITY:--}"
APP="$PWD/dist/AgentHelper.app"
ARCH_ARGS=""
if [ "${UNIVERSAL:-0}" = "1" ]; then
  ARCH_ARGS="--arch arm64 --arch x86_64"
fi

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG" $ARCH_ARGS
BIN_DIR="$(swift build -c "$CONFIG" $ARCH_ARGS --show-bin-path)"

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/AgentHelperApp" "$APP/Contents/MacOS/AgentHelperApp"
cp "$BIN_DIR/agenthelper" "$APP/Contents/MacOS/agenthelper"
chmod +x "$APP/Contents/MacOS/AgentHelperApp" "$APP/Contents/MacOS/agenthelper"

cp App/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist" >/dev/null
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Localization folders
if [ -d App/Resources ]; then
  for lproj in App/Resources/*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$APP/Contents/Resources/"
  done
fi

# Icon
if [ -f Artwork/AppIcon.png ]; then
  ICONSET="$PWD/.build/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z "$s" "$s" Artwork/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z "$((s * 2))" "$((s * 2))" Artwork/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> codesign ($IDENTITY)"
if [ "$IDENTITY" = "-" ]; then
  codesign --force --deep --sign - "$APP"
else
  codesign --force --deep --options runtime --sign "$IDENTITY" "$APP"
fi

# Remove the legacy KeepAwake ≤ 1.x bundle from dist (hooks are reinstalled by agenthelper).
rm -rf "$PWD/dist/KeepAwake.app"

echo "Built $APP"
