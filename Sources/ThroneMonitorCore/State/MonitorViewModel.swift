import Foundation
import Observation
import AppKit

public struct AnalyticsQueryKey: Equatable, Hashable, Sendable {
    public let sourcePath: String
    public let preset: TimeRangePreset
    public let startEpoch: Int64
    public let endEpoch: Int64
    public let granularity: ChartGranularity

    public init(
        sourcePath: String,
        preset: TimeRangePreset,
        startEpoch: Int64,
        endEpoch: Int64,
        granularity: ChartGranularity
    ) {
        self.sourcePath = sourcePath
        self.preset = preset
        self.startEpoch = startEpoch
        self.endEpoch = endEpoch
        self.granularity = granularity
    }
}

public struct MonitorDiagnostics: Equatable, Sendable {
    public var summaryQueryCount: Int = 0
    public var analyticsQueryCount: Int = 0
    public var todayQueryCount: Int = 0
    public var skippedUnchangedPollCount: Int = 0
    public var skippedIdleSpeedUpdateCount: Int = 0

    public var totalSQLQueryCount: Int {
        summaryQueryCount + analyticsQueryCount + todayQueryCount
    }
}

@MainActor
@Observable
public final class MonitorViewModel {
    public let settings: AppSettings
    public var isDemo: Bool { repository.demoTime != nil }
    private let repository: ThroneStatsRepository
    private let speedMonitor: NetworkSpeedMonitor
    @ObservationIgnored private let nowProvider: @Sendable () -> Date
    @ObservationIgnored private let calendar: Calendar

    // MARK: - Live Telemetry State

    public private(set) var currentSpeed: SpeedSample = SpeedSample(
        timestamp: Date(),
        uploadBytesPerSec: 0,
        downloadBytesPerSec: 0,
        activeInterfaces: []
    )
    public private(set) var speedHistory: [SpeedSample] = []
    public private(set) var todayTotals: TrafficTotals = .zero
    public private(set) var systemProxyStatus: SystemProxyStatus = .disabled
    public private(set) var throneStatus: ThroneRuntimeStatus = .notRunning
    public private(set) var databaseHealth: DatabaseHealth = .unavailable(detail: "初始化中…")

    // MARK: - Quick Panel & Analytics State

    public private(set) var quickSummary: QuickPanelSummary?
    public private(set) var analyticsReport: AnalyticsReport?
    public private(set) var isLoadingQuickSummary: Bool = false
    public private(set) var isLoadingAnalytics: Bool = false
    public private(set) var lastErrorMessage: String?

    // MARK: - Analytics Filters

    public var selectedPreset: TimeRangePreset = .today
    public var customStartDate: Date = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    public var customEndDate: Date = Calendar.current.startOfDay(for: Date())
    public var selectedGranularity: ChartGranularity = .minute
    public var appSearchQuery: String = ""
    public var appSortOrder: AppSortOrder = .totalDesc

    // MARK: - Settings Diagnostics

    public private(set) var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    public private(set) var launchAtLoginError: String?
    public private(set) var isTestingConnection: Bool = false
    public private(set) var candidateHealth: DatabaseHealth?
    public private(set) var lastConnectionTestAt: Date?

    // MARK: - Lifecycle, Visibility, Fingerprints & Request Versioning

    @ObservationIgnored private var isQuickPanelVisible: Bool = false
    @ObservationIgnored private var isAnalyticsWindowVisible: Bool = false
    @ObservationIgnored private var hasRequestedAnalytics: Bool = false
    @ObservationIgnored private var isAsleep: Bool = false
    @ObservationIgnored private var internalSpeedBuffer: [SpeedSample] = []
    @ObservationIgnored private var speedLoopTask: Task<Void, Never>?
    @ObservationIgnored private var statsLoopTask: Task<Void, Never>?
    @ObservationIgnored private var summaryLoadTask: Task<Void, Never>?
    @ObservationIgnored private var analyticsDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var pathSwitchTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastObservedDay: Date
    @ObservationIgnored private let maxSpeedHistoryPoints = 60

