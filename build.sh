#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="AIUsage"
BUILD_DIR="build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="$ARCH-apple-macos13.0"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "Compiling for $TARGET..."
swiftc \
    -O \
    -parse-as-library \
    -target "$TARGET" \
    -sdk "$SDK" \
    Sources/*.swift \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp Resources/Icons/*.png "$APP_BUNDLE/Contents/Resources/"
cp Resources/AppIcon.icns "$APP_BUNDLE/Contents/Resources/"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

# Ad-hoc signature; enough for a locally built personal app.
codesign --force --sign - "$APP_BUNDLE" >/dev/null 2>&1

echo "Built $APP_BUNDLE"
