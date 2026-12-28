import Foundation
import SQLite3
import Darwin

public enum RepositoryError: Error, Equatable, Sendable {
    case missingFile(path: String)
    case permissionDenied(path: String)
    case schemaInvalid(detail: String)
    case sqliteFailure(code: Int32, message: String)

    public var asDatabaseHealth: DatabaseHealth {
        switch self {
        case .missingFile(let path):
            return .missingFile(path: path)
        case .permissionDenied(let path):
            return .permissionDenied(path: path)
        case .schemaInvalid(let detail):
            return .schemaInvalid(detail: detail)
        case .sqliteFailure(_, let message):
            return .unavailable(detail: message)
        }
    }
}

public struct DatabaseFileFingerprint: Equatable, Hashable, Sendable {
    private struct FileStamp: Equatable, Hashable, Sendable {
        let exists: Bool
        let inode: UInt64
        let size: Int64
        let mtimeSec: Int
        let mtimeNsec: Int
        let mode: UInt16

        static let missing = FileStamp(exists: false, inode: 0, size: 0, mtimeSec: 0, mtimeNsec: 0, mode: 0)
    }

    private let main: FileStamp
    private let wal: FileStamp

    /// Captures a lightweight POSIX `stat()` fingerprint of the SQLite database and its WAL file.
    /// Intentionally excludes `-shm` because SQLite read-only WAL connections may map/update `-shm`.
    /// Returns `nil` when the main database file is absent or inaccessible so callers always run full health checks.
    public static func capture(for path: String) -> DatabaseFileFingerprint? {
        guard let mainStamp = readStamp(at: path), mainStamp.exists else {
            return nil
        }
        let walStamp = readStamp(at: path + "-wal") ?? .missing
        return DatabaseFileFingerprint(main: mainStamp, wal: walStamp)
    }

    private static func readStamp(at path: String) -> FileStamp? {
        var st = stat()
        guard stat(path, &st) == 0 else {
            return nil
        }
        return FileStamp(
            exists: true,
            inode: UInt64(st.st_ino),
            size: Int64(st.st_size),
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec,
            mode: UInt16(st.st_mode)
        )
    }
}

