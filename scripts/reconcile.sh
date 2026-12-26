#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DB_PATH="$HOME/Library/Preferences/Throne/config/throne_stats.db"
RUN_SYNTHETIC=0
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --db)
            DB_PATH="$2"
            shift 2
            ;;
        --synthetic)
            RUN_SYNTHETIC=1
            shift
            ;;
        --mode|--from|--to|--granularity|--window)
            EXTRA_ARGS+=("$1" "$2")
            shift 2
            ;;
        -h|--help)
            cat <<'USAGE'
Usage: reconcile.sh [DB_PATH] [options]
  --db <path>                                 Path to throne_stats.db
  --mode <all|dynamic|fixed|custom>           Window set to reconcile
                                             Only all and custom accept custom windows.
  --from <YYYY-MM-DD[ HH:MM:SS]|epoch>        Custom start (inclusive)
  --to <YYYY-MM-DD[ HH:MM:SS]|epoch>          Custom end (exclusive)
  --granularity <minute|hour|day>             Granularity for custom window
  --window <name>=<start>..<end>[:gran]       Repeatable custom window
  --synthetic                                 Run independent synthetic DB & INSUFFICIENT_DATA checks
Exit codes:
  0 = RECONCILIATION PASSED (valid_windows > 0 and all checks exact match)
  1 = RECONCILIATION FAILED (mismatch or error)
  2 = INSUFFICIENT_DATA (all audited windows empty; refusing false pass)
USAGE
            exit 0
            ;;
        *)
            if [[ "$1" != -* ]]; then
                DB_PATH="$1"
                shift
            else
                echo "Unknown option: $1" >&2
                exit 1
            fi
            ;;
    esac
done

AUDIT_BIN="$(cd "$ROOT_DIR" && swift build -c release --show-bin-path)/ThroneMonitorAudit"
(cd "$ROOT_DIR" && swift build -c release --product ThroneMonitorAudit)

WHITESPACE="char(9,10,11,12,13,32,133,160,5760,8192,8193,8194,8195,8196,8197,8198,8199,8200,8201,8202,8232,8233,8239,8287,12288)"
TYPE_SQL="LOWER(TRIM(COALESCE(m.type, ''), $WHITESPACE))"
NAME_SQL="LOWER(TRIM(COALESCE(m.name, ''), $WHITESPACE))"
DIRECT_PRED="(c.profile_id = -101 OR $TYPE_SQL = 'direct' OR ($TYPE_SQL = '' AND $NAME_SQL = 'direct'))"

