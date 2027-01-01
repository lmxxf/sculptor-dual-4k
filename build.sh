#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${OUT_DIR}/SculptorSplit.app"
ICONSET_DIR="${OUT_DIR}/AppIcon.iconset"

rm -rf "${APP_BUNDLE}" "${ICONSET_DIR}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources" "${ICONSET_DIR}"

cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

echo "[1/4] Generating multi-resolution transparent AppIcon.icns from Resources/AppIcon.svg..."
swift - "${ROOT_DIR}/Resources/AppIcon.svg" "${ICONSET_DIR}" << 'SWIFT'
import AppKit
import Foundation

let svgPath = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]
guard let svgImage = NSImage(contentsOfFile: svgPath) else {
    fputs("Failed to load SVG at \(svgPath)\n", stderr)
    exit(1)
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { exit(1) }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: px, height: px).fill()
    svgImage.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .sourceOver, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
SWIFT
iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
rm -rf "${ICONSET_DIR}"

echo "[2/4] Compiling SculptorSplit (arm64 / native Swift)..."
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

echo "[3/4] Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

if [[ "${1:-}" == "--install" ]]; then
  OLD_CDHASH=""
  if [[ -d "/Applications/SculptorSplit.app" ]]; then
    OLD_CDHASH="$(codesign -dvvv "/Applications/SculptorSplit.app" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}' || true)"
  fi
  NEW_CDHASH="$(codesign -dvvv "${APP_BUNDLE}" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}' || true)"

  echo "[4/4] Installing to /Applications/SculptorSplit.app..."
  rm -rf "/Applications/SculptorSplit.app"
  cp -R "${APP_BUNDLE}" "/Applications/SculptorSplit.app"
  touch "/Applications/SculptorSplit.app"

  if [[ -n "${OLD_CDHASH}" && "${OLD_CDHASH}" != "${NEW_CDHASH}" ]]; then
    echo "Ad-hoc binary CDHash changed (${OLD_CDHASH} -> ${NEW_CDHASH}); resetting stale TCC ScreenCapture entry..."
    tccutil reset ScreenCapture com.suzaku.SculptorSplit 2>/dev/null || true
    tccutil reset Accessibility com.suzaku.SculptorSplit 2>/dev/null || true
  fi
  echo "Done -> /Applications/SculptorSplit.app"
else
  echo "[4/4] Build complete -> ${APP_BUNDLE} (pass --install to copy into /Applications)"
fi