    @ObservationIgnored private var dataSourceGeneration: UInt64 = 0
    @ObservationIgnored private var summaryRequestSeq: UInt64 = 0
    @ObservationIgnored private var analyticsRequestSeq: UInt64 = 0
    @ObservationIgnored private var todayRequestSeq: UInt64 = 0
    @ObservationIgnored private var connectionTestSeq: UInt64 = 0

    @ObservationIgnored private var lastSummaryFingerprint: DatabaseFileFingerprint? = nil
    @ObservationIgnored private var lastAnalyticsFingerprint: DatabaseFileFingerprint? = nil
    @ObservationIgnored private var lastTodayFingerprint: DatabaseFileFingerprint? = nil
    @ObservationIgnored private var diagnostics = MonitorDiagnostics()

    public static func demo(calendar: Calendar = .current, date: Date = Date()) -> MonitorViewModel {
        let time = calendar.date(bySettingHour: 16, minute: 30, second: 0, of: date) ?? date
        return MonitorViewModel(settings: AppSettings(defaults: nil),
                                repository: ThroneStatsRepository(demoAt: time),
                                calendar: calendar, nowProvider: { time })
    }

    public init(
        settings: AppSettings = AppSettings(),
        repository: ThroneStatsRepository? = nil,
        speedMonitor: NetworkSpeedMonitor = NetworkSpeedMonitor(),
        calendar: Calendar = .current,
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.settings = settings
        self.repository = repository ?? ThroneStatsRepository(databasePath: settings.expandedDatabasePath)
        self.speedMonitor = speedMonitor
        self.calendar = calendar
        self.nowProvider = nowProvider
        self.lastObservedDay = calendar.startOfDay(for: nowProvider())
        if let time = self.repository.demoTime {
            internalSpeedBuffer = DemoData.speedHistory(at: time)
            speedHistory = internalSpeedBuffer
            if let sample = speedHistory.last { currentSpeed = sample }
            customEndDate = calendar.startOfDay(for: time)
            customStartDate = calendar.date(byAdding: .day, value: -6, to: customEndDate) ?? time
            launchAtLoginStatus = .unavailable("演示模式")
            return
        }
        refreshLaunchAtLogin()
        setupSystemNotifications()
    }

    public func diagnosticsSnapshot() -> MonitorDiagnostics {
        diagnostics
    }

    // MARK: - Bound Derived State

    public var activeDatabasePath: String {
        isDemo ? DemoData.path : settings.expandedDatabasePath
    }

    public var currentAnalyticsQueryKey: AnalyticsQueryKey {
        let win = currentWindow
        return AnalyticsQueryKey(
            sourcePath: activeDatabasePath,
            preset: win.preset,
            startEpoch: win.startEpoch,
            endEpoch: win.endEpoch,
            granularity: selectedGranularity
        )
    }

    /// Always bound to current connection health and active database path.
    public var currentProxyMinuteRateState: ProxyMinuteRateState {
        guard databaseHealth.isConnected else {
            return .unavailable(reason: databaseHealth.shortLabel)
        }
        guard let summary = quickSummary, summary.sourcePath == activeDatabasePath else {
            return .unavailable(reason: isLoadingQuickSummary ? "正在读取…" : "等待刷新")
        }
        if case .historical(let rate, _) = summary.proxyMinuteRateState {
            return .historical(rate, ageSeconds: max(0, nowProvider().timeIntervalSince(rate.bucketStart)))
        }
        return summary.proxyMinuteRateState
    }

    // MARK: - Lifecycle Control

    public func start() {
        guard speedLoopTask == nil else { return }
        refreshSystemStatus()
        scheduleSummaryRefresh(includeAnalytics: false)
        guard !isDemo else { return }
        startSpeedLoop()
        startStatsLoop()
    }