reconcile_one_db() {
    local target_db="$1"
    shift
    local pass_args=("$@")

    echo "==> Reconciling ThroneMonitorAudit against independent sqlite3 read-only queries"
    echo ""

    local audit_rc=0
    local audit_out=""
    if [[ ${#pass_args[@]} -gt 0 ]]; then
        audit_out="$("$AUDIT_BIN" --db "$target_db" "${pass_args[@]}")" || audit_rc=$?
    else
        audit_out="$("$AUDIT_BIN" --db "$target_db")" || audit_rc=$?
    fi

    if [[ $audit_rc -ne 0 && $audit_rc -ne 2 ]]; then
        echo "ERROR: ThroneMonitorAudit exited with code $audit_rc" >&2
        echo "$audit_out" >&2
        return 1
    fi

    echo "$audit_out" | grep -E '^(HEALTH:|AUDIT_SUMMARY|AUDIT_STATUS:)' || true
    echo ""

    # 1. Independently verify node classification rules against sqlite3.
    local sql_profiles
    sql_profiles="$(
        sqlite3 -readonly "$target_db" "
            WITH all_profiles AS (
                SELECT profile_id FROM config_meta
                UNION
                SELECT DISTINCT profile_id FROM config_traffic_hour
                UNION
                SELECT DISTINCT profile_id FROM config_traffic_minute
            )
            SELECT c.profile_id,
                   CASE WHEN $DIRECT_PRED
                        THEN 'DIRECT' ELSE 'PROXY' END
            FROM all_profiles c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            ORDER BY c.profile_id ASC;
        "
    )"

    local audit_profiles
    # Compare by ID only; the name and protocol in CLI output are escaped for display.
    audit_profiles="$(printf '%s\n' "$audit_out" | awk -F'|' '$1 == "PROFILE" {print $2 "|" $5}')"

    local classification_failures=0
    if [[ "$audit_profiles" != "$sql_profiles" ]]; then
        echo "CLASSIFICATION MISMATCH:"
        echo "  AUDIT : $audit_profiles"
        echo "  SQLITE: $sql_profiles"
        classification_failures=$((classification_failures + 1))
    else
        local pcount
        pcount="$(echo "$audit_profiles" | sed '/^$/d' | wc -l | tr -d ' ')"
        echo "==> Profile classification verified independently ($pcount profile(s), zero misclassifications)"
    fi
    echo ""

    # 2. Independently reconcile every audited window.
    local failures=0
    local valid_windows=0
    local empty_windows=0

    printf "%-34s | %-7s | %-14s | %-12s | %-14s | %s\n" "RANGE" "ORIGIN" "PROXY_TOTAL" "DIRECT_TOTAL" "APP_TOTAL" "STATUS"
    printf "%.0s-" {1..108}; echo ""

    while IFS='|' read -r tag name origin start_ep end_ep gran row_cnt p_up p_down p_total ser_up ser_down nod_up nod_down nod_dir node_ids d_up d_down d_total a_up a_down a_total has_valid; do
        [[ "$tag" != "WINDOW" ]] && continue

        local sql_proxy sql_direct sql_app sql_node_ids sql_rows
        sql_proxy="$(
            sqlite3 -readonly "$target_db" "
                SELECT COALESCE(SUM(up),0), COALESCE(SUM(down),0)
                FROM (
                    SELECT c.up, c.down FROM config_traffic_hour c LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                    WHERE c.bucket_start >= ${start_ep} AND c.bucket_start < ${end_ep} AND NOT ${DIRECT_PRED}
                    UNION ALL
                    SELECT c.up, c.down FROM config_traffic_minute c LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                    WHERE c.bucket_start >= ${start_ep} AND c.bucket_start < ${end_ep} AND NOT ${DIRECT_PRED}
                );
            "
        )"
        sql_direct="$(
            sqlite3 -readonly "$target_db" "
                SELECT COALESCE(SUM(up),0), COALESCE(SUM(down),0)
                FROM (
                    SELECT c.up, c.down FROM config_traffic_hour c LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                    WHERE c.bucket_start >= ${start_ep} AND c.bucket_start < ${end_ep} AND ${DIRECT_PRED}
                    UNION ALL
                    SELECT c.up, c.down FROM config_traffic_minute c LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                    WHERE c.bucket_start >= ${start_ep} AND c.bucket_start < ${end_ep} AND ${DIRECT_PRED}
                );
            "
        )"
        sql_app="$(
            sqlite3 -readonly "$target_db" "
                SELECT COALESCE(SUM(up),0), COALESCE(SUM(down),0)
                FROM (
                    SELECT up, down FROM app_traffic_hour WHERE bucket_start >= ${start_ep} AND bucket_start < ${end_ep}
                    UNION ALL
                    SELECT up, down FROM app_traffic_minute WHERE bucket_start >= ${start_ep} AND bucket_start < ${end_ep}
                );
            "
        )"
        sql_node_ids="$(
            sqlite3 -readonly "$target_db" "
                SELECT DISTINCT profile_id FROM (
                    SELECT c.profile_id FROM config_traffic_hour c LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                    WHERE c.bucket_start >= ${start_ep} AND c.bucket_start < ${end_ep} AND NOT ${DIRECT_PRED}
                    UNION ALL
                    SELECT c.profile_id FROM config_traffic_minute c LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                    WHERE c.bucket_start >= ${start_ep} AND c.bucket_start < ${end_ep} AND NOT ${DIRECT_PRED}
                );
            " | sort -n | paste -sd, -
        )"
        sql_rows="$(
            sqlite3 -readonly "$target_db" "
                SELECT
                    (SELECT COUNT(*) FROM config_traffic_hour WHERE bucket_start >= ${start_ep} AND bucket_start < ${end_ep}) +
                    (SELECT COUNT(*) FROM config_traffic_minute WHERE bucket_start >= ${start_ep} AND bucket_start < ${end_ep}) +
                    (SELECT COUNT(*) FROM app_traffic_hour WHERE bucket_start >= ${start_ep} AND bucket_start < ${end_ep}) +
                    (SELECT COUNT(*) FROM app_traffic_minute WHERE bucket_start >= ${start_ep} AND bucket_start < ${end_ep});
            "
        )"

        local s_p_up s_p_down s_d_up s_d_down s_a_up s_a_down
        IFS='|' read -r s_p_up s_p_down <<< "$sql_proxy"
        IFS='|' read -r s_d_up s_d_down <<< "$sql_direct"
        IFS='|' read -r s_a_up s_a_down <<< "$sql_app"
        local s_p_total=$((s_p_up + s_p_down))
        local s_d_total=$((s_d_up + s_d_down))
        local s_a_total=$((s_a_up + s_a_down))

        local status="EXACT_MATCH"
        if [[ "$row_cnt" != "$sql_rows" ||
              "$p_up" != "$s_p_up" || "$p_down" != "$s_p_down" || "$p_total" != "$s_p_total" ||
              "$ser_up" != "$s_p_up" || "$ser_down" != "$s_p_down" ||
              "$nod_up" != "$s_p_up" || "$nod_down" != "$s_p_down" || "$nod_dir" != "0" ||
              "$node_ids" != "$sql_node_ids" ||
              "$d_up" != "$s_d_up" || "$d_down" != "$s_d_down" || "$d_total" != "$s_d_total" ||
              "$a_up" != "$s_a_up" || "$a_down" != "$s_a_down" || "$a_total" != "$s_a_total" ]]; then
            status="MISMATCH"
            failures=$((failures + 1))
        elif [[ "$sql_rows" -gt 0 && ( "$s_p_total" -gt 0 || "$s_d_total" -gt 0 || "$s_a_total" -gt 0 ) ]]; then
            status="EXACT_MATCH"
            valid_windows=$((valid_windows + 1))
        else
            status="EMPTY_WINDOW"
            empty_windows=$((empty_windows + 1))
        fi

        printf "%-34s | %-7s | %-14s | %-12s | %-14s | %s\n" "$name" "$origin" "$p_total" "$d_total" "$a_total" "$status"
        if [[ "$status" == "MISMATCH" ]]; then
            echo "   AUDIT : rows=$row_cnt proxy=($p_up,$p_down,$p_total) ser=($ser_up,$ser_down) nod=($nod_up,$nod_down,dir=$nod_dir,ids=$node_ids) direct=($d_up,$d_down,$d_total) app=($a_up,$a_down,$a_total)"
            echo "   SQLITE: rows=$sql_rows proxy=($s_p_up,$s_p_down,$s_p_total) ids=$sql_node_ids direct=($s_d_up,$s_d_down,$s_d_total) app=($s_a_up,$s_a_down,$s_a_total)"
        fi
    done <<< "$audit_out"

    echo ""
    if [[ $failures -gt 0 || $classification_failures -gt 0 ]]; then
        echo "RECONCILIATION FAILED: window_mismatches=$failures classification_failures=$classification_failures"
        return 1
    fi
    if [[ $valid_windows -eq 0 ]]; then
        echo "RECONCILIATION STATUS: INSUFFICIENT_DATA (valid_windows=0, empty_windows=$empty_windows; refusing false pass)"
        return 2
    fi
    echo "RECONCILIATION PASSED: valid_windows=$valid_windows empty_windows=$empty_windows classification=VERIFIED"
    return 0
}

