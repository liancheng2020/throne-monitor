#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/build/ThroneMonitor.app/Contents/MacOS/ThroneMonitor"
OUT_DIR="$ROOT_DIR/docs/screenshots"

if [[ ! -x "$APP_BIN" ]]; then
    echo "ThroneMonitor.app not built yet. Run ./scripts/build-app.sh first." >&2
    exit 1
fi

mkdir -p "$OUT_DIR"

capture_one() {
    local out_file="$1"
    shift
    "$APP_BIN" "$@" >/dev/null 2>&1 &
    local pid=$!
    sleep 3.5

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
        if ownerPid == targetPid && layer == 0, let bounds = win[kCGWindowBounds as String] as? [String: Any],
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

    if [[ -n "$wid" ]]; then
        screencapture -x -o -l "$wid" "$out_file"
        echo "Captured: $out_file (window $wid)"
    else
        echo "WARNING: Could not find on-screen window for $out_file (check Screen Recording permission)" >&2
    fi

    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}

capture_one "$OUT_DIR/quick-panel-light.png" --appearance light --open-quick-panel
capture_one "$OUT_DIR/analytics-light.png" --appearance light --preset last7Days --open-analytics
capture_one "$OUT_DIR/analytics-dark.png" --appearance dark --preset today --open-analytics
capture_one "$OUT_DIR/settings-light.png" --appearance light --open-settings

ls -lh "$OUT_DIR"
