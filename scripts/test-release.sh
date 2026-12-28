#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(bash scripts/build-app.sh --version)"
name="ThroneMonitor-$version-universal-adhoc.dmg"
# Check the real release notes and link targets before switching to test fixtures.
bash scripts/release-notes.sh "v$version" >/dev/null
grep -Fxq '## 安装' README.md
grep -Fxq '## Install' README.en.md
base="https://github.com/liancheng2020/throne-monitor/releases"
for readme in README.md README.en.md; do
    grep -Fq "**[v$version]($base/tag/v$version)" "$readme"
    [[ "$(grep -Fc "]($base/tag/v$version)" "$readme")" -ge 2 ]]
    grep -Fq "]($base/download/v$version/$name)" "$readme"
    grep -Fxq "shasum -a 256 -c $name.sha256" "$readme"
done
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/scripts" "$tmp/build/release"
cp scripts/{build-app,release-notes}.sh "$tmp/scripts/"
cp "build/release/$name" "build/release/$name.sha256" "$tmp/build/release/"
cd "$tmp"

expect_failure() {
    if bash scripts/release-notes.sh "$1" >/dev/null 2>&1; then
        echo "Expected refusal: $2" >&2
        exit 1
    fi
}

entry="## [$version] - 2025-01-01"
printf '## [Unreleased]\n- pending <!-- release -->\n%s\n- internal\n- included <!-- release -->\n## [0.0.0]\n- previous <!-- release -->\n' "$entry" > CHANGELOG.md
notes="$(bash scripts/release-notes.sh "v$version")"
[[ "$notes" == *"- included"* && "$notes" != *pending* && "$notes" != *previous* && "$notes" != *internal* ]]
[[ "$notes" != *"<!-- release -->"* && "$notes" != *shasum* && ! "$notes" =~ [0-9a-f]{64} ]]
[[ "$notes" == *"ad-hoc 签名，未经 Apple 公证"* && "$notes" == *"/blob/v$version/CHANGELOG.md)"* ]]
[[ "$notes" == *"/blob/v$version/README.md#安装)"* && "$notes" == *"/blob/v$version/README.en.md#install)"* ]]
expect_failure "v$version-rc1" "wrong tag"
printf '%s\n' "$entry" >> CHANGELOG.md
expect_failure "v$version" "duplicate entry"
printf '%s\n' "$entry" > CHANGELOG.md
expect_failure "v$version" "empty entry"
printf '%s\n' '- internal only' >> CHANGELOG.md
expect_failure "v$version" "no highlights"
printf -- '- highlight %s <!-- release -->\n' 1 2 3 4 5 >> CHANGELOG.md
expect_failure "v$version" "too many highlights"
printf '## [Unreleased]\n- pending\n' > CHANGELOG.md
expect_failure "v$version" "missing version"
printf '%s\n- included <!-- release -->\n' "$entry" > CHANGELOG.md
bash scripts/release-notes.sh "v$version" >/dev/null
mv "build/release/$name.sha256" original.sha256
expect_failure "v$version" "missing checksum"
mv original.sha256 "build/release/$name.sha256"
printf 'modified' >> "build/release/$name"
expect_failure "v$version" "damaged image"
echo "Release guard checks passed"