run_synthetic_suite() {
    local tmp_root="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
    local tmp_dir
    tmp_dir="$(mktemp -d "$tmp_root/throne-monitor-reconcile.XXXXXX")"
    trap "rm -rf '$tmp_dir'" RETURN

    local syn_db="$tmp_dir/synthetic_stats.db"
    local empty_db="$tmp_dir/empty_stats.db"

    echo "========================================================================"
    echo "==> Creating independent synthetic SQLite database for classification & boundary reconciliation"
    sqlite3 "$syn_db" <<'SQL'
-- Keep the CLI-created fixture portable across macOS runners. WAL behavior is
-- covered separately by the Swift repository tests against a persistent DB.
PRAGMA journal_mode=DELETE;
CREATE TABLE config_traffic_minute (
    bucket_start INTEGER NOT NULL,
    profile_id   INTEGER NOT NULL,
    up           INTEGER NOT NULL DEFAULT 0,
    down         INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (bucket_start, profile_id)
);
CREATE TABLE config_traffic_hour (
    bucket_start INTEGER NOT NULL,
    profile_id   INTEGER NOT NULL,
    up           INTEGER NOT NULL DEFAULT 0,
    down         INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (bucket_start, profile_id)
);
CREATE TABLE app_traffic_minute (
    bucket_start INTEGER NOT NULL,
    process_name TEXT NOT NULL,
    up           INTEGER NOT NULL DEFAULT 0,
    down         INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (bucket_start, process_name)
);
CREATE TABLE app_traffic_hour (
    bucket_start INTEGER NOT NULL,
    process_name TEXT NOT NULL,
    up           INTEGER NOT NULL DEFAULT 0,
    down         INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (bucket_start, process_name)
);
CREATE TABLE config_meta (
    profile_id     INTEGER PRIMARY KEY,
    name           TEXT,
    group_name     TEXT,
    type           TEXT,
    server_address TEXT,
    first_seen     INTEGER NOT NULL DEFAULT 0,
    last_seen      INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE app_meta (
    process_name TEXT PRIMARY KEY,
    last_path    TEXT,
    first_seen   INTEGER NOT NULL DEFAULT 0,
    last_seen    INTEGER NOT NULL DEFAULT 0
);

INSERT INTO config_meta VALUES (1, 'Tokyo', 'Default', 'xrayvless', 'hidden1.example', 0, 0);
INSERT INTO config_meta VALUES (2, 'Direct', 'Default', 'xrayvless', 'hidden2.example', 0, 0);
INSERT INTO config_meta VALUES (3, 'Direct', 'Default', 'custom', 'hidden3.example', 0, 0);
INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 0, 0);
INSERT INTO config_meta VALUES (900, 'Bypass', '', 'direct', '', 0, 0);
INSERT INTO config_meta VALUES (901, 'Direct', '', '', '', 0, 0);
INSERT INTO config_meta VALUES (902, 'Bypass', '', ' Direct ', '', 0, 0);
INSERT INTO config_meta VALUES (903, ' Direct ', '', ' ' || char(9), '', 0, 0);
INSERT INTO config_meta VALUES (904, 'Direct', '', ' xrayvless ', '', 0, 0);
INSERT INTO app_meta VALUES ('Safari', '/Applications/Safari.app/Contents/MacOS/Safari', 0, 0);

-- 2026-10-10 10:00:00 +08:00 = 1791597600
-- 2026-10-10 10:59:00 +08:00 = 1791601140 (same archive boundary hour)
-- 2026-10-11 09:00:00 +08:00 = 1791680400
INSERT INTO config_traffic_hour VALUES (1791597600, 1, 10000, 20000);
INSERT INTO config_traffic_hour VALUES (1791597600, 2, 5000, 7000);
INSERT INTO config_traffic_hour VALUES (1791597600, -101, 1111, 2222);
INSERT INTO config_traffic_hour VALUES (1791597600, 900, 333, 444);
INSERT INTO config_traffic_hour VALUES (1791597600, 901, 555, 666);

INSERT INTO config_traffic_minute VALUES (1791601140, 2, 1200, 1800);
INSERT INTO config_traffic_minute VALUES (1791601140, 3, 2500, 3500);
INSERT INTO config_traffic_minute VALUES (1791680400, 1, 4000, 6000);
INSERT INTO config_traffic_minute VALUES (1791680400, -101, 777, 888);
INSERT INTO config_traffic_minute VALUES (1791680400, 902, 100, 200);
INSERT INTO config_traffic_minute VALUES (1791680400, 903, 10, 20);
INSERT INTO config_traffic_minute VALUES (1791680400, 904, 1, 2);

INSERT INTO app_traffic_hour VALUES (1791597600, 'Safari', 15000, 27000);
INSERT INTO app_traffic_minute VALUES (1791601140, 'Safari', 3700, 5300);
INSERT INTO app_traffic_minute VALUES (1791680400, 'Safari', 4000, 6000);
SQL

    local mode option rc output
    for mode in fixed dynamic; do
        for option in range window; do
            local args=(--from 2020-01-01 --to 2020-01-02)
            if [[ "$option" == window ]]; then
                args=(--window "empty=2020-01-01..2020-01-02")
            fi
            rc=0
            output="$("$AUDIT_BIN" --db "$syn_db" --mode "$mode" "${args[@]}" 2>&1)" || rc=$?
            if [[ $rc -ne 1 || "$output" != *"cannot be combined"* || "$output" == *"WINDOW|"* ]]; then
                echo "ERROR: Expected rejection of $mode with custom $option" >&2
                return 1
            fi
        done
    done
    output="$("$AUDIT_BIN" --db "$syn_db" --mode all --window 'check=1791680400..1791680460:minute')"
    if grep -Eq '^(PROXY:|THRONE:|ACTIVE_NICS:|PROFILE\|[^|]+\|[^|]+|PROFILE\|[^|]+\|\|[^|]+)' <<< "$output"; then
        echo "ERROR: Private diagnostics present in default output" >&2
        return 1
    fi
    if ! awk -F'|' '$1 == "WINDOW" && $2 == "check" && $3 == "custom" && $10 == 10003 && $19 == 1995 {ok=1} END {exit !ok}' <<< "$output"; then
        echo "ERROR: Incorrect custom window or whitespace classification" >&2
        return 1
    fi
    reconcile_one_db "$syn_db" --mode dynamic
    echo ""
    echo "==> Testing custom date window on synthetic DB"
    reconcile_one_db "$syn_db" --mode custom --from "2026-10-10" --to "2026-10-12" --granularity day
    echo ""

    echo "==> Testing INSUFFICIENT_DATA refusal on empty DB and empty custom range"
    sqlite3 "$empty_db" <<'SQL'
CREATE TABLE config_traffic_minute (bucket_start INTEGER NOT NULL, profile_id INTEGER NOT NULL, up INTEGER NOT NULL DEFAULT 0, down INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (bucket_start, profile_id));
CREATE TABLE config_traffic_hour (bucket_start INTEGER NOT NULL, profile_id INTEGER NOT NULL, up INTEGER NOT NULL DEFAULT 0, down INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (bucket_start, profile_id));
CREATE TABLE app_traffic_minute (bucket_start INTEGER NOT NULL, process_name TEXT NOT NULL, up INTEGER NOT NULL DEFAULT 0, down INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (bucket_start, process_name));
CREATE TABLE app_traffic_hour (bucket_start INTEGER NOT NULL, process_name TEXT NOT NULL, up INTEGER NOT NULL DEFAULT 0, down INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (bucket_start, process_name));
CREATE TABLE config_meta (profile_id INTEGER PRIMARY KEY, name TEXT, group_name TEXT, type TEXT, server_address TEXT, first_seen INTEGER NOT NULL DEFAULT 0, last_seen INTEGER NOT NULL DEFAULT 0);
CREATE TABLE app_meta (process_name TEXT PRIMARY KEY, last_path TEXT, first_seen INTEGER NOT NULL DEFAULT 0, last_seen INTEGER NOT NULL DEFAULT 0);
SQL

    local empty_rc=0
    reconcile_one_db "$empty_db" --mode all || empty_rc=$?
    if [[ $empty_rc -ne 2 ]]; then
        echo "ERROR: Expected exit code 2 (INSUFFICIENT_DATA) on empty DB, got $empty_rc" >&2
        return 1
    fi

    local oob_rc=0
    reconcile_one_db "$syn_db" --from "2020-01-01" --to "2020-01-02" || oob_rc=$?
    if [[ $oob_rc -ne 2 ]]; then
        echo "ERROR: Expected exit code 2 (INSUFFICIENT_DATA) on out-of-range custom window, got $oob_rc" >&2
        return 1
    fi

    echo "==> SYNTHETIC & INSUFFICIENT_DATA VERIFICATION PASSED"
}

if [[ $RUN_SYNTHETIC -eq 1 ]]; then
    run_synthetic_suite
    exit 0
fi

if [[ ${#EXTRA_ARGS[@]} -gt 0 ]]; then
    reconcile_one_db "$DB_PATH" "${EXTRA_ARGS[@]}"
else
    reconcile_one_db "$DB_PATH"
fi
