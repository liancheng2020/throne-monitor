#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(bash scripts/build-app.sh --version)"
name="ThroneMonitor-$version-universal-adhoc.dmg"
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
printf '## [Unreleased]\n- pending\n%s\n- included\n## [0.0.0]\n- previous\n' "$entry" > CHANGELOG.md
notes="$(bash scripts/release-notes.sh "v$version")"
[[ "$notes" == *"- included"* && "$notes" != *pending* && "$notes" != *previous* ]]
expect_failure "v$version-rc1" "wrong tag"
printf '%s\n' "$entry" >> CHANGELOG.md
expect_failure "v$version" "duplicate entry"
printf '%s\n' "$entry" > CHANGELOG.md
expect_failure "v$version" "empty entry"
printf '## [Unreleased]\n- pending\n' > CHANGELOG.md
expect_failure "v$version" "missing version"
printf '%s\n- included\n' "$entry" > CHANGELOG.md
printf 'modified' >> "build/release/$name"
expect_failure "v$version" "damaged image"
echo "Release guard checks passed"
