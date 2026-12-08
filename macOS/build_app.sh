#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
swift build -c release

APP_DIR="build/OneMac.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp ".build/release/OneMac" "$APP_DIR/Contents/MacOS/OneMac"
cp "Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

echo "Built $APP_DIR"
