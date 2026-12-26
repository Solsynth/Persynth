#!/usr/bin/env bash
set -euo pipefail

APP_DIR="Snya.AppDir"
APPIMAGE_TOOL="buildtools/appimagetool-x86_64.AppImage"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR"
cp -r build/linux/x64/release/bundle/* "$APP_DIR"
cp -r buildtools/appimage_config/* "$APP_DIR"
cp assets/icons/icon.png "$APP_DIR/snya.png"
chmod +x "$APPIMAGE_TOOL"
chmod +x "$APP_DIR/AppRun"
"$APPIMAGE_TOOL" "$APP_DIR"
