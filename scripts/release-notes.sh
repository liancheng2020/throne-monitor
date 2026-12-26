#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(bash scripts/build-app.sh --version)"
if [[ $# != 1 || "$1" != "v$version" || ! "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Expected release tag v$version" >&2
    exit 1
fi

# The first numbered entry must match the tag and contain a dated change list.
if ! notes="$(awk -v heading="## [$version] - " '
    /^## / {
        active = 0
        if ($0 == "## [Unreleased]") next
        sections++
        if (index($0, heading) == 1) {
            matches++
            if (sections != 1 || substr($0, length(heading)+1) !~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/) exit 1
            active = 1
        }
        next
    }
    active { print; if (/^- [^ ]/) items++ }
    END { if (matches != 1 || !items) exit 1 }
' CHANGELOG.md)"; then
    echo "Missing, empty, duplicate or out-of-order dated CHANGELOG entry for $1" >&2
    exit 1
fi

echo "macOS 14+ · Universal (Apple Silicon / Intel)"
echo
echo "此草稿所附 adhoc 测试包未经 Developer ID 签名与 Apple 公证，可能被 macOS 拦截。建议从源码构建。"
echo "$notes"
echo
echo '### SHA-256'
echo
cd build/release
name="ThroneMonitor-$version-universal-adhoc.dmg"
checksum="$(shasum -a 256 "$name")"
if [[ "$(cat "$name.sha256")" != "$checksum" ]]; then
    echo "Checksum mismatch for $name" >&2
    exit 1
fi
echo "$checksum"
