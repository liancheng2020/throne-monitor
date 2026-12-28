import XCTest
import SQLite3
import SystemConfiguration
import Darwin
@testable import ThroneMonitorCore

private final class MutableTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ initial: Date) {
        self.current = initial
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

final class ThroneMonitorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThroneMonitorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    @MainActor
    func testDemoIsIsolatedFromSystemAndSettings() async throws {
        let vm = MonitorViewModel.demo(calendar: makeUTC8Calendar())
        defer { vm.stop() }
        XCTAssertTrue(vm.isDemo)
        vm.applyDatabasePath("/never-read-this.db")
        vm.updateLaunchAtLogin(true)
        vm.settings.unitMode = .autoBinary
        XCTAssertEqual(vm.activeDatabasePath, ":memory:")
        XCTAssertFalse(vm.settings.launchAtLogin)
        XCTAssertEqual(vm.systemProxyStatus, .disabled)
        XCTAssertEqual(vm.throneStatus, .notRunning)
        XCTAssertEqual(vm.speedHistory.count, 60)
        XCTAssertTrue(vm.currentSpeed.activeInterfaces.isEmpty)
        await vm.runStatsPollCycle()
        let summary = try XCTUnwrap(vm.quickSummary)
        XCTAssertEqual(summary.sourcePath, ":memory:")
        XCTAssertGreaterThan(summary.today.total, 0)
        XCTAssertEqual(summary.todayTopApps.count, 5)
        XCTAssertTrue(summary.todayTopApps.allSatisfy { $0.lastPath == nil && $0.processName.hasPrefix("Demo ") })
        let next = MonitorViewModel.demo()
        defer { next.stop() }
        XCTAssertEqual(next.settings.unitMode, .autoDecimal)
    }

