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

cd build/release
name="ThroneMonitor-$version-universal-adhoc.dmg"
checksum="$(shasum -a 256 "$name")"
if [[ "$(cat "$name.sha256")" != "$checksum" ]]; then
    echo "Checksum mismatch for $name" >&2
    exit 1
fi
base="https://github.com/${GITHUB_REPOSITORY:-liancheng2020/throne-monitor}/blob/$1"
cat <<EOF
macOS 14+ · Universal (Apple Silicon / Intel)

**此 DMG 使用 ad-hoc 签名，未经 Developer ID 签名或 Apple 公证。** 首次启动可能被 macOS 拦截。
**Ad-hoc signed, not Apple-notarized.** macOS may block first launch.

### 安装 / Install

下载 \`$name\` 及 \`$name.sha256\` 到同一目录，在该目录验证：

\`\`\`bash
shasum -a 256 -c $name.sha256
\`\`\`

仅在来源可信且校验通过后，将应用拖入「应用程序」并从那里启动。
[安装与首次打开]($base/README.md#安装) · [Installation FAQ]($base/README.en.md#installation-faq)

### SHA-256

\`\`\`text
$checksum
\`\`\`

## 更新内容
$notes
EOF
