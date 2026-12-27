#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(bash scripts/build-app.sh --version)"
if [[ $# != 1 || "$1" != "v$version" || ! "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Expected release tag v$version" >&2
    exit 1
fi

# Only explicitly selected bullets from the first dated version go into the draft.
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
    active && /^- / && sub(/[[:space:]]+<!-- release -->[[:space:]]*$/, "") {
        if ($0 !~ /^- [^[:space:]]/) exit 1
        print
        items++
    }
    END { if (matches != 1 || !items || items > 4) exit 1 }
' CHANGELOG.md)"; then
    echo "Expected $1 as the first dated CHANGELOG entry with 1-4 bullets ending in <!-- release -->" >&2
    exit 1
fi

cd build/release
name="ThroneMonitor-$version-universal-adhoc.dmg"
checksum="$(shasum -a 256 "$name")"
if [[ "$(cat "$name.sha256")" != "$checksum" ]]; then
    echo "Checksum mismatch for $name" >&2
    exit 1
fi
base="https://github.com/${GITHUB_REPOSITORY:-liancheng2020/throne-monitor}/blob/$1"
cat <<EOF
**macOS 14+ · 支持 Apple Silicon 和 Intel**

### 本次更新

$notes

### 安装使用

1. 在下方 **Assets** 下载 \`.dmg\` 安装包。
2. 打开 DMG，将 Throne Monitor 拖入「应用程序」，然后推出磁盘。
3. 从「应用程序」启动，在菜单栏查看网速和流量。

> 本版采用 ad-hoc 签名，未经 Apple 公证，首次启动可能被 macOS 拦截。[安装与校验指南]($base/README.md#安装)

[完整更新日志]($base/CHANGELOG.md) · [English]($base/README.en.md#install)
EOF
