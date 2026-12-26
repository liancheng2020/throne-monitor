#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/.build/apps.noindex/local/ThroneMonitor.app/Contents/MacOS/ThroneMonitor"
OUT_DIR="$ROOT_DIR/docs/screenshots"

# Build current sources: a pre-demo binary could silently ignore --demo.
bash "$ROOT_DIR/scripts/build-app.sh"

mkdir -p "$OUT_DIR"
tmp="$(mktemp -d)"
pid=""
stop_demo() {
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
        pid=""
    fi
}
cleanup() {
    stop_demo
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

capture_one() {
    local out_file="$1"
    shift
    "$APP_BIN" --demo "$@" &
    pid=$!
    sleep 2

    local wid
    wid=$(swift - "$pid" <<'SWIFT'
import CoreGraphics
import Foundation

let targetPid = Int32(CommandLine.arguments[1]) ?? 0
let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
if let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] {
    for win in list {
        let ownerPid = (win[kCGWindowOwnerPID as String] as? Int32) ?? 0
        let layer = (win[kCGWindowLayer as String] as? Int) ?? -1
        if ownerPid == targetPid && layer == 0,
           let title = win[kCGWindowName as String] as? String, title.hasSuffix("· 演示数据"),
           let bounds = win[kCGWindowBounds as String] as? [String: Any],
           let w = bounds["Width"] as? Double, let h = bounds["Height"] as? Double, w > 200 && h > 200,
           let num = win[kCGWindowNumber as String] as? Int {
            print(num)
            exit(0)
        }
    }
}
exit(1)
SWIFT
    ) || true

    if [[ "$wid" =~ ^[1-9][0-9]*$ ]] && kill -0 "$pid"; then
        screencapture -x -o -l "$wid" "$tmp/shot.png"
        test -s "$tmp/shot.png"
        mv "$tmp/shot.png" "$out_file"
        echo "Captured: $out_file (window $wid)"
    else
        echo "No verified demo window (check Screen Recording permission)" >&2
        return 1
    fi

    stop_demo
}

capture_one "$OUT_DIR/quick-panel-light.png" --appearance light --open-quick-panel
capture_one "$OUT_DIR/quick-panel-dark.png" --appearance dark --open-quick-panel
capture_one "$OUT_DIR/analytics-light.png" --appearance light --preset last7Days --open-analytics
capture_one "$OUT_DIR/analytics-dark.png" --appearance dark --preset today --open-analytics
capture_one "$OUT_DIR/settings-light.png" --appearance light --open-settings

ls -lh "$OUT_DIR"
