#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${OUT_DIR}/SculptorSplit.app"

rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

echo "[1/3] Compiling SculptorSplit (arm64 / native Swift)..."
swiftc -O \
  -import-objc-header "${ROOT_DIR}/Sources/CGVirtualDisplayBridge.h" \
  "${ROOT_DIR}/Sources/SculptorSplit.swift" \
  -framework Cocoa \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework ScreenCaptureKit \
  -framework Carbon \
  -framework ApplicationServices \
  -o "${APP_BUNDLE}/Contents/MacOS/SculptorSplit"

echo "[2/3] Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

if [[ "${1:-}" == "--install" ]]; then
  echo "[3/3] Installing to /Applications/SculptorSplit.app..."
  killall SculptorSplit 2>/dev/null || true
  rm -rf "/Applications/SculptorSplit.app"
  cp -R "${APP_BUNDLE}" "/Applications/SculptorSplit.app"
  echo "Done -> /Applications/SculptorSplit.app"
else
  echo "[3/3] Build complete -> ${APP_BUNDLE} (pass --install to copy into /Applications)"
fi
