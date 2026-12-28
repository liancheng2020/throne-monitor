#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ThroneMonitor"
DISPLAY_NAME="Throne Monitor"
BUNDLE_ID="com.local.thronemonitor"
VERSION="0.1.5"
BUILD_NUMBER="6"

cd "$ROOT_DIR"

case "$*" in
    --version) echo "$VERSION"; exit 0 ;;
    --build-number) echo "$BUILD_NUMBER"; exit 0 ;;
    "") OUTPUT="$ROOT_DIR/.build/apps.noindex/local" ;;
    --universal) OUTPUT="$ROOT_DIR/.build/apps.noindex/universal" ;;
    *) echo "Usage: bash scripts/build-app.sh [--version|--build-number|--universal]" >&2; exit 1 ;;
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

swift scripts/generate-icon.swift "$ICONSET_DIR"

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

# Retire only verified legacy bundles, never follow a redirected build directory.
for legacy in build/ThroneMonitor.app build/universal/ThroneMonitor.app; do
    [[ -d "$legacy" ]] || continue
    if [[ -L build || -L "${legacy%/*}" || -L "$legacy" ||
          -L "$legacy/Contents" || -L "$legacy/Contents/Info.plist" ]] ||
       [[ "$(plutil -extract CFBundleIdentifier raw "$legacy/Contents/Info.plist" 2>/dev/null)" != "$BUNDLE_ID" ]] ||
       ! codesign --verify --strict --all-architectures "$legacy"; then
        echo "Skipping unverified legacy bundle: $legacy" >&2
        continue
    fi
    echo "==> Removing legacy build: $legacy"
    rm -rf "$legacy"
done

echo "==> Built successfully: $APP_DIR"
ls -lh "$MACOS_DIR/$APP_NAME"