public actor ThroneStatsRepository {
    public static let defaultDatabasePath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Preferences/Throne/config/throne_stats.db"
    }()

    /// Default freshness threshold (3 minutes) for treating the latest minute bucket as current rate.
    public static let defaultMinuteFreshnessSeconds: TimeInterval = 180.0

    private static let requiredTables: Set<String> = [
        "config_traffic_minute",
        "config_traffic_hour",
        "app_traffic_minute",
        "app_traffic_hour",
        "config_meta",
        "app_meta"
    ]

    private static let requiredColumns: [String: Set<String>] = [
        "config_traffic_minute": ["bucket_start", "profile_id", "up", "down"],
        "config_traffic_hour": ["bucket_start", "profile_id", "up", "down"],
        "app_traffic_minute": ["bucket_start", "process_name", "up", "down"],
        "app_traffic_hour": ["bucket_start", "process_name", "up", "down"],
        "config_meta": ["profile_id", "name", "group_name", "type"],
        "app_meta": ["process_name", "last_path"]
    ]

    private static let directWhitespace = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: "\u{0085}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}")
    )

    private var databasePath: String
    nonisolated let demoTime: Date?
    private let beforeQueryHook: (@Sendable (String) async -> Void)?

    public init(
        databasePath: String = ThroneStatsRepository.defaultDatabasePath,
        beforeQueryHook: (@Sendable (String) async -> Void)? = nil
    ) {
        self.databasePath = Self.normalizePath(databasePath)
        self.demoTime = nil
        self.beforeQueryHook = beforeQueryHook
    }

    init(demoAt time: Date) {
        databasePath = DemoData.path
        demoTime = time
        beforeQueryHook = nil
    }

    public func updateDatabasePath(_ newPath: String) {
        guard demoTime == nil else { return }
        self.databasePath = Self.normalizePath(newPath)
    }

    public func currentDatabasePath() -> String {
        databasePath
    }

    public static func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return defaultDatabasePath }
        return (trimmed as NSString).expandingTildeInPath
    }

    /// Centralized SQL predicate identifying Direct records.
    /// Rules:
    /// 1. Built-in Throne Direct profile (`profile_id = -101`) is always Direct.
    /// 2. Metadata with explicit `type = 'direct'` (case-insensitive) is Direct.
    /// 3. Metadata with an explicit non-direct protocol type (e.g. `xrayvless`, `shadowsocks`, `custom`) is NEVER
    ///    classified as Direct even if its display `name` is `'Direct'`.
    /// 4. Only when `type` is empty/NULL does `name = 'Direct'` fall back to Direct.
    public static func directProfilePredicateSQL(tableAlias: String = "c", metaAlias: String = "m") -> String {
        // SQLite's single-argument TRIM only handles ASCII spaces.
        let whitespace = "char(9,10,11,12,13,32,133,160,5760,8192,8193,8194,8195,8196,8197,8198,8199,8200,8201,8202,8232,8233,8239,8287,12288)"
        let type = "LOWER(TRIM(COALESCE(\(metaAlias).type, ''), \(whitespace)))"
        let name = "LOWER(TRIM(COALESCE(\(metaAlias).name, ''), \(whitespace)))"
        return "(\(tableAlias).profile_id = -101 OR \(type) = 'direct' OR (\(type) = '' AND \(name) = 'direct'))"
    }

    /// Swift mirror of `directProfilePredicateSQL` for deterministic classification and audit verification.
    public static func isDirectProfile(profileId: Int64, type: String?, name: String?) -> Bool {
        if profileId == -101 { return true }
        let normalizedType = normalizeDirectText(type)
        if normalizedType == "direct" { return true }
        if normalizedType.isEmpty {
            let normalizedName = normalizeDirectText(name)
            return normalizedName == "direct"
        }
        return false
    }

    private static func normalizeDirectText(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: directWhitespace).lowercased()
    }

    public static func classifyProfile(profileId: Int64, type: String?, name: String?) -> ProfileClassification {
        isDirectProfile(profileId: profileId, type: type, name: name) ? .direct : .proxy
    }

    private func resolvedPath(_ overridePath: String?) -> String {
        if demoTime != nil { return DemoData.path }
        if let overridePath {
            return Self.normalizePath(overridePath)
        }
        return databasePath
    }

    // MARK: - Public Queries

    public func checkHealth(databasePath overridePath: String? = nil) async -> DatabaseHealth {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        do {
            let coverage = try withReadOnlySnapshot(at: targetPath) { db in
                try fetchCoverage(db: db)
            }
            return .connected(coverage)
        } catch let error as RepositoryError {
            return error.asDatabaseHealth
        } catch {
            return .unavailable(detail: error.localizedDescription)
        }
    }

    public func fetchTodayTotals(
        now: Date = Date(),
        calendar: Calendar = .current,
        databasePath overridePath: String? = nil
    ) async throws -> TrafficTotals {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        let window = TimeWindow.make(preset: .today, now: now, calendar: calendar)
        return try withReadOnlySnapshot(at: targetPath) { db in
            try queryProxyTotals(db: db, start: window.startEpoch, end: window.endEpoch)
        }
    }

    public func fetchQuickSummary(
        now: Date = Date(),
        calendar: Calendar = .current,
        freshnessWindowSeconds: TimeInterval = ThroneStatsRepository.defaultMinuteFreshnessSeconds,
        databasePath overridePath: String? = nil
    ) async throws -> QuickPanelSummary {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        let todayWin = TimeWindow.make(preset: .today, now: now, calendar: calendar)
        let yesterdayWin = TimeWindow.make(preset: .yesterday, now: now, calendar: calendar)
        let last7Win = TimeWindow.make(preset: .last7Days, now: now, calendar: calendar)
        let monthWin = TimeWindow.make(preset: .thisMonth, now: now, calendar: calendar)

        return try withReadOnlySnapshot(at: targetPath) { db in
            let today = try queryProxyTotals(db: db, start: todayWin.startEpoch, end: todayWin.endEpoch)
            let yesterday = try queryProxyTotals(db: db, start: yesterdayWin.startEpoch, end: yesterdayWin.endEpoch)
            let last7 = try queryProxyTotals(db: db, start: last7Win.startEpoch, end: last7Win.endEpoch)
            let month = try queryProxyTotals(db: db, start: monthWin.startEpoch, end: monthWin.endEpoch)
            let topApps = try queryAppRanking(db: db, start: todayWin.startEpoch, end: todayWin.endEpoch, limit: 5).rows
            let rateState = try queryProxyMinuteRateState(db: db, now: now, freshnessWindowSeconds: freshnessWindowSeconds)
            let coverage = try fetchCoverage(db: db)

            return QuickPanelSummary(
                sourcePath: targetPath,
                today: today,
                yesterday: yesterday,
                last7Days: last7,
                thisMonth: month,
                todayTopApps: topApps,
                latestMinuteRate: rateState.activeRate,
                proxyMinuteRateState: rateState,
                coverage: coverage,
                fetchedAt: now
            )
        }
    }

    public func fetchAnalyticsReport(
        window: TimeWindow,
        requestedGranularity: ChartGranularity,
        now: Date = Date(),
        calendar: Calendar = .current,
        databasePath overridePath: String? = nil
    ) async throws -> AnalyticsReport {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        return try withReadOnlySnapshot(at: targetPath) { db in
            let totals = try queryProxyTotals(db: db, start: window.startEpoch, end: window.endEpoch)
            let previousTotals = try queryProxyTotals(db: db, start: window.previousStartEpoch, end: window.previousEndEpoch)
            let directTotals = try queryDirectTotals(db: db, start: window.startEpoch, end: window.endEpoch)
            let nodes = try queryNodeRanking(db: db, start: window.startEpoch, end: window.endEpoch, totalBytes: totals.total)
            let appResult = try queryAppRanking(db: db, start: window.startEpoch, end: window.endEpoch, limit: nil)
            let coverage = try fetchCoverage(db: db)

            let hourRowsInRange = try queryProxyHourRowCount(db: db, start: window.startEpoch, end: window.endEpoch)

            var effectiveGranularity = requestedGranularity
            var fallbackReason: String? = nil

            let days = calendar.dateComponents([.day], from: window.start, to: window.end).day ?? 0
            if requestedGranularity != .day && days > 31 {
                effectiveGranularity = .day
                fallbackReason = "所选时间跨度超过 31 天，趋势图已自动切换为天粒度"
            } else if requestedGranularity == .minute {
                let spanSeconds = window.endEpoch - window.startEpoch
                if hourRowsInRange > 0 {
                    effectiveGranularity = .hour
                    fallbackReason = "所选时间段包含已归档的小时级数据（分钟明细仅保留最近约 48 小时），趋势图已自动切换为小时粒度"
                } else if spanSeconds > 48 * 3600 {
                    effectiveGranularity = .hour
                    fallbackReason = "所选时间跨度超过 48 小时，趋势图已自动切换为小时粒度以保证可读性"
                }
            }

            let series = try queryProxySeries(
                db: db,
                window: window,
                granularity: effectiveGranularity,
                now: now,
                calendar: calendar
            )

            var timezoneLimitationNote: String? = nil
            let isNonWholeHourTimezone = (window.startEpoch % 3600 != 0) || (window.endEpoch % 3600 != 0)
            if isNonWholeHourTimezone {
                let straddlingHourRows = try queryStraddlingProxyHourRowCount(db: db, start: window.startEpoch, end: window.endEpoch)
                if hourRowsInRange > 0 || straddlingHourRows > 0 {
                    let offsetStr = Self.formatTimezoneOffset(calendar.timeZone, at: window.start)
                    timezoneLimitationNote = "当前时区（\(offsetStr)）相对 UTC 存在非整点偏移：已归档小时数据（config_traffic_hour）按 UTC 整点聚合存储，无法按半点/刻钟边界精确拆分，跨本地零点的归档小时整桶归入其起始时间所在自然日；分钟明细已按精确分钟归属本地日期，趋势图与代理总量保持严格一致。"
                }
            }

            return AnalyticsReport(
                sourcePath: targetPath,
                window: window,
                requestedGranularity: requestedGranularity,
                effectiveGranularity: effectiveGranularity,
                granularityFallbackReason: fallbackReason,
                timezoneLimitationNote: timezoneLimitationNote,
                totals: totals,
                previousTotals: previousTotals,
                directTotals: directTotals,
                appDimensionTotals: appResult.totals,
                series: series,
                apps: appResult.rows,
                nodes: nodes,
                coverage: coverage,
                fetchedAt: now
            )
        }
    }

    public func fetchFixedRangeTotals(
        startEpoch: Int64,
        endEpoch: Int64,
        databasePath overridePath: String? = nil
    ) async throws -> (proxy: TrafficTotals, direct: TrafficTotals, app: TrafficTotals) {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        return try withReadOnlySnapshot(at: targetPath) { db in
            let proxy = try queryProxyTotals(db: db, start: startEpoch, end: endEpoch)
            let direct = try queryDirectTotals(db: db, start: startEpoch, end: endEpoch)
            let app = try queryAppTotals(db: db, start: startEpoch, end: endEpoch)
            return (proxy, direct, app)
        }
    }

    /// Returns all profiles present in `config_meta` or traffic tables along with their
    /// SQL-evaluated classification (`PROXY` vs `DIRECT`). Never selects `server_address`.
    public func fetchProfileClassifications(databasePath overridePath: String? = nil) async throws -> [ProfileMetaAuditRow] {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        return try withReadOnlySnapshot(at: targetPath) { db in
            let directPred = Self.directProfilePredicateSQL(tableAlias: "p", metaAlias: "m")
            let sql = """
            WITH all_profiles AS (
                SELECT profile_id FROM config_meta
                UNION
                SELECT DISTINCT profile_id FROM config_traffic_hour
                UNION
                SELECT DISTINCT profile_id FROM config_traffic_minute
            )
            SELECT p.profile_id,
                   COALESCE(m.name, '') AS name,
                   COALESCE(m.type, '') AS type,
                   CASE WHEN \(directPred) THEN 1 ELSE 0 END AS is_direct
            FROM all_profiles p
            LEFT JOIN config_meta m ON m.profile_id = p.profile_id
            ORDER BY p.profile_id ASC;
            """
            var stmt: OpaquePointer?
            let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
            guard rc == SQLITE_OK, let stmt else {
                throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }

            var rows: [ProfileMetaAuditRow] = []
            while true {
                let stepRC = sqlite3_step(stmt)
                if stepRC == SQLITE_ROW {
                    let profileId = sqlite3_column_int64(stmt, 0)
                    let name = Self.columnText(stmt, 1)
                    let type = Self.columnText(stmt, 2)
                    let isDirect = sqlite3_column_int64(stmt, 3) != 0
                    rows.append(ProfileMetaAuditRow(
                        profileId: profileId,
                        name: name,
                        type: type,
                        classification: isDirect ? .direct : .proxy
                    ))
                } else if stepRC == SQLITE_DONE {
                    break
                } else {
                    throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
                }
            }
            return rows
        }
    }

    public func fetchWindowRowCount(
        startEpoch: Int64,
        endEpoch: Int64,
        databasePath overridePath: String? = nil
    ) async throws -> Int {
        let targetPath = resolvedPath(overridePath)
        if let beforeQueryHook {
            await beforeQueryHook(targetPath)
        }
        return try withReadOnlySnapshot(at: targetPath) { db in
            let sql = """
            SELECT
                (SELECT COUNT(*) FROM config_traffic_hour WHERE bucket_start >= ?1 AND bucket_start < ?2) +
                (SELECT COUNT(*) FROM config_traffic_minute WHERE bucket_start >= ?1 AND bucket_start < ?2) +
                (SELECT COUNT(*) FROM app_traffic_hour WHERE bucket_start >= ?1 AND bucket_start < ?2) +
                (SELECT COUNT(*) FROM app_traffic_minute WHERE bucket_start >= ?1 AND bucket_start < ?2);
            """
            return try queryCount(db: db, sql: sql, start: startEpoch, end: endEpoch)
        }
    }

    // MARK: - Read-Only Snapshot Connection

    private func withReadOnlySnapshot<T>(at path: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        if let demoTime {
            // Never pass a caller-supplied path to a writable SQLite handle.
            var memory: OpaquePointer?
            let rc = sqlite3_open(":memory:", &memory)
            defer { sqlite3_close_v2(memory) }
            guard rc == SQLITE_OK, let memory else {
                throw RepositoryError.sqliteFailure(code: rc, message: "无法创建演示数据")
            }
            try execSimple(db: memory, sql: DemoData.seedSQL(at: demoTime))
            try execSimple(db: memory, sql: "PRAGMA query_only = ON;")
            return try body(memory)
        }

        let fm = FileManager.default

        guard fm.fileExists(atPath: path) else {
            throw RepositoryError.missingFile(path: path)
        }
        guard fm.isReadableFile(atPath: path) else {
            throw RepositoryError.permissionDenied(path: path)
        }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let openRC = sqlite3_open_v2(path, &db, flags, nil)
        guard openRC == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let db { sqlite3_close_v2(db) }
            if openRC == SQLITE_PERM || openRC == SQLITE_CANTOPEN {
                if !fm.isReadableFile(atPath: path) {
                    throw RepositoryError.permissionDenied(path: path)
                }
            }
            throw RepositoryError.sqliteFailure(code: openRC, message: msg)
        }
        defer { sqlite3_close_v2(handle) }

        try execSimple(db: handle, sql: "PRAGMA query_only = ON;")
        try execSimple(db: handle, sql: "PRAGMA busy_timeout = 1500;")
        try execSimple(db: handle, sql: "BEGIN DEFERRED;")

        do {
            try validateSchema(db: handle)
            let result = try body(handle)
            try? execSimple(db: handle, sql: "COMMIT;")
            return result
        } catch {
            try? execSimple(db: handle, sql: "ROLLBACK;")
            throw error
        }
    }

    private static func formatTimezoneOffset(_ tz: TimeZone, at date: Date) -> String {
        let seconds = tz.secondsFromGMT(for: date)
        let sign = seconds >= 0 ? "+" : "-"
        let absSec = abs(seconds)
        let hours = absSec / 3600
        let minutes = (absSec % 3600) / 60
        return String(format: "UTC%@%02d:%02d", sign, hours, minutes)
    }

    private func execSimple(db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            throw RepositoryError.sqliteFailure(code: rc, message: msg)
        }
    }

    private func validateSchema(db: OpaquePointer) throws {
        let sql = "SELECT name FROM sqlite_master WHERE type = 'table';"
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var found = Set<String>()
        while true {
            let stepRC = sqlite3_step(stmt)
            if stepRC == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    found.insert(String(cString: cStr))
                }
            } else if stepRC == SQLITE_DONE {
                break
            } else {
                throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
            }
        }

        let missing = Self.requiredTables.subtracting(found).sorted()
        if !missing.isEmpty {
            throw RepositoryError.schemaInvalid(detail: "缺少数据表：\(missing.joined(separator: ", "))")
        }

        var missingColumns: [String] = []
        for table in Self.requiredColumns.keys.sorted() {
            let pragma = "PRAGMA table_info(\"\(table)\");"
            var columnStmt: OpaquePointer?
            let columnRC = sqlite3_prepare_v2(db, pragma, -1, &columnStmt, nil)
            guard columnRC == SQLITE_OK, let columnStmt else {
                throw RepositoryError.sqliteFailure(code: columnRC, message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(columnStmt) }

            var columns = Set<String>()
            while true {
                let stepRC = sqlite3_step(columnStmt)
                if stepRC == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(columnStmt, 1) {
                        columns.insert(String(cString: cStr))
                    }
                } else if stepRC == SQLITE_DONE {
                    break
                } else {
                    throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
                }
            }

            for column in Self.requiredColumns[table, default: []].subtracting(columns).sorted() {
                missingColumns.append("\(table).\(column)")
            }
        }
        if !missingColumns.isEmpty {
            throw RepositoryError.schemaInvalid(detail: "缺少数据字段：\(missingColumns.joined(separator: ", "))")
        }
    }

    // MARK: - SQLite Query Helpers

    /// Queries proxy traffic totals from `config_traffic_hour` and `config_traffic_minute`,
    /// strictly excluding explicitly identified Direct records.
    private func queryProxyTotals(db: OpaquePointer, start: Int64, end: Int64) throws -> TrafficTotals {
        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        let sql = """
        SELECT COALESCE(SUM(up), 0), COALESCE(SUM(down), 0)
        FROM (
            SELECT c.up, c.down
            FROM config_traffic_hour c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
              AND NOT \(directPred)
            UNION ALL
            SELECT c.up, c.down
            FROM config_traffic_minute c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
              AND NOT \(directPred)
        );
        """
        return try queryTotalsRow(db: db, sql: sql, start: start, end: end)
    }

    /// Queries explicitly identified Direct traffic totals separately (never mixed with proxy totals).
    private func queryDirectTotals(db: OpaquePointer, start: Int64, end: Int64) throws -> TrafficTotals {
        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        let sql = """
        SELECT COALESCE(SUM(up), 0), COALESCE(SUM(down), 0)
        FROM (
            SELECT c.up, c.down
            FROM config_traffic_hour c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
              AND \(directPred)
            UNION ALL
            SELECT c.up, c.down
            FROM config_traffic_minute c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
              AND \(directPred)
        );
        """
        return try queryTotalsRow(db: db, sql: sql, start: start, end: end)
    }

    private func queryAppTotals(db: OpaquePointer, start: Int64, end: Int64) throws -> TrafficTotals {
        let sql = """
        SELECT COALESCE(SUM(up), 0), COALESCE(SUM(down), 0)
        FROM (
            SELECT up, down FROM app_traffic_hour WHERE bucket_start >= ?1 AND bucket_start < ?2
            UNION ALL
            SELECT up, down FROM app_traffic_minute WHERE bucket_start >= ?1 AND bucket_start < ?2
        );
        """
        return try queryTotalsRow(db: db, sql: sql, start: start, end: end)
    }

    private func queryTotalsRow(db: OpaquePointer, sql: String, start: Int64, end: Int64) throws -> TrafficTotals {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, start)
        sqlite3_bind_int64(stmt, 2, end)

        let stepRC = sqlite3_step(stmt)
        if stepRC == SQLITE_ROW {
            let up = sqlite3_column_int64(stmt, 0)
            let down = sqlite3_column_int64(stmt, 1)
            return TrafficTotals(upload: up, download: down)
        } else if stepRC == SQLITE_DONE {
            return .zero
        } else {
            throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
    }

    private func queryProxyHourRowCount(db: OpaquePointer, start: Int64, end: Int64) throws -> Int {
        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        let sql = """
        SELECT COUNT(*)
        FROM config_traffic_hour c
        LEFT JOIN config_meta m ON m.profile_id = c.profile_id
        WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
          AND NOT \(directPred);
        """
        return try queryCount(db: db, sql: sql, start: start, end: end)
    }

    private func queryStraddlingProxyHourRowCount(db: OpaquePointer, start: Int64, end: Int64) throws -> Int {
        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        let sql = """
        SELECT COUNT(*)
        FROM config_traffic_hour c
        LEFT JOIN config_meta m ON m.profile_id = c.profile_id
        WHERE ((c.bucket_start < ?1 AND c.bucket_start + 3600 > ?1)
            OR (c.bucket_start < ?2 AND c.bucket_start + 3600 > ?2))
          AND NOT \(directPred);
        """
        return try queryCount(db: db, sql: sql, start: start, end: end)
    }

    private func queryCount(db: OpaquePointer, sql: String, start: Int64, end: Int64) throws -> Int {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, start)
        sqlite3_bind_int64(stmt, 2, end)
        let stepRC = sqlite3_step(stmt)
        guard stepRC == SQLITE_ROW else {
            throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func queryProxySeries(
        db: OpaquePointer,
        window: TimeWindow,
        granularity: ChartGranularity,
        now: Date,
        calendar: Calendar
    ) throws -> [TrafficBucketPoint] {
        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        switch granularity {
        case .minute:
            let sql = """
            SELECT c.bucket_start, COALESCE(SUM(c.up), 0), COALESCE(SUM(c.down), 0)
            FROM config_traffic_minute c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
              AND NOT \(directPred)
            GROUP BY c.bucket_start
            ORDER BY c.bucket_start ASC;
            """
            let raw = try queryBuckets(db: db, sql: sql, start: window.startEpoch, end: window.endEpoch)
            return fillMinuteBuckets(raw: raw, window: window, now: now)

        case .hour:
            let sql = """
            SELECT hr_bucket, COALESCE(SUM(up), 0), COALESCE(SUM(down), 0)
            FROM (
                SELECT c.bucket_start AS hr_bucket, c.up, c.down
                FROM config_traffic_hour c
                LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
                  AND NOT \(directPred)
                UNION ALL
                SELECT c.bucket_start AS hr_bucket, c.up, c.down
                FROM config_traffic_minute c
                LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
                  AND NOT \(directPred)
            )
            GROUP BY hr_bucket
            ORDER BY hr_bucket ASC;
            """
            let raw = try queryBuckets(db: db, sql: sql, start: window.startEpoch, end: window.endEpoch)
            return fillHourBuckets(raw: raw, window: window, now: now, calendar: calendar)

        case .day:
            // Preserve exact bucket_start (do NOT floor minute buckets to UTC hours) so
            // non-whole-hour timezones such as UTC+5:30 or UTC+5:45 attribute every minute
            // to its exact local calendar day without omission or day-shift.
            let sql = """
            SELECT ts, COALESCE(SUM(up), 0), COALESCE(SUM(down), 0)
            FROM (
                SELECT c.bucket_start AS ts, c.up, c.down
                FROM config_traffic_hour c
                LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
                  AND NOT \(directPred)
                UNION ALL
                SELECT c.bucket_start AS ts, c.up, c.down
                FROM config_traffic_minute c
                LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
                  AND NOT \(directPred)
            )
            GROUP BY ts
            ORDER BY ts ASC;
            """
            let rawRows = try queryBuckets(db: db, sql: sql, start: window.startEpoch, end: window.endEpoch)
            var byDay: [Int64: (up: Int64, down: Int64)] = [:]
            for (ts, up, down) in rawRows {
                let dayStart = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(ts)))
                let key = Int64(dayStart.timeIntervalSince1970)
                let cur = byDay[key] ?? (0, 0)
                byDay[key] = (cur.up + up, cur.down + down)
            }
            return fillDayBuckets(byDay: byDay, window: window, now: now, calendar: calendar)
        }
    }

    private func queryBuckets(db: OpaquePointer, sql: String, start: Int64, end: Int64) throws -> [(Int64, Int64, Int64)] {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, start)
        sqlite3_bind_int64(stmt, 2, end)

        var rows: [(Int64, Int64, Int64)] = []
        while true {
            let stepRC = sqlite3_step(stmt)
            if stepRC == SQLITE_ROW {
                let ts = sqlite3_column_int64(stmt, 0)
                let up = sqlite3_column_int64(stmt, 1)
                let down = sqlite3_column_int64(stmt, 2)
                rows.append((ts, up, down))
            } else if stepRC == SQLITE_DONE {
                break
            } else {
                throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
            }
        }
        return rows
    }

    private func fillMinuteBuckets(raw: [(Int64, Int64, Int64)], window: TimeWindow, now: Date) -> [TrafficBucketPoint] {
        if raw.isEmpty { return [] }
        var dict: [Int64: (Int64, Int64)] = [:]
        dict.reserveCapacity(raw.count)
        for (ts, up, down) in raw {
            dict[ts] = (up, down)
        }
        let nowMinute = (Int64(now.timeIntervalSince1970) / 60) * 60 + 60
        let effectiveEnd = min(window.endEpoch, max(nowMinute, (raw.last?.0 ?? window.startEpoch) + 60))
        var points: [TrafficBucketPoint] = []
        var cursor = (window.startEpoch / 60) * 60
        while cursor < effectiveEnd {
            let pair = dict[cursor] ?? (0, 0)
            points.append(TrafficBucketPoint(timestamp: Date(timeIntervalSince1970: Double(cursor)), upload: pair.0, download: pair.1))
            cursor += 60
        }
        return points
    }

    private func fillHourBuckets(
        raw: [(Int64, Int64, Int64)],
        window: TimeWindow,
        now: Date,
        calendar: Calendar
    ) -> [TrafficBucketPoint] {
        if raw.isEmpty { return [] }
        var dict: [Int64: (Int64, Int64)] = [:]
        dict.reserveCapacity(raw.count)
        for (ts, up, down) in raw {
            let date = Date(timeIntervalSince1970: Double(ts))
            let localHourStart = calendarStartOfHour(date, calendar: calendar)
            let key = Int64(localHourStart.timeIntervalSince1970)
            let existing = dict[key] ?? (0, 0)
            dict[key] = (existing.0 + up, existing.1 + down)
        }
        let nowHourStart = calendarStartOfHour(now, calendar: calendar)
        let nowHourEnd = Int64((calendar.date(byAdding: .hour, value: 1, to: nowHourStart) ?? nowHourStart).timeIntervalSince1970)
        let effectiveEnd = min(window.endEpoch, max(nowHourEnd, (raw.last?.0 ?? window.startEpoch) + 3600))
        var points: [TrafficBucketPoint] = []
        var cursor = calendarStartOfHour(Date(timeIntervalSince1970: Double(window.startEpoch)), calendar: calendar)
        while cursor.timeIntervalSince1970 < Double(effectiveEnd) {
            let key = Int64(cursor.timeIntervalSince1970)
            let pair = dict[key] ?? (0, 0)
            points.append(TrafficBucketPoint(timestamp: cursor, upload: pair.0, download: pair.1))
            guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor) else { break }
            cursor = next
        }
        return points
    }

    private func calendarStartOfHour(_ date: Date, calendar: Calendar) -> Date {
        // Reconstructing wall-clock components collapses the two hours on a DST rollback.
        calendar.dateInterval(of: .hour, for: date)?.start ?? date
    }

    private func fillDayBuckets(
        byDay: [Int64: (up: Int64, down: Int64)],
        window: TimeWindow,
        now: Date,
        calendar: Calendar
    ) -> [TrafficBucketPoint] {
        if byDay.isEmpty { return [] }
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let lastDataDay = byDay.keys.max().map { Date(timeIntervalSince1970: Double($0)) }
        let lastDataNextDay = lastDataDay.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } ?? window.start
        let firstDataDay = byDay.keys.min().map { Date(timeIntervalSince1970: Double($0)) }
        let startCursor = min(calendar.startOfDay(for: window.start), firstDataDay ?? calendar.startOfDay(for: window.start))
        let effectiveEnd = max(min(window.end, max(tomorrowStart, lastDataNextDay)), lastDataNextDay)
        // A manually entered ancient start date must not create millions of empty bars.
        if (calendar.dateComponents([.day], from: startCursor, to: effectiveEnd).day ?? 0) > 3660 {
            return byDay.sorted { $0.key < $1.key }.map { key, value in
                TrafficBucketPoint(timestamp: Date(timeIntervalSince1970: Double(key)),
                                   upload: value.up, download: value.down)
            }
        }

        var points: [TrafficBucketPoint] = []
        var cursor = startCursor
        while cursor < effectiveEnd {
            let key = Int64(cursor.timeIntervalSince1970)
            let pair = byDay[key] ?? (0, 0)
            points.append(TrafficBucketPoint(timestamp: cursor, upload: pair.up, download: pair.down))
            guard let rawNext = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            let next = calendar.startOfDay(for: rawNext)
            guard next > cursor else { break }
            cursor = next
        }
        return points
    }

    private func queryNodeRanking(db: OpaquePointer, start: Int64, end: Int64, totalBytes: Int64) throws -> [NodeTrafficRow] {
        // Privacy: intentionally never select `server_address` from `config_meta`.
        // Scope: strictly exclude Direct records so node ranking & share sum to proxy totals.
        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        let sql = """
        WITH agg AS (
            SELECT profile_id, COALESCE(SUM(up), 0) AS up, COALESCE(SUM(down), 0) AS down
            FROM (
                SELECT c.profile_id, c.up, c.down
                FROM config_traffic_hour c
                LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
                  AND NOT \(directPred)
                UNION ALL
                SELECT c.profile_id, c.up, c.down
                FROM config_traffic_minute c
                LEFT JOIN config_meta m ON m.profile_id = c.profile_id
                WHERE c.bucket_start >= ?1 AND c.bucket_start < ?2
                  AND NOT \(directPred)
            )
            GROUP BY profile_id
        )
        SELECT a.profile_id,
               COALESCE(m.name, '') AS name,
               COALESCE(m.group_name, '') AS group_name,
               COALESCE(m.type, '') AS type,
               a.up,
               a.down
        FROM agg a
        LEFT JOIN config_meta m ON m.profile_id = a.profile_id
        ORDER BY (a.up + a.down) DESC, a.profile_id ASC;
        """
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, start)
        sqlite3_bind_int64(stmt, 2, end)

        struct RawNode {
            let id: Int64
            let name: String
            let group: String
            let type: String
            let up: Int64
            let down: Int64
        }

        var rawRows: [RawNode] = []
        while true {
            let stepRC = sqlite3_step(stmt)
            if stepRC == SQLITE_ROW {
                let profileId = sqlite3_column_int64(stmt, 0)
                let name = Self.columnText(stmt, 1)
                let group = Self.columnText(stmt, 2)
                let type = Self.columnText(stmt, 3)
                let up = sqlite3_column_int64(stmt, 4)
                let down = sqlite3_column_int64(stmt, 5)
                rawRows.append(RawNode(id: profileId, name: name, group: group, type: type, up: up, down: down))
            } else if stepRC == SQLITE_DONE {
                break
            } else {
                throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
            }
        }

        var nameCounts: [String: Int] = [:]
        for r in rawRows {
            let key = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                nameCounts[key, default: 0] += 1
            }
        }

        let denom = Double(max(1, totalBytes))
        return rawRows.map { r in
            let trimmed = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName: String
            if trimmed.isEmpty {
                displayName = "节点 #\(r.id)"
            } else if (nameCounts[trimmed] ?? 0) > 1 {
                displayName = "\(trimmed) (#\(r.id))"
            } else {
                displayName = trimmed
            }
            let share = totalBytes > 0 ? Double(r.up + r.down) / denom : 0.0
            return NodeTrafficRow(
                profileId: r.id,
                name: trimmed.isEmpty ? displayName : trimmed,
                displayName: displayName,
                groupName: r.group,
                type: r.type,
                isDirect: false,
                upload: r.up,
                download: r.down,
                share: share
            )
        }
    }

    private func queryAppRanking(
        db: OpaquePointer,
        start: Int64,
        end: Int64,
        limit: Int?
    ) throws -> (rows: [AppTrafficRow], totals: TrafficTotals) {
        let sql = """
        WITH agg AS (
            SELECT process_name, COALESCE(SUM(up), 0) AS up, COALESCE(SUM(down), 0) AS down
            FROM (
                SELECT process_name, up, down FROM app_traffic_hour WHERE bucket_start >= ?1 AND bucket_start < ?2
                UNION ALL
                SELECT process_name, up, down FROM app_traffic_minute WHERE bucket_start >= ?1 AND bucket_start < ?2
            )
            GROUP BY process_name
        )
        SELECT a.process_name,
               COALESCE(m.last_path, '') AS last_path,
               a.up,
               a.down
        FROM agg a
        LEFT JOIN app_meta m ON m.process_name = a.process_name
        ORDER BY (a.up + a.down) DESC, a.process_name ASC;
        """
        let rowSQL: String
        if limit != nil {
            rowSQL = sql.replacingOccurrences(of: "ORDER BY (a.up + a.down) DESC, a.process_name ASC;",
                                              with: "ORDER BY (a.up + a.down) DESC, a.process_name ASC LIMIT ?3;")
        } else {
            rowSQL = sql
        }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, rowSQL, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, start)
        sqlite3_bind_int64(stmt, 2, end)
        if let limit {
            sqlite3_bind_int(stmt, 3, Int32(limit))
        }

        var raw: [(proc: String, path: String?, up: Int64, down: Int64)] = []

        while true {
            let stepRC = sqlite3_step(stmt)
            if stepRC == SQLITE_ROW {
                let proc = Self.columnText(stmt, 0)
                let path = Self.columnText(stmt, 1)
                let up = sqlite3_column_int64(stmt, 2)
                let down = sqlite3_column_int64(stmt, 3)
                raw.append((proc, path.isEmpty ? nil : path, up, down))
            } else if stepRC == SQLITE_DONE {
                break
            } else {
                throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
            }
        }

        let totals = try queryAppTotals(db: db, start: start, end: end)
        let denom = Double(max(1, totals.total))

        let rows = raw.map { item -> AppTrafficRow in
            let display = item.proc.isEmpty ? "未知进程" : item.proc
            let share = totals.total > 0 ? Double(max(0, item.up) + max(0, item.down)) / denom : 0.0
            return AppTrafficRow(
                processName: item.proc.isEmpty ? "<unknown>" : item.proc,
                displayName: display,
                lastPath: item.path,
                upload: item.up,
                download: item.down,
                share: share
            )
        }
        return (rows, totals)
    }

    /// Evaluates the proxy minute rate anchored on the latest valid recorded minute in `config_traffic_minute`.
    /// - If the latest valid minute is fresh (`<= freshnessWindowSeconds`): computes proxy bytes strictly for that
    ///   minute. If that minute only contains Direct records (or zero proxy bytes), returns `.zeroTraffic` for that
    ///   minute rather than reusing an earlier minute's non-zero proxy rate.
    /// - If the latest valid minute is expired (`> freshnessWindowSeconds`): returns `.historical` using the most
    ///   recent proxy minute (or `.unavailable` if no proxy minute record exists).
    private func queryProxyMinuteRateState(
        db: OpaquePointer,
        now: Date,
        freshnessWindowSeconds: TimeInterval
    ) throws -> ProxyMinuteRateState {
        let nowEpoch = now.timeIntervalSince1970
        let maxValidBucket = Int64(nowEpoch) + 60
        let latestValidBucket = try querySingleOptionalInt64(
            db: db,
            sql: "SELECT MAX(bucket_start) FROM config_traffic_minute WHERE bucket_start <= ?1;",
            bindInt64: maxValidBucket
        )

        guard let latestTs = latestValidBucket else {
            return .unavailable(reason: "尚无代理分钟级记录")
        }

        let directPred = Self.directProfilePredicateSQL(tableAlias: "c", metaAlias: "m")
        let ageOfLatest = nowEpoch - Double(latestTs)
        let isFresh = ageOfLatest >= -60.0 && ageOfLatest <= freshnessWindowSeconds

        if isFresh {
            let atLatestSql = """
            SELECT COALESCE(SUM(c.up), 0), COALESCE(SUM(c.down), 0)
            FROM config_traffic_minute c
            LEFT JOIN config_meta m ON m.profile_id = c.profile_id
            WHERE c.bucket_start = ?1
              AND NOT \(directPred);
            """
            var stmt: OpaquePointer?
            let rc = sqlite3_prepare_v2(db, atLatestSql, -1, &stmt, nil)
            guard rc == SQLITE_OK, let stmt else {
                throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, latestTs)

            let stepRC = sqlite3_step(stmt)
            guard stepRC == SQLITE_ROW else {
                throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
            }
            let up = sqlite3_column_int64(stmt, 0)
            let down = sqlite3_column_int64(stmt, 1)
            let latestDate = Date(timeIntervalSince1970: Double(latestTs))
            let rate = LatestMinuteProxyRate(bucketStart: latestDate, uploadBytes: up, downloadBytes: down)
            if rate.totalBytes == 0 {
                return .zeroTraffic(bucketStart: latestDate)
            }
            return .active(rate)
        }

        // Latest recorded minute is expired: look up the most recent valid proxy minute for historical context.
        let historicalProxySql = """
        SELECT c.bucket_start, COALESCE(SUM(c.up), 0), COALESCE(SUM(c.down), 0)
        FROM config_traffic_minute c
        LEFT JOIN config_meta m ON m.profile_id = c.profile_id
        WHERE c.bucket_start <= ?1
          AND NOT \(directPred)
        GROUP BY c.bucket_start
        ORDER BY c.bucket_start DESC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, historicalProxySql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, maxValidBucket)

        let stepRC = sqlite3_step(stmt)
        if stepRC == SQLITE_ROW {
            let proxyTs = sqlite3_column_int64(stmt, 0)
            let up = sqlite3_column_int64(stmt, 1)
            let down = sqlite3_column_int64(stmt, 2)
            let proxyDate = Date(timeIntervalSince1970: Double(proxyTs))
            let rate = LatestMinuteProxyRate(bucketStart: proxyDate, uploadBytes: up, downloadBytes: down)
            let age = max(0, nowEpoch - Double(proxyTs))
            return .historical(rate, ageSeconds: age)
        } else if stepRC == SQLITE_DONE {
            return .unavailable(reason: "尚无代理分钟级记录")
        } else {
            throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
    }

    private func fetchCoverage(db: OpaquePointer) throws -> DatabaseCoverage {
        let journal = try querySingleString(db: db, sql: "PRAGMA journal_mode;") ?? "unknown"
        let cfgMin = try queryTableBounds(db: db, table: "config_traffic_minute")
        let cfgHr = try queryTableBounds(db: db, table: "config_traffic_hour")
        let appMin = try queryTableBounds(db: db, table: "app_traffic_minute")
        let appHr = try queryTableBounds(db: db, table: "app_traffic_hour")

        let allMins = [cfgMin.minTS, cfgHr.minTS, appMin.minTS, appHr.minTS].compactMap { $0 }
        let allMaxs = [cfgMin.maxTS, cfgHr.maxTS, appMin.maxTS, appHr.maxTS].compactMap { $0 }

        return DatabaseCoverage(
            earliestTimestamp: allMins.min().map { Date(timeIntervalSince1970: Double($0)) },
            latestTimestamp: allMaxs.max().map { Date(timeIntervalSince1970: Double($0)) },
            minuteEarliest: cfgMin.minTS.map { Date(timeIntervalSince1970: Double($0)) },
            minuteLatest: cfgMin.maxTS.map { Date(timeIntervalSince1970: Double($0)) },
            hourEarliest: cfgHr.minTS.map { Date(timeIntervalSince1970: Double($0)) },
            hourLatest: cfgHr.maxTS.map { Date(timeIntervalSince1970: Double($0)) },
            configMinuteRows: cfgMin.count,
            configHourRows: cfgHr.count,
            appMinuteRows: appMin.count,
            appHourRows: appHr.count,
            journalMode: journal
        )
    }

    private func queryTableBounds(db: OpaquePointer, table: String) throws -> (count: Int, minTS: Int64?, maxTS: Int64?) {
        let sql = "SELECT COUNT(*), MIN(bucket_start), MAX(bucket_start) FROM \(table);"
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        let stepRC = sqlite3_step(stmt)
        guard stepRC == SQLITE_ROW else {
            throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
        let cnt = Int(sqlite3_column_int64(stmt, 0))
        let minTS: Int64? = sqlite3_column_type(stmt, 1) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 1)
        let maxTS: Int64? = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 2)
        return (cnt, minTS, maxTS)
    }

    private func querySingleString(db: OpaquePointer, sql: String) throws -> String? {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Self.columnText(stmt, 0)
        }
        return nil
    }

    private func querySingleOptionalInt64(db: OpaquePointer, sql: String, bindInt64: Int64? = nil) throws -> Int64? {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw RepositoryError.sqliteFailure(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        if let bindInt64 {
            sqlite3_bind_int64(stmt, 1, bindInt64)
        }
        let stepRC = sqlite3_step(stmt)
        guard stepRC == SQLITE_ROW else {
            if stepRC == SQLITE_DONE { return nil }
            throw RepositoryError.sqliteFailure(code: stepRC, message: String(cString: sqlite3_errmsg(db)))
        }
        if sqlite3_column_type(stmt, 0) == SQLITE_NULL { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }
}