    func testDemoAggregationsCannotSwitchToFile() async throws {
        let cal = makeUTC8Calendar()
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 12, hour: 16, minute: 30)))
        let repo = ThroneStatsRepository(demoAt: now)
        let missing = tempDir.appendingPathComponent("never-created.db").path
        await repo.updateDatabasePath(missing)
        let summary = try await repo.fetchQuickSummary(now: now, calendar: cal)
        let window = TimeWindow.make(preset: .last7Days, now: now, calendar: cal)
        let report = try await repo.fetchAnalyticsReport(window: window, requestedGranularity: .day,
                                                        now: now, calendar: cal, databasePath: missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing))
        XCTAssertEqual(report.sourcePath, ":memory:")
        XCTAssertEqual(summary.last7Days, report.totals)
        XCTAssertEqual(report.nodes.count, 4)
        XCTAssertGreaterThan(report.directTotals.total, 0)
        XCTAssertEqual(report.nodes.reduce(Int64(0)) { $0 + $1.total }, report.totals.total)
        XCTAssertEqual(report.series.reduce(Int64(0)) { $0 + $1.total }, report.totals.total)
    }

    // MARK: - SQLite Test Fixture Helper

    private func createFixtureDB(named filename: String = "throne_stats.db", walMode: Bool = true, seedSQL: String = "") throws -> URL {
        let url = tempDir.appendingPathComponent(filename)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let walPragma = walMode ? "PRAGMA journal_mode=WAL;" : ""
        let schema = """
        \(walPragma)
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
        \(seedSQL)
        """
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, schema, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            XCTFail("Fixture seed SQL failed: \(msg)")
        }
        return url
    }

    private func makeCalendar(gmtOffsetSeconds: Int) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: gmtOffsetSeconds)!
        return cal
    }

    private func makeUTC8Calendar() -> Calendar {
        makeCalendar(gmtOffsetSeconds: 8 * 3600)
    }

    // MARK: - 1. Minute-to-Hour Archiving Boundary, Direct Exclusion & Dimension Isolation

    func testMinuteToHourArchiveBoundaryMergesWithoutDuplicationOrOmission() async throws {
        let seed = """
        INSERT INTO config_meta VALUES (1, 'proxy', 'Default', 'xrayvless', 'secret.example.com', 100, 200);
        INSERT INTO config_meta VALUES (2, 'proxy', 'Default', 'xrayvless', 'secret2.example.com', 100, 200);
        INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 100, 200);
        INSERT INTO app_meta VALUES ('Google Chrome', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', 100, 200);
        INSERT INTO app_meta VALUES ('codex', '/usr/local/bin/codex', 100, 200);

        INSERT INTO config_traffic_hour VALUES (1798099200, 1, 1000, 2000);
        INSERT INTO config_traffic_hour VALUES (1798102800, 1, 11581614, 382828912);
        INSERT INTO config_traffic_hour VALUES (1798102800, -101, 500, 700);
        INSERT INTO config_traffic_minute VALUES (1798106340, 1, 144543, 537357);
        INSERT INTO config_traffic_minute VALUES (1798106400, 2, 3000, 4000);
        INSERT INTO config_traffic_minute VALUES (1798106460, 2, 1000, 2000);

        INSERT INTO app_traffic_hour VALUES (1798102800, 'Google Chrome', 9000, 19000);
        INSERT INTO app_traffic_minute VALUES (1798106340, 'Google Chrome', 1000, 1000);
        INSERT INTO app_traffic_minute VALUES (1798106400, 'codex', 500, 1500);
        """
        let dbURL = try createFixtureDB(seedSQL: seed)
        let repo = ThroneStatsRepository(databasePath: dbURL.path)
        let cal = makeUTC8Calendar()

        let start = Date(timeIntervalSince1970: 1798099200)
        let end = Date(timeIntervalSince1970: 1798110000)
        let window = TimeWindow(
            preset: .custom,
            start: start,
            end: end,
            previousStart: start.addingTimeInterval(-3 * 3600),
            previousEnd: start,
            label: "Boundary",
            previousLabel: "Prev",
            recommendedGranularity: .hour
        )

        let report = try await repo.fetchAnalyticsReport(
            window: window,
            requestedGranularity: .minute,
            now: end,
            calendar: cal
        )

        XCTAssertEqual(report.effectiveGranularity, .hour)
        XCTAssertNotNil(report.granularityFallbackReason)
        XCTAssertNil(report.timezoneLimitationNote)

        let expectedProxyUp: Int64 = 1000 + 11581614 + 144543 + 3000 + 1000
        let expectedProxyDown: Int64 = 2000 + 382828912 + 537357 + 4000 + 2000
        XCTAssertEqual(report.totals.upload, expectedProxyUp)
        XCTAssertEqual(report.totals.download, expectedProxyDown)
        XCTAssertEqual(report.totals.total, expectedProxyUp + expectedProxyDown)
        XCTAssertEqual(report.directTotals, TrafficTotals(upload: 500, download: 700))

        XCTAssertEqual(report.series.count, 3)
        XCTAssertEqual(report.series[0].upload, 1000)
        XCTAssertEqual(report.series[1].upload, 11581614 + 144543)
        XCTAssertEqual(report.series[1].download, 382828912 + 537357)
        XCTAssertEqual(report.series[2].upload, 4000)
        XCTAssertEqual(report.series[2].download, 6000)
        XCTAssertEqual(report.series.reduce(0) { $0 + $1.upload }, expectedProxyUp)
        XCTAssertEqual(report.series.reduce(0) { $0 + $1.download }, expectedProxyDown)

        XCTAssertEqual(report.nodes.count, 2)
        let node1 = report.nodes.first { $0.profileId == 1 }
        let node2 = report.nodes.first { $0.profileId == 2 }
        XCTAssertNil(report.nodes.first { $0.profileId == -101 })
        XCTAssertEqual(node1?.displayName, "proxy (#1)")
        XCTAssertEqual(node2?.displayName, "proxy (#2)")
        XCTAssertEqual(report.nodes.reduce(0) { $0 + $1.total }, report.totals.total)
        XCTAssertEqual(report.nodes.reduce(0.0) { $0 + $1.share }, 1.0, accuracy: 1e-9)

        XCTAssertEqual(report.appDimensionTotals.upload, 10500)
        XCTAssertEqual(report.appDimensionTotals.download, 21500)
        XCTAssertEqual(report.apps.count, 2)
        XCTAssertEqual(report.apps[0].processName, "Google Chrome")
        XCTAssertEqual(report.apps[0].upload, 10000)
        XCTAssertEqual(report.apps[0].download, 20000)
    }

    // MARK: - 1B. Direct Exclusion & Explicit Protocol Type Regression (v0.1.1 P1-1)

    func testDirectRecordsExcludedAcrossTotalsSeriesNodesShareQuickSummaryAndMinuteRate() async throws {
        let cal = makeUTC8Calendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12, minute: 5))!
        let min1 = Int64(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12, minute: 3))!.timeIntervalSince1970)
        let min2 = Int64(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12, minute: 4))!.timeIntervalSince1970)
        let hrYesterday = Int64(cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10, minute: 0))!.timeIntervalSince1970)

        let seed = """
        INSERT INTO config_meta VALUES (1, 'Tokyo', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_meta VALUES (2, 'Direct-US', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_meta VALUES (3, 'Direct', 'Default', 'custom', '', 0, 0);
        INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 0, 0);
        INSERT INTO config_meta VALUES (900, 'BypassRule', '', 'direct', '', 0, 0);
        INSERT INTO config_meta VALUES (901, 'Direct', '', '', '', 0, 0);

        INSERT INTO config_traffic_hour VALUES (\(hrYesterday), 1, 1000, 2000);
        INSERT INTO config_traffic_hour VALUES (\(hrYesterday), -101, 5000, 6000);

        INSERT INTO config_traffic_minute VALUES (\(min1), 1, 300, 700);
        INSERT INTO config_traffic_minute VALUES (\(min1), 2, 200, 800);
        INSERT INTO config_traffic_minute VALUES (\(min1), 3, 100, 400);
        INSERT INTO config_traffic_minute VALUES (\(min1), -101, 9000, 9000);
        INSERT INTO config_traffic_minute VALUES (\(min1), 900, 4000, 4000);
        INSERT INTO config_traffic_minute VALUES (\(min1), 901, 1000, 1000);
        INSERT INTO config_traffic_minute VALUES (\(min2), -101, 7777, 8888);
        """
        let dbURL = try createFixtureDB(named: "direct_exclusion.db", seedSQL: seed)
        let repo = ThroneStatsRepository(databasePath: dbURL.path)

        let summary = try await repo.fetchQuickSummary(now: now, calendar: cal)
        // Today proxy = profile 1 (300/700) + profile 2 (200/800) + profile 3 (100/400, explicit type='custom') = 600/1900
        XCTAssertEqual(summary.today, TrafficTotals(upload: 600, download: 1900))
        XCTAssertEqual(summary.yesterday, TrafficTotals(upload: 1000, download: 2000))
        XCTAssertEqual(summary.last7Days, TrafficTotals(upload: 1600, download: 3900))

        // Latest recorded minute is min2 (12:04, Direct-only) -> MUST report zeroTraffic for min2, NOT reuse min1!
        XCTAssertEqual(summary.proxyMinuteRateState, .zeroTraffic(bucketStart: Date(timeIntervalSince1970: Double(min2))))
        XCTAssertNil(summary.latestMinuteRate)

        let win = TimeWindow.make(preset: .last7Days, now: now, calendar: cal)
        for gran in [ChartGranularity.hour, ChartGranularity.day] {
            let report = try await repo.fetchAnalyticsReport(window: win, requestedGranularity: gran, now: now, calendar: cal)
            XCTAssertEqual(report.totals, TrafficTotals(upload: 1600, download: 3900))
            XCTAssertEqual(report.directTotals, TrafficTotals(upload: 5000 + 9000 + 4000 + 1000 + 7777, download: 6000 + 9000 + 4000 + 1000 + 8888))
            XCTAssertEqual(report.series.reduce(0) { $0 + $1.upload }, 1600)
            XCTAssertEqual(report.series.reduce(0) { $0 + $1.download }, 3900)
            XCTAssertEqual(Set(report.nodes.map(\.profileId)), Set([1, 2, 3]))
            XCTAssertEqual(report.nodes.reduce(0.0) { $0 + $1.share }, 1.0, accuracy: 1e-9)
        }

        let fixed = try await repo.fetchFixedRangeTotals(startEpoch: win.startEpoch, endEpoch: win.endEpoch)
        XCTAssertEqual(fixed.proxy, TrafficTotals(upload: 1600, download: 3900))
        XCTAssertEqual(fixed.direct, TrafficTotals(upload: 26777, download: 28888))
    }

    func testHourSeriesUsesLocalCalendarHourBoundaries() async throws {
        let cal = makeCalendar(gmtOffsetSeconds: 5 * 3600 + 30 * 60)
        let localDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0))!
        let bucket = Int64(localDay.addingTimeInterval(30 * 60).timeIntervalSince1970)
        let dbURL = try createFixtureDB(seedSQL: """
            INSERT INTO config_meta VALUES (1, 'NodeIST', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 300, 400);
        """)
        let end = cal.date(byAdding: .day, value: 1, to: localDay)!
        let window = TimeWindow(
            preset: .custom,
            start: localDay,
            end: end,
            previousStart: cal.date(byAdding: .day, value: -1, to: localDay)!,
            previousEnd: localDay,
            label: "本地日",
            previousLabel: "前一日",
            recommendedGranularity: .hour
        )
        let report = try await ThroneStatsRepository(databasePath: dbURL.path)
            .fetchAnalyticsReport(window: window, requestedGranularity: .hour, now: end, calendar: cal)

        XCTAssertEqual(report.totals, TrafficTotals(upload: 300, download: 400))
        XCTAssertEqual(report.series.first?.timestamp, localDay)
        XCTAssertEqual(report.series.reduce(0) { $0 + $1.total }, report.totals.total)
    }

    func testSchemaColumnValidationRejectsIncompatibleDatabase() async throws {
        let dbURL = try createFixtureDB()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "ALTER TABLE config_meta RENAME COLUMN group_name TO renamed_group", nil, nil, nil), SQLITE_OK)

        let health = await ThroneStatsRepository(databasePath: dbURL.path).checkHealth()
        guard case .schemaInvalid(let detail) = health else {
            return XCTFail("Expected schemaInvalid, got \(health)")
        }
        XCTAssertTrue(detail.contains("config_meta.group_name"))
    }

    func testDirectClassificationMatchesUnicodeWhitespaceRule() async throws {
        let nbsp = "\u{00A0}"
        let dbURL = try createFixtureDB(seedSQL: """
            INSERT INTO config_meta VALUES (9, 'Node', 'Default', '\(nbsp)direct\(nbsp)', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (1798171200, 9, 300, 400);
        """)
        XCTAssertTrue(ThroneStatsRepository.isDirectProfile(profileId: 9, type: "\(nbsp)direct\(nbsp)", name: "Node"))

        let cal = makeUTC8Calendar()
        let now = Date(timeIntervalSince1970: 1798171200)
        let report = try await ThroneStatsRepository(databasePath: dbURL.path)
            .fetchAnalyticsReport(
                window: TimeWindow.make(preset: .today, now: now, calendar: cal),
                requestedGranularity: .minute,
                now: now,
                calendar: cal
            )
        XCTAssertEqual(report.totals, .zero)
        XCTAssertEqual(report.directTotals, TrafficTotals(upload: 300, download: 400))
    }

    func testDatabaseFingerprintChangesWhenReadPermissionChanges() throws {
        let dbURL = try createFixtureDB(named: "fingerprint-permissions.db", walMode: false)
        let before = try XCTUnwrap(DatabaseFileFingerprint.capture(for: dbURL.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: dbURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dbURL.path) }

        let after = try XCTUnwrap(DatabaseFileFingerprint.capture(for: dbURL.path))
        XCTAssertNotEqual(before, after)
    }

    func testDatabasePathWithURICharactersOpensReadOnly() async throws {
        let dbURL = try createFixtureDB(named: "stats#query?.db", walMode: false)
        let health = await ThroneStatsRepository(databasePath: dbURL.path).checkHealth()
        XCTAssertTrue(health.isConnected, "Expected database path with URI characters to open read-only: \(health)")
    }

    func testProxyNodeNamedDirectWithXrayVlessIsNotExcluded() async throws {
        // Regression test for v0.1.1 P1: name='Direct' with explicit protocol type='xrayvless' MUST remain PROXY.
        XCTAssertFalse(ThroneStatsRepository.isDirectProfile(profileId: 10, type: "xrayvless", name: "Direct"))
        XCTAssertFalse(ThroneStatsRepository.isDirectProfile(profileId: 11, type: "shadowsocks", name: "direct"))
        XCTAssertTrue(ThroneStatsRepository.isDirectProfile(profileId: -101, type: "direct", name: "Direct"))
        XCTAssertTrue(ThroneStatsRepository.isDirectProfile(profileId: -101, type: "xrayvless", name: "Anything"))
        XCTAssertTrue(ThroneStatsRepository.isDirectProfile(profileId: 50, type: "direct", name: "Bypass"))
        XCTAssertTrue(ThroneStatsRepository.isDirectProfile(profileId: 51, type: "", name: "Direct"))
        XCTAssertTrue(ThroneStatsRepository.isDirectProfile(profileId: 52, type: nil, name: " Direct "))
        XCTAssertFalse(ThroneStatsRepository.isDirectProfile(profileId: 53, type: nil, name: "Direct-US"))

        let cal = makeUTC8Calendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 16, minute: 10))!
        let hrBucket = Int64(cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 10, minute: 0))!.timeIntervalSince1970)
        let minBucket = Int64(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 16, minute: 9))!.timeIntervalSince1970)

        let seed = """
        INSERT INTO config_meta VALUES (1, 'Tokyo', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_meta VALUES (10, 'Direct', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 0, 0);
        INSERT INTO config_meta VALUES (51, 'Direct', '', '', '', 0, 0);

        INSERT INTO config_traffic_hour VALUES (\(hrBucket), 1, 1000, 2000);
        INSERT INTO config_traffic_hour VALUES (\(hrBucket), 10, 3000, 4000);
        INSERT INTO config_traffic_hour VALUES (\(hrBucket), -101, 500, 600);

        INSERT INTO config_traffic_minute VALUES (\(minBucket), 10, 600, 1200);
        INSERT INTO config_traffic_minute VALUES (\(minBucket), -101, 900, 900);
        INSERT INTO config_traffic_minute VALUES (\(minBucket), 51, 300, 300);
        """
        let dbURL = try createFixtureDB(named: "direct_named_xrayvless.db", seedSQL: seed)
        let repo = ThroneStatsRepository(databasePath: dbURL.path)

        // 1) Independent profile classification audit
        let classifications = try await repo.fetchProfileClassifications()
        let map = Dictionary(uniqueKeysWithValues: classifications.map { ($0.profileId, $0.classification) })
        XCTAssertEqual(map[-101], .direct)
        XCTAssertEqual(map[51], .direct)
        XCTAssertEqual(map[1], .proxy)
        XCTAssertEqual(map[10], .proxy)

        // 2) Quick summary & minute rate include profile 10 (name='Direct', type='xrayvless') and exclude -101 & 51
        let summary = try await repo.fetchQuickSummary(now: now, calendar: cal)
        XCTAssertEqual(summary.today, TrafficTotals(upload: 600, download: 1200))
        XCTAssertEqual(summary.last7Days, TrafficTotals(upload: 4600, download: 7200))
        if case .active(let rate) = summary.proxyMinuteRateState {
            XCTAssertEqual(rate.bucketStart, Date(timeIntervalSince1970: Double(minBucket)))
            XCTAssertEqual(rate.uploadBytes, 600)
            XCTAssertEqual(rate.downloadBytes, 1200)
        } else {
            XCTFail("Expected .active rate from xrayvless profile named Direct, got \(summary.proxyMinuteRateState)")
        }

        // 3) Analytics totals, series (minute, hour, day), node ranking, and share all include profile 10
        let todayWin = TimeWindow.make(preset: .today, now: now, calendar: cal)
        let todayReport = try await repo.fetchAnalyticsReport(window: todayWin, requestedGranularity: .minute, now: now, calendar: cal)
        XCTAssertEqual(todayReport.totals, TrafficTotals(upload: 600, download: 1200))
        XCTAssertEqual(todayReport.directTotals, TrafficTotals(upload: 1200, download: 1200))
        XCTAssertEqual(todayReport.series.reduce(0) { $0 + $1.upload }, 600)
        XCTAssertEqual(todayReport.series.reduce(0) { $0 + $1.download }, 1200)
        XCTAssertEqual(todayReport.nodes.map(\.profileId), [10])
        XCTAssertEqual(todayReport.nodes.first?.share ?? 0, 1.0, accuracy: 1e-9)

        let sevenDayWin = TimeWindow.make(preset: .last7Days, now: now, calendar: cal)
        for gran in [ChartGranularity.hour, ChartGranularity.day] {
            let rep = try await repo.fetchAnalyticsReport(window: sevenDayWin, requestedGranularity: gran, now: now, calendar: cal)
            XCTAssertEqual(rep.totals, TrafficTotals(upload: 4600, download: 7200))
            XCTAssertEqual(rep.directTotals, TrafficTotals(upload: 1700, download: 1800))
            XCTAssertEqual(rep.series.reduce(0) { $0 + $1.upload }, 4600)
            XCTAssertEqual(rep.series.reduce(0) { $0 + $1.download }, 7200)
            XCTAssertEqual(Set(rep.nodes.map(\.profileId)), Set([1, 10]))
            XCTAssertEqual(rep.nodes.first?.profileId, 10)
            XCTAssertEqual(rep.nodes.reduce(0.0) { $0 + $1.share }, 1.0, accuracy: 1e-9)
        }
    }

    // MARK: - 2. Cross-Day & Cross-Month Boundaries

    func testCrossDayAndCrossMonthWindowAndQueries() async throws {
        let cal = makeUTC8Calendar()
        let dec31LastMin = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59))!
        let jan01FirstMin = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 0))!
        let tsDec31 = Int64(dec31LastMin.timeIntervalSince1970)
        let tsJan01 = Int64(jan01FirstMin.timeIntervalSince1970)
        XCTAssertEqual(tsJan01 - tsDec31, 60)

        let seed = """
        INSERT INTO config_meta VALUES (1, 'NodeA', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_traffic_minute VALUES (\(tsDec31), 1, 111, 222);
        INSERT INTO config_traffic_minute VALUES (\(tsJan01), 1, 333, 444);
        """
        let dbURL = try createFixtureDB(seedSQL: seed)
        let repo = ThroneStatsRepository(databasePath: dbURL.path)

        let nowJan01 = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 10, minute: 0))!
        let summary = try await repo.fetchQuickSummary(now: nowJan01, calendar: cal)

        XCTAssertEqual(summary.today, TrafficTotals(upload: 333, download: 444))
        XCTAssertEqual(summary.yesterday, TrafficTotals(upload: 111, download: 222))
        XCTAssertEqual(summary.thisMonth, TrafficTotals(upload: 333, download: 444))
        XCTAssertEqual(summary.last7Days, TrafficTotals(upload: 444, download: 666))

        let march2024 = cal.date(from: DateComponents(year: 2024, month: 3, day: 15, hour: 12))!
        let monthWin = TimeWindow.make(preset: .thisMonth, now: march2024, calendar: cal)
        let prevDays = cal.dateComponents([.day], from: monthWin.previousStart, to: monthWin.previousEnd).day
        XCTAssertEqual(prevDays, 29)
    }

    // MARK: - 2B. Non-Whole-Hour Timezone Day Aggregation & Archived Hour Limitation (P2-5)

    func testNonWholeHourTimezoneUTCPlus530DayAggregationMatchesTotalsWithoutOmission() async throws {
        let calIST = makeCalendar(gmtOffsetSeconds: 5 * 3600 + 30 * 60)
        let dec25Late = calIST.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 23, minute: 55))!
        let dec26Early1 = calIST.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0, minute: 5))!
        let dec26Early2 = calIST.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0, minute: 25))!
        let dec26Noon = calIST.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12, minute: 0))!

        let tsDec25Late = Int64(dec25Late.timeIntervalSince1970)
        let tsDec26Early1 = Int64(dec26Early1.timeIntervalSince1970)
        let tsDec26Early2 = Int64(dec26Early2.timeIntervalSince1970)

        let seedMinOnly = """
        INSERT INTO config_meta VALUES (1, 'NodeIST', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_traffic_minute VALUES (\(tsDec25Late), 1, 100, 200);
        INSERT INTO config_traffic_minute VALUES (\(tsDec26Early1), 1, 300, 400);
        INSERT INTO config_traffic_minute VALUES (\(tsDec26Early2), 1, 500, 600);
        """
        let dbURL = try createFixtureDB(named: "ist_minutes.db", seedSQL: seedMinOnly)
        let repo = ThroneStatsRepository(databasePath: dbURL.path)

        let todayWin = TimeWindow.make(preset: .today, now: dec26Noon, calendar: calIST)
        let todayReport = try await repo.fetchAnalyticsReport(window: todayWin, requestedGranularity: .day, now: dec26Noon, calendar: calIST)
        XCTAssertEqual(todayReport.totals, TrafficTotals(upload: 800, download: 1000))
        XCTAssertEqual(todayReport.series.count, 1)
        XCTAssertEqual(todayReport.series[0].upload, 800)
        XCTAssertEqual(todayReport.series[0].download, 1000)
        XCTAssertNil(todayReport.timezoneLimitationNote)

        let twoDayWin = TimeWindow.make(
            preset: .custom,
            now: dec26Noon,
            customStart: dec25Late,
            customEnd: dec26Noon,
            calendar: calIST
        )
        let twoDayReport = try await repo.fetchAnalyticsReport(window: twoDayWin, requestedGranularity: .day, now: dec26Noon, calendar: calIST)
        XCTAssertEqual(twoDayReport.totals, TrafficTotals(upload: 900, download: 1200))
        XCTAssertEqual(twoDayReport.series.count, 2)
        XCTAssertEqual(twoDayReport.series[0].upload, 100)
        XCTAssertEqual(twoDayReport.series[0].download, 200)
        XCTAssertEqual(twoDayReport.series[1].upload, 800)
        XCTAssertEqual(twoDayReport.series[1].download, 1000)
        XCTAssertEqual(twoDayReport.series.reduce(0) { $0 + $1.upload }, twoDayReport.totals.upload)
        XCTAssertEqual(twoDayReport.series.reduce(0) { $0 + $1.download }, twoDayReport.totals.download)

        let dec25StartIST = calIST.startOfDay(for: dec25Late)
        let straddlingHourUTC = Int64(dec25StartIST.timeIntervalSince1970) - 1800
        let inRangeHourUTC = straddlingHourUTC + 3600
        let seedWithHour = """
        INSERT INTO config_meta VALUES (1, 'NodeIST', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO config_traffic_hour VALUES (\(straddlingHourUTC), 1, 700, 800);
        INSERT INTO config_traffic_hour VALUES (\(inRangeHourUTC), 1, 1000, 2000);
        INSERT INTO config_traffic_minute VALUES (\(tsDec26Early1), 1, 300, 400);
        """
        let dbHourURL = try createFixtureDB(named: "ist_hours.db", seedSQL: seedWithHour)
        let hourRepo = ThroneStatsRepository(databasePath: dbHourURL.path)
        let hrReport = try await hourRepo.fetchAnalyticsReport(window: twoDayWin, requestedGranularity: .day, now: dec26Noon, calendar: calIST)
        XCTAssertEqual(hrReport.totals, TrafficTotals(upload: 1300, download: 2400))
        XCTAssertEqual(hrReport.series.reduce(0) { $0 + $1.upload }, hrReport.totals.upload)
        XCTAssertEqual(hrReport.series.reduce(0) { $0 + $1.download }, hrReport.totals.download)
        XCTAssertNotNil(hrReport.timezoneLimitationNote)
        XCTAssertTrue(hrReport.timezoneLimitationNote?.contains("UTC+05:30") == true)
    }

    // MARK: - 3. Empty Data & Error / Recovery Handling

    func testEmptyDatabaseAndEmptyRange() async throws {
        let dbURL = try createFixtureDB(seedSQL: "")
        let repo = ThroneStatsRepository(databasePath: dbURL.path)
        let health = await repo.checkHealth()
        guard case .connected(let cov) = health else {
            XCTFail("Expected connected health, got \(health)")
            return
        }
        XCTAssertTrue(cov.isEmpty)

        let summary = try await repo.fetchQuickSummary()
        XCTAssertEqual(summary.today, .zero)
        XCTAssertEqual(summary.thisMonth, .zero)
        XCTAssertTrue(summary.todayTopApps.isEmpty)
        XCTAssertNil(summary.latestMinuteRate)
        if case .unavailable = summary.proxyMinuteRateState {} else {
            XCTFail("Expected .unavailable on empty DB, got \(summary.proxyMinuteRateState)")
        }

        let win = TimeWindow.make(preset: .today)
        let report = try await repo.fetchAnalyticsReport(window: win, requestedGranularity: .minute)
        XCTAssertEqual(report.totals, .zero)
        XCTAssertTrue(report.series.isEmpty)
        XCTAssertNil(report.totalDeltaRatio)
    }

    func testMissingPermissionInvalidSchemaCorruptAndRecovery() async throws {
        let missingPath = tempDir.appendingPathComponent("does_not_exist.db").path
        let repo = ThroneStatsRepository(databasePath: missingPath)
        if case .missingFile = await repo.checkHealth() {} else {
            XCTFail("Expected missingFile")
        }

        let corruptURL = tempDir.appendingPathComponent("corrupt.db")
        try Data("not a sqlite database".utf8).write(to: corruptURL)
        await repo.updateDatabasePath(corruptURL.path)
        if case .unavailable = await repo.checkHealth() {} else {
            XCTFail("Expected unavailable for corrupt file")
        }

        let badSchemaURL = tempDir.appendingPathComponent("bad_schema.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(badSchemaURL.path, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE foo (id INTEGER);", nil, nil, nil)
        sqlite3_close(db)
        await repo.updateDatabasePath(badSchemaURL.path)
        if case .schemaInvalid = await repo.checkHealth() {} else {
            XCTFail("Expected schemaInvalid")
        }

        if geteuid() != 0 {
            let lockedURL = try createFixtureDB(named: "locked.db")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedURL.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockedURL.path) }
            await repo.updateDatabasePath(lockedURL.path)
            if case .permissionDenied = await repo.checkHealth() {} else {
                XCTFail("Expected permissionDenied")
            }
        }

        let validURL = try createFixtureDB(named: "valid.db", seedSQL: "INSERT INTO config_traffic_minute VALUES (1798200000, 1, 10, 20);")
        await repo.updateDatabasePath(validURL.path)
        let recovered = await repo.checkHealth()
        XCTAssertTrue(recovered.isConnected)
    }

    // MARK: - 3B. Minute Rate Freshness & Latest-Recorded-Minute Anchor (v0.1.1 P2-2)

    func testProxyMinuteRateFreshnessStates() async throws {
        let cal = makeUTC8Calendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15, minute: 0, second: 0))!
        let nowTs = Int64(now.timeIntervalSince1970)
        let freshPrevTs = nowTs - 120 // 2 mins ago (fresh <= 180s)
        let freshTs = nowTs - 60      // 1 min ago (fresh <= 180s)
        let expiredTs = nowTs - 600   // 10 mins ago (expired > 180s)

        // 1) Active fresh proxy bucket
        let activeDB = try createFixtureDB(named: "rate_active.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'Node1', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(freshTs), 1, 6000, 12000);
        """)
        let activeSummary = try await ThroneStatsRepository(databasePath: activeDB.path).fetchQuickSummary(now: now, calendar: cal)
        if case .active(let rate) = activeSummary.proxyMinuteRateState {
            XCTAssertEqual(rate.uploadBytes, 6000)
            XCTAssertEqual(rate.downloadBytes, 12000)
            XCTAssertEqual(activeSummary.latestMinuteRate, rate)
        } else {
            XCTFail("Expected .active, got \(activeSummary.proxyMinuteRateState)")
        }

        // 2) Fresh explicit zero proxy bucket
        let zeroDB = try createFixtureDB(named: "rate_zero.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'Node1', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(freshTs), 1, 0, 0);
        """)
        let zeroSummary = try await ThroneStatsRepository(databasePath: zeroDB.path).fetchQuickSummary(now: now, calendar: cal)
        XCTAssertEqual(zeroSummary.proxyMinuteRateState, .zeroTraffic(bucketStart: Date(timeIntervalSince1970: Double(freshTs))))
        XCTAssertNil(zeroSummary.latestMinuteRate)

        // 3) CRITICAL v0.1.1 P2-2: Fresh previous minute has non-zero proxy traffic, latest minute has ONLY Direct traffic
        // -> MUST report .zeroTraffic for latest minute, NEVER reuse previous minute's non-zero proxy rate!
        let freshPrevProxyLatestDirectDB = try createFixtureDB(named: "rate_fresh_prev_proxy_latest_direct.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'Node1', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(freshPrevTs), 1, 9000, 18000);
            INSERT INTO config_traffic_minute VALUES (\(freshTs), -101, 4000, 8000);
        """)
        let latestDirectSummary = try await ThroneStatsRepository(databasePath: freshPrevProxyLatestDirectDB.path).fetchQuickSummary(now: now, calendar: cal)
        XCTAssertEqual(latestDirectSummary.proxyMinuteRateState, .zeroTraffic(bucketStart: Date(timeIntervalSince1970: Double(freshTs))))
        XCTAssertNil(latestDirectSummary.latestMinuteRate)

        // 4) Expired proxy bucket + fresh Direct-only bucket -> .zeroTraffic for latest minute
        let directOnlyFreshDB = try createFixtureDB(named: "rate_direct_fresh.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'Node1', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(expiredTs), 1, 5000, 9000);
            INSERT INTO config_traffic_minute VALUES (\(freshTs), -101, 4000, 8000);
        """)
        let directOnlySummary = try await ThroneStatsRepository(databasePath: directOnlyFreshDB.path).fetchQuickSummary(now: now, calendar: cal)
        XCTAssertEqual(directOnlySummary.proxyMinuteRateState, .zeroTraffic(bucketStart: Date(timeIntervalSince1970: Double(freshTs))))
        XCTAssertNil(directOnlySummary.latestMinuteRate)

        // 5) Expired proxy bucket with no fresh DB writes -> .historical, latestMinuteRate == nil
        let expiredDB = try createFixtureDB(named: "rate_expired.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'Node1', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(expiredTs), 1, 5000, 9000);
        """)
        let expiredSummary = try await ThroneStatsRepository(databasePath: expiredDB.path).fetchQuickSummary(now: now, calendar: cal)
        if case .historical(let rate, let age) = expiredSummary.proxyMinuteRateState {
            XCTAssertEqual(rate.uploadBytes, 5000)
            XCTAssertEqual(rate.downloadBytes, 9000)
            XCTAssertEqual(age, 600, accuracy: 0.5)
            XCTAssertNil(expiredSummary.latestMinuteRate)
        } else {
            XCTFail("Expected .historical, got \(expiredSummary.proxyMinuteRateState)")
        }

        // 6) Only expired Direct rows (no proxy minute records ever) -> .unavailable
        let expiredDirectOnlyDB = try createFixtureDB(named: "rate_expired_direct_only.db", seedSQL: """
            INSERT INTO config_meta VALUES (-101, 'Direct', '', 'direct', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(expiredTs), -101, 5000, 9000);
        """)
        let expiredDirectSummary = try await ThroneStatsRepository(databasePath: expiredDirectOnlyDB.path).fetchQuickSummary(now: now, calendar: cal)
        if case .unavailable = expiredDirectSummary.proxyMinuteRateState {} else {
            XCTFail("Expected .unavailable when only expired Direct rows exist, got \(expiredDirectSummary.proxyMinuteRateState)")
        }
    }

    // MARK: - 3C. Reconciliation Window Planner (v0.1.1 P2-3)

    func testReconciliationWindowPlannerDynamicFixedCustomAndEmpty() async throws {
        let cal = makeUTC8Calendar()
        let fixed = ReconciliationWindowPlanner.fixedRegressionWindows(calendar: cal)
        XCTAssertEqual(fixed.count, 5)
        XCTAssertTrue(fixed.allSatisfy { $0.origin == "fixed" && $0.startEpoch < $0.endEpoch })

        // Empty coverage produces 0 dynamic windows (prevents fake pass on empty DB)
        let emptyCov = DatabaseCoverage(
            earliestTimestamp: nil, latestTimestamp: nil,
            minuteEarliest: nil, minuteLatest: nil,
            hourEarliest: nil, hourLatest: nil,
            configMinuteRows: 0, configHourRows: 0,
            appMinuteRows: 0, appHourRows: 0, journalMode: "wal"
        )
        XCTAssertTrue(ReconciliationWindowPlanner.dynamicWindows(from: emptyCov, calendar: cal).isEmpty)

        // Static synthetic coverage (historical dates) derives dynamic windows covering full span & boundary
        let oct10 = cal.date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 10))!
        let oct11 = cal.date(from: DateComponents(year: 2026, month: 10, day: 11, hour: 9))!
        let dec26Now = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 18))!
        let syntheticCov = DatabaseCoverage(
            earliestTimestamp: oct10, latestTimestamp: oct11,
            minuteEarliest: oct10, minuteLatest: oct11,
            hourEarliest: oct10, hourLatest: oct10,
            configMinuteRows: 3, configHourRows: 5,
            appMinuteRows: 2, appHourRows: 1, journalMode: "wal"
        )
        let dynStatic = ReconciliationWindowPlanner.dynamicWindows(from: syntheticCov, now: dec26Now, calendar: cal)
        XCTAssertFalse(dynStatic.isEmpty)
        XCTAssertTrue(dynStatic.allSatisfy { $0.origin == "dynamic" && $0.startEpoch < $0.endEpoch })
        XCTAssertTrue(dynStatic.contains { $0.name == "dynamic_full_coverage" })

        // Live DB coverage derives frozen completed historical windows ending at startOfDay(now)
        let liveCov = DatabaseCoverage(
            earliestTimestamp: cal.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 23))!,
            latestTimestamp: dec26Now.addingTimeInterval(-30),
            minuteEarliest: cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 18))!,
            minuteLatest: dec26Now.addingTimeInterval(-30),
            hourEarliest: cal.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 23))!,
            hourLatest: cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 17))!,
            configMinuteRows: 1000, configHourRows: 800,
            appMinuteRows: 10000, appHourRows: 9000, journalMode: "wal"
        )
        let dynLive = ReconciliationWindowPlanner.dynamicWindows(from: liveCov, now: dec26Now, calendar: cal)
        let startOfDec26 = cal.startOfDay(for: dec26Now)
        XCTAssertGreaterThanOrEqual(dynLive.count, 3)
        XCTAssertTrue(dynLive.allSatisfy { $0.end <= startOfDec26 })

        // Custom date parsing
        XCTAssertNotNil(ReconciliationWindowPlanner.parseDate("2026-12-19", calendar: cal))
        XCTAssertNotNil(ReconciliationWindowPlanner.parseDate("2026-12-19 08:30:00", calendar: cal))
        XCTAssertNotNil(ReconciliationWindowPlanner.parseDate("1798200000", calendar: cal))
        XCTAssertNil(ReconciliationWindowPlanner.parseDate("not-a-date", calendar: cal))
    }

    // MARK: - 4. Unit Formatting & Conversions (P2-6: 1024 KiB/MiB/GiB vs 1000 KB/MB/GB)

    func testUnitFormattingAndConversions() {
        XCTAssertEqual(TrafficFormatter.formatBytes(1000), "1.00 KB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1_000_000), "1.00 MB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1_000_000_000), "1.00 GB")
        XCTAssertEqual(TrafficFormatter.formatSpeed(1500), "1.50 KB/s")
        XCTAssertEqual(TrafficFormatter.formatBytes(0, mode: .autoBinary), "0 B")
        XCTAssertEqual(TrafficFormatter.formatBytes(-50, mode: .autoBinary), "0 B")
        XCTAssertEqual(TrafficFormatter.formatBytes(1024, mode: .autoBinary), "1.00 KiB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1024 * 1024, mode: .autoBinary), "1.00 MiB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1024 * 1024 * 1024, mode: .autoBinary, compact: true), "1.0GiB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1024 * 1024, mode: .megabytes), "1.00 MiB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1024 * 1024 * 1024, mode: .gigabytes), "1.000 GiB")

        XCTAssertEqual(TrafficFormatter.formatBytes(1000, mode: .autoDecimal), "1.00 KB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1000 * 1000, mode: .autoDecimal), "1.00 MB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1000 * 1000 * 1000, mode: .autoDecimal, compact: true), "1.0GB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1000 * 1000, mode: .decimalMegabytes), "1.00 MB")
        XCTAssertEqual(TrafficFormatter.formatBytes(1000 * 1000 * 1000, mode: .decimalGigabytes), "1.000 GB")

        XCTAssertEqual(TrafficFormatter.formatSpeed(0, mode: .autoBinary), "0 B/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(Double.nan, mode: .autoBinary), "0 B/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(1536, mode: .autoBinary), "1.50 KiB/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(1536, mode: .autoBinary, compact: true), "1.5KiB/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(1536, mode: .megabytes), "1.50 KiB/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(2_000_000, mode: .autoDecimal), "2.00 MB/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(2_000_000, mode: .autoDecimal, compact: true), "2.0MB/s")
        XCTAssertEqual(TrafficFormatter.formatSpeed(2_000_000, mode: .decimalMegabytes), "2.00 MB/s")

        XCTAssertTrue(ByteUnitMode.autoBinary.displayName.contains("KiB/MiB/GiB"))
        XCTAssertTrue(ByteUnitMode.autoDecimal.displayName.contains("KB/MB/GB"))
        XCTAssertTrue(ByteUnitMode.megabytes.displayName.contains("MiB"))
        XCTAssertTrue(ByteUnitMode.gigabytes.displayName.contains("GiB"))

        XCTAssertEqual(TrafficFormatter.formatPercentage(0.0004), "<0.1%")
        XCTAssertEqual(TrafficFormatter.formatPercentage(0.256), "25.6%")
        XCTAssertEqual(TrafficFormatter.formatDelta(nil), "无上期对比")
        XCTAssertEqual(TrafficFormatter.formatDelta(0.125), "+12.5%")
        XCTAssertEqual(TrafficFormatter.formatDelta(-0.5), "-50.0%")
        XCTAssertEqual(TrafficFormatter.formatDelta(12.0), "+>999%")
    }

    // MARK: - 5. Network Speed Delta Calculator & Interface Filtering

    func testNetworkSpeedCalculatorHandlesDeltaResetWakeAndSwitch() {
        var calc = NetworkCounterDeltaCalculator(maxValidGapSeconds: 10.0)
        let t0 = Date(timeIntervalSince1970: 1_000_000)

        let s0 = calc.ingest(snapshots: [InterfaceCounterSnapshot(name: "en0", rxBytes: 10_000, txBytes: 5_000)], at: t0)
        XCTAssertEqual(s0.downloadBytesPerSec, 0)
        XCTAssertEqual(s0.uploadBytesPerSec, 0)

        let s1 = calc.ingest(snapshots: [InterfaceCounterSnapshot(name: "en0", rxBytes: 20_000, txBytes: 7_500)], at: t0.addingTimeInterval(1.0))
        XCTAssertEqual(s1.downloadBytesPerSec, 10_000, accuracy: 0.01)
        XCTAssertEqual(s1.uploadBytesPerSec, 2_500, accuracy: 0.01)

        let s2 = calc.ingest(snapshots: [InterfaceCounterSnapshot(name: "en0", rxBytes: 1_000, txBytes: 500)], at: t0.addingTimeInterval(2.0))
        XCTAssertEqual(s2.downloadBytesPerSec, 0)
        XCTAssertEqual(s2.uploadBytesPerSec, 0)

        let s3 = calc.ingest(
            snapshots: [
                InterfaceCounterSnapshot(name: "en0", rxBytes: 3_000, txBytes: 1_500),
                InterfaceCounterSnapshot(name: "en5", rxBytes: 999_999, txBytes: 888_888)
            ],
            at: t0.addingTimeInterval(3.0)
        )
        XCTAssertEqual(s3.downloadBytesPerSec, 2_000, accuracy: 0.01)
        XCTAssertEqual(s3.uploadBytesPerSec, 1_000, accuracy: 0.01)

        let s4 = calc.ingest(
            snapshots: [InterfaceCounterSnapshot(name: "en0", rxBytes: 500_000, txBytes: 500_000)],
            at: t0.addingTimeInterval(60.0)
        )
        XCTAssertEqual(s4.downloadBytesPerSec, 0)
        XCTAssertEqual(s4.uploadBytesPerSec, 0)
    }

    func testInterfaceFilterExcludesLoopbackAndVirtuals() {
        let upRunning = Int32(IFF_UP | IFF_RUNNING)
        XCTAssertTrue(NetworkInterfaceFilter.shouldInclude(interfaceName: "en0", flags: upRunning))
        XCTAssertTrue(NetworkInterfaceFilter.shouldInclude(interfaceName: "en5", flags: upRunning))
        XCTAssertFalse(NetworkInterfaceFilter.shouldInclude(interfaceName: "lo0", flags: upRunning | Int32(IFF_LOOPBACK)))
        XCTAssertFalse(NetworkInterfaceFilter.shouldInclude(interfaceName: "utun0", flags: upRunning))
        XCTAssertFalse(NetworkInterfaceFilter.shouldInclude(interfaceName: "awdl0", flags: upRunning))
        XCTAssertFalse(NetworkInterfaceFilter.shouldInclude(interfaceName: "bridge0", flags: upRunning))
        XCTAssertFalse(NetworkInterfaceFilter.shouldInclude(interfaceName: "en0", flags: Int32(IFF_UP)))
    }

    // MARK: - 6. Settings Persistence & System Proxy Parsing

    @MainActor
    func testSettingsPersistenceRoundTrip() {
        let suiteName = "com.thronemonitor.tests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let first = AppSettings(defaults: suite)
        XCTAssertFalse(first.launchAtLogin)
        XCTAssertTrue(first.showTodayUsageInMenuBar)
        XCTAssertFalse(first.compactMenuBar)
        XCTAssertEqual(first.speedRefreshInterval, 1.0)
        XCTAssertEqual(first.statsRefreshInterval, 30.0)
        XCTAssertEqual(first.unitMode, .autoDecimal)
        first.unitMode = .autoBinary
        XCTAssertEqual(AppSettings(defaults: suite).unitMode, .autoBinary)

        first.showTodayUsageInMenuBar = false
        first.compactMenuBar = true
        first.speedRefreshInterval = 2.0
        first.statsRefreshInterval = 60.0
        first.unitMode = .gigabytes
        first.databasePath = "/tmp/custom_throne.db"

        let reloaded = AppSettings(defaults: suite)
        XCTAssertFalse(reloaded.showTodayUsageInMenuBar)
        XCTAssertTrue(reloaded.compactMenuBar)
        XCTAssertEqual(reloaded.speedRefreshInterval, 2.0)
        XCTAssertEqual(reloaded.statsRefreshInterval, 60.0)
        XCTAssertEqual(reloaded.unitMode, .gigabytes)
        XCTAssertEqual(reloaded.databasePath, "/tmp/custom_throne.db")
    }

    func testSystemProxyParser() {
        let raw: [String: Any] = [
            kSCPropNetProxiesHTTPEnable as String: 1,
            kSCPropNetProxiesHTTPProxy as String: "127.0.0.1",
            kSCPropNetProxiesHTTPPort as String: 2080,
            kSCPropNetProxiesSOCKSEnable as String: 1,
            kSCPropNetProxiesSOCKSProxy as String: "127.0.0.1",
            kSCPropNetProxiesSOCKSPort as String: 2080
        ]
        let status = SystemProxyReader.parse(raw)
        XCTAssertTrue(status.isAnyEnabled)
        XCTAssertTrue(status.httpEnabled)
        XCTAssertFalse(status.httpsEnabled)
        XCTAssertTrue(status.socksEnabled)
        XCTAssertEqual(status.endpointSummary, "HTTP 127.0.0.1:2080 · SOCKS 127.0.0.1:2080")
    }

    // MARK: - 7. ViewModel Menu Bar Label & App Filtering/Sorting

    @MainActor
    func testMenuBarLabelModesAndFiltering() async throws {
        let suiteName = "com.thronemonitor.vmtests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let now = Date()
        let todayStart = Calendar.current.startOfDay(for: now)
        let bucket = Int64(todayStart.timeIntervalSince1970) + 600
        let seed = """
        INSERT INTO config_meta VALUES (1, 'NodeA', 'Default', 'xrayvless', '', 0, 0);
        INSERT INTO app_meta VALUES ('Google Chrome', '/Applications/Google Chrome.app', 0, 0);
        INSERT INTO app_meta VALUES ('codex', '/usr/local/bin/codex', 0, 0);
        INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 1048576, 2097152);
        INSERT INTO app_traffic_minute VALUES (\(bucket), 'Google Chrome', 200, 5000);
        INSERT INTO app_traffic_minute VALUES (\(bucket), 'codex', 3000, 1000);
        """
        let dbURL = try createFixtureDB(named: "vm_test.db", seedSQL: seed)
        let settings = AppSettings(defaults: suite)
        settings.databasePath = dbURL.path
        let repo = ThroneStatsRepository(databasePath: dbURL.path)
        let vm = MonitorViewModel(settings: settings, repository: repo)

        XCTAssertTrue(vm.menuBarLabelText.contains("今日 --"))

        vm.selectPreset(.today)
        try await Task.sleep(nanoseconds: 250_000_000)

        XCTAssertTrue(vm.databaseHealth.isConnected)
        XCTAssertTrue(vm.menuBarLabelText.contains("今日 3.15 MB"))

        settings.compactMenuBar = true
        settings.unitMode = .autoBinary
        XCTAssertTrue(vm.menuBarLabelText.contains("· 3.0MiB"))

        settings.unitMode = .autoDecimal
        XCTAssertTrue(vm.menuBarLabelText.contains("· 3.1MB"))

        settings.showTodayUsageInMenuBar = false
        XCTAssertFalse(vm.menuBarLabelText.contains("3.1MB"))

        vm.appSortOrder = .totalDesc
        XCTAssertEqual(vm.filteredApps.map(\.processName), ["Google Chrome", "codex"])

        vm.appSortOrder = .uploadDesc
        XCTAssertEqual(vm.filteredApps.map(\.processName), ["codex", "Google Chrome"])

        vm.appSortOrder = .nameAsc
        XCTAssertEqual(vm.filteredApps.map(\.processName), ["codex", "Google Chrome"])

        vm.appSearchQuery = "chrome"
        XCTAssertEqual(vm.filteredApps.map(\.processName), ["Google Chrome"])
        vm.stop()
    }

    // MARK: - 8. Data Source Switching, Query Failure Clearing, Out-of-Order Protection & Auto-Recovery (P1-3)

    @MainActor
    func testDatabaseSwitchFailureOutOfOrderResponsesAndAutoRecovery() async throws {
        let suiteName = "com.thronemonitor.p13.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let cal = makeUTC8Calendar()
        let fixedNow = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 10))!
        let bucket = Int64(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 9))!.timeIntervalSince1970)

        let slowDBURL = try createFixtureDB(named: "db_slow.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'SlowNode', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 111111, 222222);
        """)
        let fastDBURL = try createFixtureDB(named: "db_fast.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'FastNode', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 500000, 600000);
        """)
        let missingPath = tempDir.appendingPathComponent("vanished.db").path

        let slowPath = slowDBURL.path
        let repo = ThroneStatsRepository(databasePath: slowPath) { queriedPath in
            if queriedPath == slowPath {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }

        let settings = AppSettings(defaults: suite)
        settings.databasePath = slowPath
        let vm = MonitorViewModel(
            settings: settings,
            repository: repo,
            calendar: cal,
            nowProvider: { fixedNow }
        )
        defer { vm.stop() }

        vm.setAnalyticsWindowVisible(true)
        vm.setQuickPanelVisible(true)
        try await Task.sleep(nanoseconds: 20_000_000)
        vm.applyDatabasePath(fastDBURL.path)

        try await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertTrue(vm.databaseHealth.isConnected)
        XCTAssertEqual(vm.quickSummary?.sourcePath, fastDBURL.path)
        XCTAssertEqual(vm.quickSummary?.today, TrafficTotals(upload: 500000, download: 600000))
        XCTAssertEqual(vm.analyticsReport?.sourcePath, fastDBURL.path)
        XCTAssertEqual(vm.analyticsReport?.totals, TrafficTotals(upload: 500000, download: 600000))
        XCTAssertEqual(vm.todayTotals, TrafficTotals(upload: 500000, download: 600000))

        await vm.testDatabaseConnection(candidate: missingPath)
        XCTAssertEqual(vm.candidateHealth?.isConnected, false)
        XCTAssertEqual(vm.activeDatabasePath, fastDBURL.path)
        await vm.applyDatabasePath(missingPath)?.value
        XCTAssertEqual(vm.candidateHealth?.isConnected, false)
        XCTAssertTrue(vm.databaseHealth.isConnected)
        XCTAssertEqual(vm.quickSummary?.today.total, 1100000)
        XCTAssertEqual(vm.analyticsReport?.sourcePath, fastDBURL.path)
        XCTAssertEqual(AppSettings(defaults: suite).databasePath, fastDBURL.path)
        let repoPath = await repo.currentDatabasePath()
        XCTAssertEqual(repoPath, fastDBURL.path)

        // Losing the active DB, unlike an invalid candidate, must drop stale data.
        try FileManager.default.removeItem(at: fastDBURL)
        await vm.runStatsPollCycle()
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(vm.databaseHealth.isConnected)
        XCTAssertNil(vm.quickSummary)
        XCTAssertNil(vm.analyticsReport)
        XCTAssertEqual(vm.todayTotals, .zero)
        XCTAssertTrue(vm.menuBarLabelText.contains("今日 --"))
        if case .unavailable = vm.currentProxyMinuteRateState {} else {
            XCTFail("Expected .unavailable when DB is missing, got \(vm.currentProxyMinuteRateState)")
        }

        let recoveredURL = try createFixtureDB(named: "db_fast.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'RecoveredNode', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 77777, 88888);
        """)
        XCTAssertEqual(recoveredURL.path, fastDBURL.path)

        await vm.runStatsPollCycle()
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertTrue(vm.databaseHealth.isConnected)
        XCTAssertEqual(vm.quickSummary?.sourcePath, recoveredURL.path)
        XCTAssertEqual(vm.quickSummary?.today, TrafficTotals(upload: 77777, download: 88888))
        XCTAssertEqual(vm.analyticsReport?.sourcePath, recoveredURL.path)
        XCTAssertEqual(vm.analyticsReport?.totals, TrafficTotals(upload: 77777, download: 88888))
        XCTAssertEqual(vm.todayTotals, TrafficTotals(upload: 77777, download: 88888))

        try FileManager.default.removeItem(at: recoveredURL)
        await vm.runStatsPollCycle()
        XCTAssertFalse(vm.databaseHealth.isConnected)
        XCTAssertNil(vm.quickSummary)
        XCTAssertNil(vm.analyticsReport)
        XCTAssertEqual(vm.todayTotals, .zero)
    }

    @MainActor
    func testCandidateProbeAndSupersededApplyNeverPersist() async throws {
        let original = try createFixtureDB(named: "current.db").path
        let next = try createFixtureDB(named: "next.db").path
        let repo = ThroneStatsRepository(databasePath: original) { path in
            if path == next { try? await Task.sleep(for: .milliseconds(50)) }
        }
        let settings = AppSettings(defaults: nil)
        settings.databasePath = original
        let vm = MonitorViewModel(settings: settings, repository: repo)
        defer { vm.stop() }
        await vm.testDatabaseConnection(candidate: next)
        XCTAssertEqual(vm.candidateHealth?.isConnected, true)
        XCTAssertEqual(settings.databasePath, original)
        let slow = vm.applyDatabasePath(next)
        await Task.yield()
        await vm.applyDatabasePath(original)?.value
        await slow?.value
        XCTAssertEqual(vm.activeDatabasePath, original)
        XCTAssertEqual(vm.quickSummary?.sourcePath, original)
        XCTAssertNil(vm.candidateHealth)
        XCTAssertFalse(vm.isTestingConnection)
    }

    @MainActor
    func testLegacySettingsAndLoginResync() throws {
        let name = "tm.upgrade.\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { suite.removePersistentDomain(forName: name) }
        suite.set("mb", forKey: "tm.unitMode")
        suite.set(true, forKey: "tm.compactMenuBar")
        suite.set("/tmp/legacy.db", forKey: "tm.databasePath")
        let settings = AppSettings(defaults: suite)
        let vm = MonitorViewModel(settings: settings)
        defer { vm.stop() }
        XCTAssertEqual(settings.unitMode, .megabytes)
        XCTAssertTrue(settings.compactMenuBar)
        XCTAssertEqual(vm.activeDatabasePath, "/tmp/legacy.db")
        vm.syncLoginStatus(.enabled)
        XCTAssertTrue(settings.launchAtLogin)
        vm.syncLoginStatus(.disabled)
        XCTAssertFalse(AppSettings(defaults: suite).launchAtLogin)
        vm.syncLoginStatus(.requiresApproval)
        XCTAssertEqual(vm.launchAtLoginStatus, .requiresApproval)
        XCTAssertFalse(settings.launchAtLogin)
    }

    @MainActor
    func testCustomDatesNormalizeAndClampToToday() {
        let cal = makeUTC8Calendar()
        let vm = MonitorViewModel.demo(calendar: cal)
        defer { vm.stop() }
        let today = vm.latestSelectableDay
        let yesterday = today.addingTimeInterval(-86400)
        vm.applyCustomDateRange(start: today.addingTimeInterval(86400), end: yesterday)
        XCTAssertEqual(vm.customStartDate, yesterday)
        XCTAssertEqual(vm.customEndDate, today)
        XCTAssertEqual(vm.currentWindow.end, today.addingTimeInterval(86400))
    }

    func testDayHitUsesCivilDayAndLinesUseNearestPoint() {
        let cal = makeUTC8Calendar()
        let start = cal.startOfDay(for: Date())
        let points = [0, 1, 3].map {
            TrafficBucketPoint(timestamp: start.addingTimeInterval(Double($0) * 86400), upload: 1, download: 0)
        }
        let evening = start.addingTimeInterval(80000)
        XCTAssertEqual(TrafficBucketPoint.hit(at: evening, in: points, granularity: .day, calendar: cal), points[0])
        XCTAssertEqual(TrafficBucketPoint.hit(at: evening, in: points, granularity: .hour), points[1])
        XCTAssertEqual(TrafficBucketPoint.hit(at: start.addingTimeInterval(43200), in: points, granularity: .minute), points[0])
        XCTAssertNil(TrafficBucketPoint.hit(at: evening.addingTimeInterval(172800), in: points, granularity: .day, calendar: cal))
        XCTAssertNil(TrafficBucketPoint.hit(at: start, in: [], granularity: .day))
    }

    func testDSTRepeatedHourKeepsBothBuckets() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let first = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T05:00:00Z"))
        let epoch = Int64(first.timeIntervalSince1970)
        let file = try createFixtureDB(seedSQL: """
            INSERT INTO config_traffic_hour VALUES (\(epoch), 1, 11, 0);
            INSERT INTO config_traffic_hour VALUES (\(epoch + 3600), 1, 22, 0);
        """)
        let repo = ThroneStatsRepository(databasePath: file.path)
        let window = TimeWindow.make(preset: .today, now: first, calendar: cal)
        let report = try await repo.fetchAnalyticsReport(window: window, requestedGranularity: .hour,
                                                         now: window.end, calendar: cal)
        XCTAssertEqual(report.series.count, 25)
        XCTAssertEqual(report.series.filter { $0.total > 0 }.map(\.total), [11, 22])
        XCTAssertEqual(report.totals.total, 33)
    }

    func testLongRangeFallsBackWithoutLosingTraffic() async throws {
        let cal = makeUTC8Calendar()
        let now = Date()
        let repo = ThroneStatsRepository(demoAt: now)
        for days in [31, 32, 5000] {
            let window = TimeWindow.make(preset: .custom, now: now,
                customStart: cal.date(byAdding: .day, value: 1 - days, to: now), customEnd: now, calendar: cal)
            for granularity in [ChartGranularity.hour, .minute] {
                let report = try await repo.fetchAnalyticsReport(window: window, requestedGranularity: granularity,
                                                                 now: now, calendar: cal)
                XCTAssertEqual(report.effectiveGranularity, days > 31 ? .day : .hour)
                XCTAssertLessThan(report.series.count, 800)
                XCTAssertEqual(report.series.reduce(0) { $0 + $1.total }, report.totals.total)
            }
        }
    }

    // MARK: - 9. Background Polling Efficiency & Window Visibility Isolation (v0.1.1 #4)

    @MainActor
    func testBackgroundPollSkipsUnchangedDBAndRespectsWindowVisibility() async throws {
        let suiteName = "com.thronemonitor.eff.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let cal = makeUTC8Calendar()
        let t0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15, minute: 0))!
        let bucket = Int64(t0.addingTimeInterval(-60).timeIntervalSince1970)
        let clock = MutableTestClock(t0)

        let dbURL = try createFixtureDB(named: "eff.db", seedSQL: """
            INSERT INTO config_meta VALUES (1, 'Node1', 'Default', 'xrayvless', '', 0, 0);
            INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 1200, 2400);
        """)

        let settings = AppSettings(defaults: suite)
        settings.databasePath = dbURL.path
        let repo = ThroneStatsRepository(databasePath: dbURL.path)
        let vm = MonitorViewModel(
            settings: settings,
            repository: repo,
            calendar: cal,
            nowProvider: { clock.now() }
        )
        defer { vm.stop() }

        // 1) Initial connection (menu closed)
        await vm.runStatsPollCycle()
        XCTAssertTrue(vm.databaseHealth.isConnected)
        let afterInitial = vm.diagnosticsSnapshot()
        XCTAssertEqual(afterInitial.summaryQueryCount, 1)
        XCTAssertEqual(afterInitial.analyticsQueryCount, 0)

        // 2) Menu closed + unchanged DB: second poll skips SQLite completely
        await vm.runStatsPollCycle()
        let afterMenuClosedPoll = vm.diagnosticsSnapshot()
        XCTAssertEqual(afterMenuClosedPoll.totalSQLQueryCount, afterInitial.totalSQLQueryCount)
        XCTAssertGreaterThan(afterMenuClosedPoll.skippedUnchangedPollCount, afterInitial.skippedUnchangedPollCount)

        // 3) Analytics window open ONLY (quick panel closed): loads analytics once, does NOT run QuickPanel summary
        vm.setAnalyticsWindowVisible(true)
        try await Task.sleep(nanoseconds: 150_000_000)
        let afterAnalyticsOpen = vm.diagnosticsSnapshot()
        XCTAssertEqual(afterAnalyticsOpen.analyticsQueryCount, 1)
        XCTAssertEqual(afterAnalyticsOpen.summaryQueryCount, 1)

        // Poll while analytics open & DB unchanged -> skips SQLite & no summary query
        await vm.runStatsPollCycle()
        let afterAnalyticsPoll = vm.diagnosticsSnapshot()
        XCTAssertEqual(afterAnalyticsPoll.analyticsQueryCount, 1)
        XCTAssertEqual(afterAnalyticsPoll.summaryQueryCount, 1)
        XCTAssertGreaterThan(afterAnalyticsPoll.skippedUnchangedPollCount, afterAnalyticsOpen.skippedUnchangedPollCount)

        // Close analytics window -> subsequent polls do not run analytics queries
        vm.setAnalyticsWindowVisible(false)

        // 4) Quick panel open + unchanged DB + fresh minute rate -> skips redundant summary query
        vm.setQuickPanelVisible(true)
        if case .active = vm.currentProxyMinuteRateState {} else {
            XCTFail("Expected .active minute rate initially, got \(vm.currentProxyMinuteRateState)")
        }
        let beforeQuickPoll = vm.diagnosticsSnapshot()
        await vm.runStatsPollCycle()
        let afterQuickUnchangedPoll = vm.diagnosticsSnapshot()
        XCTAssertEqual(afterQuickUnchangedPoll.summaryQueryCount, beforeQuickPoll.summaryQueryCount)

        // 5) Advance clock past 180s freshness threshold without DB writes -> MUST refresh and transition to .historical
        clock.advance(by: 240)
        await vm.runStatsPollCycle()
        let afterExpiryPoll = vm.diagnosticsSnapshot()
        XCTAssertEqual(afterExpiryPoll.summaryQueryCount, beforeQuickPoll.summaryQueryCount + 1)
        if case .historical(let rate, let age) = vm.currentProxyMinuteRateState {
            XCTAssertEqual(age, clock.now().timeIntervalSince(rate.bucketStart))
        } else {
            XCTFail("Expected .historical after advancing clock past 180s, got \(vm.currentProxyMinuteRateState)")
        }
        clock.advance(by: 1800)
        await vm.runStatsPollCycle()
        guard case .historical(_, let age) = vm.currentProxyMinuteRateState else {
            return XCTFail("Expected cached historical sample")
        }
        XCTAssertEqual(age, 2100)
        XCTAssertEqual(vm.diagnosticsSnapshot().totalSQLQueryCount, afterExpiryPoll.totalSQLQueryCount)
    }

    @MainActor
    func testTodayRefreshAfterNonTodayReportAlreadyReadNewData() async throws {
        let suiteName = "com.thronemonitor.today.\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }
        let cal = makeUTC8Calendar()
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15)))
        let bucket = Int64(now.timeIntervalSince1970) - 60
        let url = try createFixtureDB(walMode: false, seedSQL: """
            INSERT INTO config_traffic_minute VALUES (\(bucket), 1, 100, 200);
        """)
        let settings = AppSettings(defaults: suite)
        settings.databasePath = url.path
        let vm = MonitorViewModel(settings: settings, repository: ThroneStatsRepository(databasePath: url.path),
                                  calendar: cal, nowProvider: { now })
        defer { vm.stop() }
        await vm.runStatsPollCycle()
        XCTAssertEqual(vm.todayTotals.total, 300)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "UPDATE config_traffic_minute SET down = 900", nil, nil, nil), SQLITE_OK)
        vm.selectedPreset = .yesterday
        vm.setAnalyticsWindowVisible(true)
        for _ in 0..<100 where vm.analyticsReport == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(vm.analyticsReport?.window.preset, .yesterday)
        let before = vm.diagnosticsSnapshot()
        await vm.runStatsPollCycle()
        XCTAssertEqual(vm.todayTotals.total, 1000)
        let after = vm.diagnosticsSnapshot()
        XCTAssertEqual(after.todayQueryCount, before.todayQueryCount + 1)
        XCTAssertEqual(after.analyticsQueryCount, before.analyticsQueryCount)
        XCTAssertEqual(after.summaryQueryCount, before.summaryQueryCount)
        await vm.runStatsPollCycle()
        XCTAssertEqual(vm.diagnosticsSnapshot().totalSQLQueryCount, after.totalSQLQueryCount)
    }
}
