#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ThroneMonitor"
DISPLAY_NAME="Throne Monitor"
BUNDLE_ID="com.local.thronemonitor"
VERSION="0.1.3"
BUILD_NUMBER="4"

cd "$ROOT_DIR"

case "$*" in
    --version) echo "$VERSION"; exit 0 ;;
    "") OUTPUT="$ROOT_DIR/build" ;;
    --universal) OUTPUT="$ROOT_DIR/build/universal" ;;
    *) echo "Usage: bash scripts/build-app.sh [--version|--universal]" >&2; exit 1 ;;
esac

echo "==> Building release binaries..."
if [[ -n "$*" ]]; then
    slices=()
    for arch in arm64 x86_64; do
        # Swift Build may otherwise reuse the same Products/Release path.
        opts=(-c release --arch "$arch" --scratch-path "$ROOT_DIR/.build/dist-$arch")
        swift build "${opts[@]}" --product "$APP_NAME"
        slices+=("$(swift build "${opts[@]}" --show-bin-path)/$APP_NAME")
    done
else
    swift build -c release --product "$APP_NAME"
    swift build -c release --product ThroneMonitorAudit
    BIN_DIR="$(swift build -c release --show-bin-path)"
fi

APP_DIR="$OUTPUT/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ -n "$*" ]]; then
    lipo -create "${slices[@]}" -output "$MACOS_DIR/$APP_NAME"
    strip -S "$MACOS_DIR/$APP_NAME"
    case "$(lipo -archs "$MACOS_DIR/$APP_NAME")" in
        "arm64 x86_64"|"x86_64 arm64") ;;
        *) echo "Expected an arm64 + x86_64 binary" >&2; exit 1 ;;
    esac
else
    cp "$BIN_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
fi
chmod +x "$MACOS_DIR/$APP_NAME"

echo "==> Generating macOS AppIcon.icns..."
ICONSET_DIR="$OUTPUT/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in sizes {
    let rep = NSBitmapImageRep(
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
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = CGFloat(px) * 0.08
    let card = rect.insetBy(dx: inset, dy: inset)
    let radius = card.width * 0.22
    let path = NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius)
    let grad = NSGradient(starting: NSColor(srgbRed: 48/255, green: 48/255, blue: 45/255, alpha: 1),
                          ending: NSColor(srgbRed: 36/255, green: 36/255, blue: 34/255, alpha: 1))!
    grad.draw(in: path, angle: -90)

    // Draw crisp upload/download arrows
    let s = CGFloat(px)
    let lw = max(1.5, s * 0.075)
    let drawArrow = { (cx: CGFloat, y0: CGFloat, y1: CGFloat, color: NSColor) in
        let p = NSBezierPath()
        p.lineWidth = lw
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.move(to: NSPoint(x: cx, y: y0))
        p.line(to: NSPoint(x: cx, y: y1))
        let dir: CGFloat = y1 > y0 ? 1 : -1
        let head = s * 0.13
        p.move(to: NSPoint(x: cx - head, y: y1 - dir * head))
        p.line(to: NSPoint(x: cx, y: y1))
        p.line(to: NSPoint(x: cx + head, y: y1 - dir * head))
        color.setStroke()
        p.stroke()
    }
    drawArrow(s * 0.37, s * 0.28, s * 0.72, NSColor(srgbRed: 194/255, green: 193/255, blue: 185/255, alpha: 1))
    drawArrow(s * 0.63, s * 0.72, s * 0.28, NSColor(srgbRed: 245/255, green: 159/255, blue: 121/255, alpha: 1))

    NSGraphicsContext.restoreGraphicsState()
    if let data = rep.representation(using: .png, properties: [:]) {
        try data.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
cp "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/LICENSE"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing ${APP_DIR}..."
codesign --force --sign - "$APP_DIR"
codesign --verify --strict --all-architectures "$APP_DIR"

echo "==> Built successfully: $APP_DIR"
ls -lh "$MACOS_DIR/$APP_NAME"