    public func stop() {
        speedLoopTask?.cancel()
        speedLoopTask = nil
        statsLoopTask?.cancel()
        statsLoopTask = nil
        statusTask?.cancel()
        statusTask = nil
        cancelAllDatabaseTasks()
        for token in observers {
            NotificationCenter.default.removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        observers.removeAll()
    }

    public func setQuickPanelVisible(_ visible: Bool) {
        isQuickPanelVisible = visible
        if visible {
            speedHistory = internalSpeedBuffer
            refreshSystemStatus()
            let now = nowProvider()
            let targetPath = activeDatabasePath
            let fp = DatabaseFileFingerprint.capture(for: targetPath)
            let needsRefresh = !databaseHealth.isConnected
                || quickSummary == nil
                || quickSummary?.sourcePath != targetPath
                || fp == nil
                || fp != lastSummaryFingerprint
                || quickSummaryNeedsFreshnessTransition(now: now)
            if needsRefresh {
                scheduleSummaryRefresh(includeAnalytics: false, silent: quickSummary != nil)
            }
        }
    }

    public func setAnalyticsWindowVisible(_ visible: Bool) {
        isAnalyticsWindowVisible = visible
        if visible {
            hasRequestedAnalytics = true
            refreshSystemStatus()
            let key = currentAnalyticsQueryKey
            let fp = DatabaseFileFingerprint.capture(for: key.sourcePath)
            let matchesKey = analyticsReport.map { report in
                report.sourcePath == key.sourcePath
                    && report.window.preset == key.preset
                    && report.window.startEpoch == key.startEpoch
                    && report.window.endEpoch == key.endEpoch
                    && report.requestedGranularity == key.granularity
            } ?? false
            let needsReload = !databaseHealth.isConnected
                || !matchesKey
                || fp == nil
                || fp != lastAnalyticsFingerprint
            if needsReload {
                reloadAnalytics(silent: matchesKey)
            }
        } else {
            analyticsDebounceTask?.cancel()
            analyticsDebounceTask = nil
            isLoadingAnalytics = false
            hasRequestedAnalytics = false
        }
    }

    // MARK: - Menu Bar Formatting

    public var menuBarLabelText: String {
        let up = TrafficFormatter.formatSpeed(currentSpeed.uploadBytesPerSec, mode: settings.unitMode, compact: settings.compactMenuBar)
        let down = TrafficFormatter.formatSpeed(currentSpeed.downloadBytesPerSec, mode: settings.unitMode, compact: settings.compactMenuBar)
        let speedPart = settings.compactMenuBar ? "↑\(up) ↓\(down)" : "↑ \(up)  ↓ \(down)"

        guard settings.showTodayUsageInMenuBar else {
            return speedPart
        }

        let todayStr: String
        if databaseHealth.isConnected {
            todayStr = TrafficFormatter.formatBytes(todayTotals.total, mode: settings.unitMode, compact: settings.compactMenuBar)
        } else {
            todayStr = "--"
        }

        if settings.compactMenuBar {
            return "\(speedPart) · \(todayStr)"
        } else {
            return "\(speedPart) · 今日 \(todayStr)"
        }
    }

    // MARK: - Analytics Actions

    public var currentWindow: TimeWindow {
        TimeWindow.make(
            preset: selectedPreset,
            now: nowProvider(),
            customStart: customStartDate,
            customEnd: customEndDate,
            calendar: calendar
        )
    }

    public func selectPreset(_ preset: TimeRangePreset) {
        hasRequestedAnalytics = true
        selectedPreset = preset
        let window = currentWindow
        selectedGranularity = window.recommendedGranularity
        analyticsReport = nil
        lastAnalyticsFingerprint = nil
        reloadAnalytics(debounce: true)
    }

    public func selectGranularity(_ granularity: ChartGranularity) {
        hasRequestedAnalytics = true
        selectedGranularity = granularity
        analyticsReport = nil
        lastAnalyticsFingerprint = nil
        reloadAnalytics(debounce: true)
    }

    public func applyCustomDateRange(start: Date, end: Date) {
        hasRequestedAnalytics = true
        let today = latestSelectableDay
        customStartDate = min(today, calendar.startOfDay(for: min(start, end)))
        customEndDate = min(today, calendar.startOfDay(for: max(start, end)))
        selectedPreset = .custom
        selectedGranularity = currentWindow.recommendedGranularity
        analyticsReport = nil
        lastAnalyticsFingerprint = nil
        reloadAnalytics(debounce: true)
    }

    public func reloadAnalytics(silent: Bool = false, debounce: Bool = false) {
        hasRequestedAnalytics = true
        analyticsDebounceTask?.cancel()
        analyticsRequestSeq &+= 1
        let gen = dataSourceGeneration
        let seq = analyticsRequestSeq
        let targetPath = activeDatabasePath
        let window = currentWindow
        let granularity = selectedGranularity
        let queryKey = AnalyticsQueryKey(
            sourcePath: targetPath,
            preset: window.preset,
            startEpoch: window.startEpoch,
            endEpoch: window.endEpoch,
            granularity: granularity
        )

        if let existing = analyticsReport,
           existing.sourcePath != targetPath
            || existing.window.preset != window.preset
            || existing.window.startEpoch != window.startEpoch
            || existing.window.endEpoch != window.endEpoch
            || existing.requestedGranularity != granularity {
            analyticsReport = nil
        }

        if !silent || analyticsReport == nil {
            isLoadingAnalytics = true
        }

        analyticsDebounceTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
            }
            guard let self else { return }
            let wasDisconnected = !self.databaseHealth.isConnected
            let preFingerprint = DatabaseFileFingerprint.capture(for: targetPath)
            self.diagnostics.analyticsQueryCount += 1
            do {
                let report = try await self.repository.fetchAnalyticsReport(
                    window: window,
                    requestedGranularity: granularity,
                    now: self.nowProvider(),
                    calendar: self.calendar,
                    databasePath: targetPath
                )
                guard !Task.isCancelled,
                      gen == self.dataSourceGeneration,
                      seq == self.analyticsRequestSeq,
                      targetPath == self.activeDatabasePath,
                      queryKey == self.currentAnalyticsQueryKey else {
                    return
                }
                self.lastAnalyticsFingerprint = preFingerprint
                if self.analyticsReport != report {
                    self.analyticsReport = report
                }
                let newHealth = DatabaseHealth.connected(report.coverage)
                if self.databaseHealth != newHealth {
                    self.databaseHealth = newHealth
                }
                if self.lastErrorMessage != nil {
                    self.lastErrorMessage = nil
                }
                if window.preset == .today {
                    if self.todayTotals != report.totals {
                        self.todayTotals = report.totals
                    }
                    self.lastTodayFingerprint = preFingerprint
                }
                if self.isLoadingAnalytics {
                    self.isLoadingAnalytics = false
                }
                if wasDisconnected || (self.isQuickPanelVisible && self.quickSummary?.sourcePath != targetPath) {
                    self.scheduleSummaryRefresh(includeAnalytics: false, silent: self.quickSummary != nil)
                }
            } catch let repoErr as RepositoryError {
                guard !Task.isCancelled,
                      gen == self.dataSourceGeneration,
                      seq == self.analyticsRequestSeq,
                      targetPath == self.activeDatabasePath else {
                    return
                }
                self.clearStaleData(for: repoErr.asDatabaseHealth)
                self.isLoadingAnalytics = false
            } catch {
                guard !Task.isCancelled,
                      gen == self.dataSourceGeneration,
                      seq == self.analyticsRequestSeq,
                      targetPath == self.activeDatabasePath else {
                    return
                }
                self.clearStaleData(for: .unavailable(detail: error.localizedDescription))
                self.isLoadingAnalytics = false
            }
        }
    }

    public var filteredApps: [AppTrafficRow] {
        guard let report = analyticsReport, report.sourcePath == activeDatabasePath else { return [] }
        let apps = report.apps
        let query = appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [AppTrafficRow]
        if query.isEmpty {
            filtered = apps
        } else {
            filtered = apps.filter { row in
                row.displayName.lowercased().contains(query)
                    || row.processName.lowercased().contains(query)
                    || (row.lastPath?.lowercased().contains(query) ?? false)
            }
        }

        switch appSortOrder {
        case .totalDesc:
            return filtered.sorted { ($0.total, $1.displayName) > ($1.total, $0.displayName) }
        case .downloadDesc:
            return filtered.sorted { ($0.download, $0.total) > ($1.download, $1.total) }
        case .uploadDesc:
            return filtered.sorted { ($0.upload, $0.total) > ($1.upload, $1.total) }
        case .nameAsc:
            return filtered.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }

    // MARK: - Refresh & Settings Actions

    public func refreshAllNow() {
        lastSummaryFingerprint = nil
        lastAnalyticsFingerprint = nil
        lastTodayFingerprint = nil
        refreshSystemStatus()
        scheduleSummaryRefresh(includeAnalytics: isAnalyticsWindowVisible || hasRequestedAnalytics)
    }

    public func discardCandidate() {
        connectionTestSeq &+= 1
        pathSwitchTask?.cancel()
        pathSwitchTask = nil
        isTestingConnection = false
        candidateHealth = nil
    }

    @discardableResult
    public func applyDatabasePath(_ newPath: String) -> Task<Void, Never>? {
        guard !isDemo else { return nil }
        discardCandidate()
        let path = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        let seq = connectionTestSeq
        let target = ThroneStatsRepository.normalizePath(path)
        isTestingConnection = true
        let task = Task { [weak self] in
            guard let self, seq == self.connectionTestSeq else { return }
            guard !Task.isCancelled else {
                self.isTestingConnection = false
                return
            }
            // Exercise the actual summary queries before committing a new data source.
            let fingerprint = DatabaseFileFingerprint.capture(for: target)
            self.diagnostics.summaryQueryCount += 1
            let summary: QuickPanelSummary
            do {
                summary = try await self.repository.fetchQuickSummary(
                    now: self.nowProvider(), calendar: self.calendar, databasePath: target
                )
            } catch {
                guard seq == self.connectionTestSeq else { return }
                self.candidateHealth = (error as? RepositoryError)?.asDatabaseHealth
                    ?? .unavailable(detail: error.localizedDescription)
                self.isTestingConnection = false
                return
            }
            guard seq == self.connectionTestSeq else { return }
            self.isTestingConnection = false
            guard !Task.isCancelled else { return }
            self.dataSourceGeneration &+= 1
            self.pathSwitchTask = nil
            self.cancelAllDatabaseTasks()
            self.settings.databasePath = path
            self.analyticsReport = nil
            self.lastAnalyticsFingerprint = nil
            self.acceptSummary(summary, fingerprint: fingerprint)
            self.lastConnectionTestAt = self.nowProvider()
            if self.isAnalyticsWindowVisible || self.hasRequestedAnalytics {
                self.reloadAnalytics()
            }
            await self.repository.updateDatabasePath(target)
        }
        pathSwitchTask = task
        return task
    }

    public func testDatabaseConnection(candidate: String? = nil) async {
        guard !isDemo || candidate == nil else { return }
        discardCandidate()
        let seq = connectionTestSeq
        let target = candidate ?? activeDatabasePath
        guard !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isTestingConnection = true
        let health = await repository.checkHealth(databasePath: target)
        guard seq == connectionTestSeq else { return }
        isTestingConnection = false
        guard !Task.isCancelled else { return }
        if candidate != nil {
            candidateHealth = health
            return
        }
        lastConnectionTestAt = nowProvider()
        if !health.isConnected {
            clearStaleData(for: health)
        } else if !databaseHealth.isConnected || quickSummary?.sourcePath != target {
            await performSummaryRefresh(
                expectedGeneration: dataSourceGeneration,
                expectedPath: target,
                includeAnalytics: isAnalyticsWindowVisible || hasRequestedAnalytics
            )
        } else {
            databaseHealth = health
            lastErrorMessage = nil
        }
    }

    /// Executes one stats polling cycle (also exposed for deterministic recovery & efficiency tests).
    public func runStatsPollCycle() async {
        guard !isAsleep else { return }
        let now = nowProvider()
        let todayStart = calendar.startOfDay(for: now)
        let dayChanged = todayStart != lastObservedDay
        if dayChanged {
            lastObservedDay = todayStart
            lastSummaryFingerprint = nil
            lastAnalyticsFingerprint = nil
            lastTodayFingerprint = nil
        }

        let targetPath = activeDatabasePath
        let currentFingerprint = DatabaseFileFingerprint.capture(for: targetPath)
        let needsRecovery = !databaseHealth.isConnected

        // 1) Disconnected recovery or calendar day rollover always runs a full check.
        if needsRecovery || dayChanged {
            refreshSystemStatus()
            await performSummaryRefresh(
                expectedGeneration: dataSourceGeneration,
                expectedPath: targetPath,
                includeAnalytics: isAnalyticsWindowVisible || (needsRecovery && hasRequestedAnalytics),
                silent: false
            )
            return
        }

        // 2) Quick panel visible: refresh summary only when DB changed or minute-rate freshness expired.
        if isQuickPanelVisible {
            refreshSystemStatus()
            let summaryChanged = currentFingerprint == nil
                || currentFingerprint != lastSummaryFingerprint
                || quickSummary?.sourcePath != targetPath
                || quickSummaryNeedsFreshnessTransition(now: now)
            let analyticsChanged = isAnalyticsWindowVisible && (
                currentFingerprint == nil
                    || currentFingerprint != lastAnalyticsFingerprint
                    || analyticsReport == nil
                    || analyticsReport?.sourcePath != targetPath
            )

            if summaryChanged {
                await performSummaryRefresh(
                    expectedGeneration: dataSourceGeneration,
                    expectedPath: targetPath,
                    includeAnalytics: analyticsChanged,
                    silent: quickSummary != nil
                )
            } else if analyticsChanged {
                reloadAnalytics(silent: analyticsReport != nil)
            } else {
                diagnostics.skippedUnchangedPollCount += 1
            }
            return
        }

        // 3) Analytics window visible ONLY (quick panel closed): avoid redundant QuickPanel 4-range/Top5 queries.
        if isAnalyticsWindowVisible {
            refreshSystemStatus()
            let analyticsChanged = currentFingerprint == nil
                || currentFingerprint != lastAnalyticsFingerprint
                || analyticsReport == nil
                || analyticsReport?.sourcePath != targetPath
            // A non-today report can observe a newer DB snapshot without updating the menu bar.
            let todayChanged = settings.showTodayUsageInMenuBar && selectedPreset != .today
                && (currentFingerprint == nil || currentFingerprint != lastTodayFingerprint)
            if analyticsChanged {
                reloadAnalytics(silent: analyticsReport != nil)
            }
            if todayChanged {
                await refreshTodayTotalsOnly()
            } else if !analyticsChanged {
                diagnostics.skippedUnchangedPollCount += 1
            }
            return
        }

        // 4) Menu closed & Analytics closed: minimal menu-bar-only polling, skipped entirely when DB unchanged.
        if settings.showTodayUsageInMenuBar {
            if currentFingerprint == nil || currentFingerprint != lastTodayFingerprint {
                await refreshTodayTotalsOnly()
            } else {
                diagnostics.skippedUnchangedPollCount += 1
            }
        } else {
            diagnostics.skippedUnchangedPollCount += 1
        }
    }

    public var latestSelectableDay: Date { calendar.startOfDay(for: nowProvider()) }

    public func refreshLaunchAtLogin() {
        guard !isDemo else { return }
        syncLoginStatus(LaunchAtLoginService.currentStatus())
    }

    func syncLoginStatus(_ status: LaunchAtLoginStatus) {
        launchAtLoginStatus = status
        if case .unavailable = status { return }
        let enabled = status == .enabled
        if settings.launchAtLogin != enabled { settings.launchAtLogin = enabled }
    }

    public func updateLaunchAtLogin(_ enabled: Bool) {
        guard !isDemo else { return }
        launchAtLoginError = nil
        let result = LaunchAtLoginService.setEnabled(enabled)
        switch result {
        case .success(let status):
            syncLoginStatus(status)
        case .failure(let error):
            launchAtLoginError = error.localizedDescription
            refreshLaunchAtLogin()
        }
    }

    // MARK: - Internal Loops, Cancellation & Notifications

    private func quickSummaryNeedsFreshnessTransition(now: Date) -> Bool {
        guard let state = quickSummary?.proxyMinuteRateState else { return true }
        let threshold = ThroneStatsRepository.defaultMinuteFreshnessSeconds
        switch state {
        case .active(let rate):
            return now.timeIntervalSince(rate.bucketStart) > threshold
        case .zeroTraffic(let bucketStart):
            return now.timeIntervalSince(bucketStart) > threshold
        case .historical, .unavailable:
            return false
        }
    }

    private func clearStaleData(for health: DatabaseHealth) {
        quickSummary = nil
        analyticsReport = nil
        todayTotals = .zero
        lastSummaryFingerprint = nil
        lastAnalyticsFingerprint = nil
        lastTodayFingerprint = nil
        if databaseHealth != health {
            databaseHealth = health
        }
        lastErrorMessage = health.isConnected ? nil : health.detailMessage
    }

    private func cancelAllDatabaseTasks() {
        summaryLoadTask?.cancel()
        summaryLoadTask = nil
        analyticsDebounceTask?.cancel()
        analyticsDebounceTask = nil
        discardCandidate()
        isLoadingQuickSummary = false
        isLoadingAnalytics = false
    }

    private func scheduleSummaryRefresh(includeAnalytics: Bool, silent: Bool = false) {
        summaryLoadTask?.cancel()
        let gen = dataSourceGeneration
        let targetPath = activeDatabasePath
        summaryLoadTask = Task { [weak self] in
            await self?.performSummaryRefresh(
                expectedGeneration: gen,
                expectedPath: targetPath,
                includeAnalytics: includeAnalytics,
                silent: silent
            )
        }
    }

    private func acceptSummary(_ summary: QuickPanelSummary, fingerprint: DatabaseFileFingerprint?) {
        lastSummaryFingerprint = fingerprint
        lastTodayFingerprint = fingerprint
        if quickSummary != summary { quickSummary = summary }
        if todayTotals != summary.today { todayTotals = summary.today }
        let health = DatabaseHealth.connected(summary.coverage)
        if databaseHealth != health { databaseHealth = health }
        if lastErrorMessage != nil { lastErrorMessage = nil }
        if isLoadingQuickSummary { isLoadingQuickSummary = false }
    }

    private func performSummaryRefresh(
        expectedGeneration gen: UInt64,
        expectedPath targetPath: String,
        includeAnalytics: Bool,
        silent: Bool = false
    ) async {
        summaryRequestSeq &+= 1
        let seq = summaryRequestSeq
        if !silent || quickSummary == nil {
            isLoadingQuickSummary = true
        }
        let wasDisconnected = !databaseHealth.isConnected
        let preFingerprint = DatabaseFileFingerprint.capture(for: targetPath)
        diagnostics.summaryQueryCount += 1

        do {
            let summary = try await repository.fetchQuickSummary(
                now: nowProvider(),
                calendar: calendar,
                databasePath: targetPath
            )
            guard !Task.isCancelled,
                  gen == dataSourceGeneration,
                  seq == summaryRequestSeq,
                  targetPath == activeDatabasePath else {
                return
            }
            acceptSummary(summary, fingerprint: preFingerprint)

            if includeAnalytics || (wasDisconnected && (isAnalyticsWindowVisible || hasRequestedAnalytics)) {
                reloadAnalytics(silent: silent && !wasDisconnected)
            }
        } catch let repoErr as RepositoryError {
            guard !Task.isCancelled,
                  gen == dataSourceGeneration,
                  seq == summaryRequestSeq,
                  targetPath == activeDatabasePath else {
                return
            }
            clearStaleData(for: repoErr.asDatabaseHealth)
            isLoadingQuickSummary = false
        } catch {
            guard !Task.isCancelled,
                  gen == dataSourceGeneration,
                  seq == summaryRequestSeq,
                  targetPath == activeDatabasePath else {
                return
            }
            clearStaleData(for: .unavailable(detail: error.localizedDescription))
            isLoadingQuickSummary = false
        }
    }

    private func startSpeedLoop() {
        speedLoopTask?.cancel()
        speedLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if !self.isAsleep {
                    let sample = await self.speedMonitor.sample()
                    if !Task.isCancelled {
                        let valuesChanged = sample.uploadBytesPerSec != self.currentSpeed.uploadBytesPerSec
                            || sample.downloadBytesPerSec != self.currentSpeed.downloadBytesPerSec
                            || sample.activeInterfaces != self.currentSpeed.activeInterfaces
                        if valuesChanged {
                            self.currentSpeed = sample
                        } else {
                            self.diagnostics.skippedIdleSpeedUpdateCount += 1
                        }
                        self.internalSpeedBuffer.append(sample)
                        if self.internalSpeedBuffer.count > self.maxSpeedHistoryPoints {
                            self.internalSpeedBuffer.removeFirst(self.internalSpeedBuffer.count - self.maxSpeedHistoryPoints)
                        }
                        if self.isQuickPanelVisible {
                            self.speedHistory = self.internalSpeedBuffer
                        }
                    }
                }
                let interval = max(0.5, self.settings.speedRefreshInterval)
                let nanos = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
        }
    }

    private func startStatsLoop() {
        statsLoopTask?.cancel()
        statsLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let interval = max(5.0, self.settings.statsRefreshInterval)
                let nanos = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { break }
                await self.runStatsPollCycle()
            }
        }
    }

    private func refreshSystemStatus() {
        guard !isDemo, statusTask == nil else { return }
        statusTask = Task.detached(priority: .utility) { [weak self] in
            let proxy = SystemProxyReader.readStatus()
            let throne = ThroneProcessDetector.detectStatus()
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.statusTask = nil
                if self.systemProxyStatus != proxy {
                    self.systemProxyStatus = proxy
                }
                if self.throneStatus != throne {
                    self.throneStatus = throne
                }
            }
        }
    }

    private func refreshTodayTotalsOnly() async {
        todayRequestSeq &+= 1
        let gen = dataSourceGeneration
        let seq = todayRequestSeq
        let targetPath = activeDatabasePath
        let wasDisconnected = !databaseHealth.isConnected
        let preFingerprint = DatabaseFileFingerprint.capture(for: targetPath)
        diagnostics.todayQueryCount += 1

        do {
            let totals = try await repository.fetchTodayTotals(
                now: nowProvider(),
                calendar: calendar,
                databasePath: targetPath
            )
            guard !Task.isCancelled,
                  gen == dataSourceGeneration,
                  seq == todayRequestSeq,
                  targetPath == activeDatabasePath else {
                return
            }
            lastTodayFingerprint = preFingerprint
            if todayTotals != totals {
                todayTotals = totals
            }
            if wasDisconnected {
                await performSummaryRefresh(
                    expectedGeneration: gen,
                    expectedPath: targetPath,
                    includeAnalytics: isAnalyticsWindowVisible || hasRequestedAnalytics
                )
            }
        } catch let repoErr as RepositoryError {
            guard !Task.isCancelled,
                  gen == dataSourceGeneration,
                  seq == todayRequestSeq,
                  targetPath == activeDatabasePath else {
                return
            }
            clearStaleData(for: repoErr.asDatabaseHealth)
        } catch {
            guard !Task.isCancelled,
                  gen == dataSourceGeneration,
                  seq == todayRequestSeq,
                  targetPath == activeDatabasePath else {
                return
            }
            clearStaleData(for: .unavailable(detail: error.localizedDescription))
        }
    }

    private func setupSystemNotifications() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let sleepToken = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isAsleep = true
            }
        }
        let wakeToken = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAsleep = false
                self.lastSummaryFingerprint = nil
                self.lastAnalyticsFingerprint = nil
                self.lastTodayFingerprint = nil
                self.speedMonitor.resetBaseline()
                self.refreshSystemStatus()
                self.scheduleSummaryRefresh(includeAnalytics: self.isAnalyticsWindowVisible)
            }
        }
        let dayToken = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastObservedDay = self.calendar.startOfDay(for: self.nowProvider())
                self.lastSummaryFingerprint = nil
                self.lastAnalyticsFingerprint = nil
                self.lastTodayFingerprint = nil
                self.scheduleSummaryRefresh(includeAnalytics: self.isAnalyticsWindowVisible)
            }
        }
        observers = [sleepToken, wakeToken, dayToken]
    }
}
