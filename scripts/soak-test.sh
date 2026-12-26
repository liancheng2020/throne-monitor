#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/.build/apps.noindex/local/ThroneMonitor.app/Contents/MacOS/ThroneMonitor"
SCENARIO="menu-closed"
DURATION_SEC="600"
INTERVAL_SEC="30"
OUT_CSV="$ROOT_DIR/docs/soak-metrics.csv"

POSITIONAL=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --scenario)
            SCENARIO="$2"
            shift 2
            ;;
        --duration)
            DURATION_SEC="$2"
            shift 2
            ;;
        --interval)
            INTERVAL_SEC="$2"
            shift 2
            ;;
        --out)
            OUT_CSV="$2"
            shift 2
            ;;
        -h|--help)
            cat <<'USAGE'
Usage: soak-test.sh [DURATION_SEC] [INTERVAL_SEC] [options]
  --scenario <menu-closed|quick-panel|analytics|all>  Scenario to profile (default: menu-closed)
  --duration <sec>                                    Duration per scenario in seconds (default: 600)
  --interval <sec>                                    Sampling interval in seconds (default: 30)
  --out <csv>                                         Output CSV path (default: docs/soak-metrics.csv)
USAGE
            exit 0
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

if [[ ${#POSITIONAL[@]} -ge 1 ]]; then
    DURATION_SEC="${POSITIONAL[0]}"
fi
if [[ ${#POSITIONAL[@]} -ge 2 ]]; then
    INTERVAL_SEC="${POSITIONAL[1]}"
fi

if [[ ! -x "$APP_BIN" ]]; then
    echo "ThroneMonitor.app not built yet. Run bash scripts/build-app.sh first." >&2
    exit 1
fi

mkdir -p "$(dirname "$OUT_CSV")"
echo "scenario,timestamp,elapsed_sec,pid,cpu_pct,rss_mb,vsz_mb,state" > "$OUT_CSV"

ACTIVE_PID=""
cleanup() {
    if [[ -n "$ACTIVE_PID" ]]; then
        kill "$ACTIVE_PID" 2>/dev/null || true
        wait "$ACTIVE_PID" 2>/dev/null || true
        ACTIVE_PID=""
    fi
}
trap cleanup EXIT INT TERM

run_scenario() {
    local sc="$1"
    local dur="$2"
    local iv="$3"
    local app_args=()

    case "$sc" in
        menu-closed)
            app_args=()
            ;;
        quick-panel)
            app_args=(--open-quick-panel)
            ;;
        analytics)
            app_args=(--open-analytics --preset today)
            ;;
        *)
            echo "Unknown scenario: $sc" >&2
            exit 1
            ;;
    esac

    if [[ ${#app_args[@]} -gt 0 ]]; then
        "$APP_BIN" "${app_args[@]}" >/tmp/throne-monitor-soak-${sc}.log 2>&1 &
    else
        "$APP_BIN" >/tmp/throne-monitor-soak-${sc}.log 2>&1 &
    fi
    ACTIVE_PID=$!

    echo "==> Scenario [$sc]: Started ThroneMonitor (PID $ACTIVE_PID) for ${dur}s (interval ${iv}s)"
    # Brief warmup so initial window/DB load settles into steady state
    sleep 2

    local start_epoch
    start_epoch=$(date +%s)
    local samples=0

    while true; do
        local now_epoch elapsed
        now_epoch=$(date +%s)
        elapsed=$((now_epoch - start_epoch))

        if ! kill -0 "$ACTIVE_PID" 2>/dev/null; then
            echo "ERROR: ThroneMonitor (PID $ACTIVE_PID) exited unexpectedly in scenario [$sc] at ${elapsed}s!" >&2
            exit 1
        fi

        local line ts cpu rss state
        line=$(ps -p "$ACTIVE_PID" -o %cpu=,rss=,vsz=,state= | awk '{printf "%.2f,%.2f,%.2f,%s", $1, $2/1024.0, $3/1024.0, $4}')
        ts=$(date '+%Y-%m-%d %H:%M:%S')
        echo "${sc},${ts},${elapsed},${ACTIVE_PID},${line}" >> "$OUT_CSV"
        cpu=$(echo "$line" | cut -d, -f1)
        rss=$(echo "$line" | cut -d, -f2)
        state=$(echo "$line" | cut -d, -f4)
        printf "[%s | %4ds / %ds] PID=%s cpu=%s%% rss=%sMB state=%s\n" "$sc" "$elapsed" "$dur" "$ACTIVE_PID" "$cpu" "$rss" "$state"

        samples=$((samples + 1))
        if (( elapsed >= dur )); then
            break
        fi
        local remaining=$((dur - elapsed))
        if (( remaining < iv )); then
            sleep "$remaining"
        else
            sleep "$iv"
        fi
    done

    cleanup
    echo "==> Cleanly terminated scenario [$sc] ($samples samples)."
    echo ""
}

if [[ "$SCENARIO" == "all" ]]; then
    run_scenario "menu-closed" "$DURATION_SEC" "$INTERVAL_SEC"
    run_scenario "quick-panel" "$DURATION_SEC" "$INTERVAL_SEC"
    run_scenario "analytics" "$DURATION_SEC" "$INTERVAL_SEC"
else
    run_scenario "$SCENARIO" "$DURATION_SEC" "$INTERVAL_SEC"
fi

echo "==> Summary by scenario (CSV: $OUT_CSV):"
awk -F',' 'NR>1 {
    sc=$1;
    n[sc]++;
    cpu_sum[sc]+=$5;
    rss_sum[sc]+=$6;
    if (!(sc in cpu_max) || $5+0 > cpu_max[sc]+0) cpu_max[sc]=$5+0;
    if (!(sc in rss_max) || $6+0 > rss_max[sc]+0) rss_max[sc]=$6+0;
    if (!(sc in rss_min) || $6+0 < rss_min[sc]+0) rss_min[sc]=$6+0;
}
END {
    printf "%-14s | %-7s | %-9s | %-9s | %-10s | %-10s | %-10s\n", "SCENARIO", "SAMPLES", "CPU_AVG", "CPU_MAX", "RSS_AVG", "RSS_MIN", "RSS_MAX";
    printf "-----------------------------------------------------------------------------------\n";
    for (sc in n) {
        printf "%-14s | %-7d | %7.2f%%  | %7.2f%%  | %7.2f MB | %7.2f MB | %7.2f MB\n",
            sc, n[sc], cpu_sum[sc]/n[sc], cpu_max[sc], rss_sum[sc]/n[sc], rss_min[sc], rss_max[sc];
    }
}' "$OUT_CSV"
