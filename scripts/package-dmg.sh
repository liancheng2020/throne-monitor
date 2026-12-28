#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(bash scripts/build-app.sh --version)"
case "$*" in
    "") kind=adhoc ;;
    --notarize)
        kind=notarized
        if [[ "${DEVELOPER_ID_APPLICATION:-}" != "Developer ID Application: "?* || -z "${NOTARY_PROFILE:-}" ]]; then
            echo "Set DEVELOPER_ID_APPLICATION and NOTARY_PROFILE for --notarize." >&2
            exit 1
        fi ;;
    *) echo "Usage: bash scripts/package-dmg.sh [--notarize]" >&2; exit 1 ;;
esac

bash scripts/build-app.sh --universal
out="$PWD/build/release"
mkdir -p "$out"
tmp="$(mktemp -d "$out/.package.XXXXXXXX")"
mountpoint="$tmp/mounted"
cleanup() {
    # Never recursively delete a mountpoint if detach failed or was interrupted.
    if [[ -d "$mountpoint" ]]; then
        hdiutil detach "$mountpoint" -quiet || rmdir "$mountpoint" || return 1
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

name="ThroneMonitor-$version-universal-$kind.dmg"
dmg="$tmp/$name"
mkdir "$tmp/stage"
app="$tmp/stage/ThroneMonitor.app"
ditto --noextattr --noqtn .build/apps.noindex/universal/ThroneMonitor.app "$app"
ln -s /Applications "$tmp/stage/Applications"
if [[ "$kind" == notarized ]]; then
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$app"
fi
codesign --verify --strict --all-architectures "$app"
if LC_ALL=C grep -aFq "$PWD/" "$app/Contents/MacOS/ThroneMonitor"; then
    echo "Binary contains the build path" >&2
    exit 1
fi
hdiutil create -quiet -volname "Throne Monitor" -fs HFS+ -format UDZO \
    -srcfolder "$tmp/stage" "$dmg"

if [[ "$kind" == notarized ]]; then
    codesign --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" \
        --wait --timeout 30m --output-format plist > "$tmp/result.plist"
    status="$(plutil -extract status raw "$tmp/result.plist")"
    if [[ "$status" != Accepted ]]; then
        echo "Notarization: $status (submission $(plutil -extract id raw "$tmp/result.plist"))" >&2
        exit 1
    fi
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    codesign --verify --strict "$dmg"
    spctl --assess --type open --context context:primary-signature "$dmg"
fi

echo "==> Checking disk image and simulated installation..."
hdiutil verify -quiet "$dmg"
mkdir "$mountpoint"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$dmg"
[[ "$(readlink "$mountpoint/Applications")" == /Applications ]]
installed="$tmp/ThroneMonitor.app"
ditto "$mountpoint/ThroneMonitor.app" "$installed"
hdiutil detach -quiet "$mountpoint"
rmdir "$mountpoint" 2>/dev/null || [[ ! -e "$mountpoint" ]]

plist="$installed/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == "$(bash scripts/build-app.sh --build-number)" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "com.local.thronemonitor" ]]
[[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == 14.0 ]]
cmp LICENSE "$installed/Contents/Resources/LICENSE"
test -s "$installed/Contents/Resources/AppIcon.icns"
binary="$installed/Contents/MacOS/ThroneMonitor"
cmp "$app/Contents/MacOS/ThroneMonitor" "$binary"
echo "==> Architectures: $(lipo -archs "$binary")"
codesign --verify --strict --all-architectures "$installed"
if [[ "$kind" == notarized ]]; then
    spctl --assess --type execute "$installed"
fi
if [[ "${SMOKE_DEMO:-0}" == 1 ]]; then
    swift scripts/smoke-demo.swift "$binary"
fi

# Hash the final bytes after stapling. Keep the checksum portable.
(cd "$tmp" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
mv "$dmg" "$dmg.sha256" "$out/"
echo "==> $out/$name ($kind)"
cat "$out/$name.sha256"
