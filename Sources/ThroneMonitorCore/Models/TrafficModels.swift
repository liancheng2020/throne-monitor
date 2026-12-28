import Foundation

// MARK: - Units & Formatting

public enum ByteUnitMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoDecimal = "auto_decimal"
    case autoBinary = "auto_binary"
    case megabytes = "mb"
    case gigabytes = "gb"
    case decimalMegabytes = "mb_decimal"
    case decimalGigabytes = "gb_decimal"

    public var id: String { rawValue }

    public var isBinary: Bool {
        switch self {
        case .autoBinary, .megabytes, .gigabytes:
            return true
        case .autoDecimal, .decimalMegabytes, .decimalGigabytes:
            return false
        }
    }

    public var base: Double {
        isBinary ? 1024.0 : 1000.0
    }

    public var displayName: String {
        switch self {
        case .autoBinary: return "自动（1024 进制 · KiB/MiB/GiB）"
        case .autoDecimal: return "自动（1000 进制 · KB/MB/GB）"
        case .megabytes: return "固定 MiB（1024 进制）"
        case .gigabytes: return "固定 GiB（1024 进制）"
        case .decimalMegabytes: return "固定 MB（1000 进制）"
        case .decimalGigabytes: return "固定 GB（1000 进制）"
        }
    }

    public var unitSystemDescription: String {
        isBinary ? "1024 进制（KiB / MiB / GiB）" : "1000 进制（KB / MB / GB）"
    }
}

public enum TrafficFormatter {
    private static let binaryUnits = ["B", "KiB", "MiB", "GiB", "TiB"]
    private static let decimalUnits = ["B", "KB", "MB", "GB", "TB"]

    public static func formatBytes(
        _ bytes: Int64,
        mode: ByteUnitMode = .autoDecimal,
        compact: Bool = false
    ) -> String {
        let clamped = max(0, bytes)
        let value = Double(clamped)
        switch mode {
        case .autoBinary:
            return formatAuto(value, base: 1024.0, units: binaryUnits, compact: compact)
        case .autoDecimal:
            return formatAuto(value, base: 1000.0, units: decimalUnits, compact: compact)
        case .megabytes:
            let mib = value / (1024.0 * 1024.0)
            return compact ? String(format: "%.1fMiB", mib) : String(format: "%.2f MiB", mib)
        case .gigabytes:
            let gib = value / (1024.0 * 1024.0 * 1024.0)
            return compact ? String(format: "%.2fGiB", gib) : String(format: "%.3f GiB", gib)
        case .decimalMegabytes:
            let mb = value / (1000.0 * 1000.0)
            return compact ? String(format: "%.1fMB", mb) : String(format: "%.2f MB", mb)
        case .decimalGigabytes:
            let gb = value / (1000.0 * 1000.0 * 1000.0)
            return compact ? String(format: "%.2fGB", gb) : String(format: "%.3f GB", gb)
        }
    }

    public static func formatSpeed(
        _ bytesPerSecond: Double,
        mode: ByteUnitMode = .autoDecimal,
        compact: Bool = false
    ) -> String {
        let clamped = max(0.0, bytesPerSecond.isFinite ? bytesPerSecond : 0.0)
        let base = mode.base
        let units = mode.isBinary ? binaryUnits : decimalUnits

        if clamped < base {
            let rounded = Int(clamped.rounded())
            return compact ? "\(rounded)B/s" : "\(rounded) B/s"
        }

        var scaled = clamped
        var unitIndex = 0
        while scaled >= base && unitIndex < units.count - 1 {
            scaled /= base
            unitIndex += 1
        }

        let number: String
        if scaled >= 100 {
            number = String(format: "%.0f", scaled)
        } else if scaled >= 10 {
            number = String(format: "%.1f", scaled)
        } else {
            number = String(format: compact ? "%.1f" : "%.2f", scaled)
        }

        return compact ? "\(number)\(units[unitIndex])/s" : "\(number) \(units[unitIndex])/s"
    }

    public static func formatPercentage(_ ratio: Double) -> String {
        let pct = max(0.0, min(1.0, ratio.isFinite ? ratio : 0.0)) * 100.0
        if pct > 0 && pct < 0.1 {
            return "<0.1%"
        }
        return String(format: "%.1f%%", pct)
    }

    public static func formatDelta(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return "无上期对比" }
        let pct = ratio * 100.0
        if abs(pct) < 0.05 {
            return "0.0%"
        }
        let sign = pct > 0 ? "+" : ""
        if abs(pct) >= 1000 {
            return "\(sign)>999%"
        }
        return String(format: "%@%.1f%%", sign, pct)
    }

    public static func formatStaleDuration(_ ageSeconds: TimeInterval) -> String {
        let totalMinutes = max(1, Int((ageSeconds / 60.0).rounded(.down)))
        if totalMinutes < 60 {
            return "\(totalMinutes) 分钟前"
        }
        let hours = totalMinutes / 60
        let remMins = totalMinutes % 60
        if hours < 24 {
            return remMins > 0 ? "\(hours) 小时 \(remMins) 分钟前" : "\(hours) 小时前"
        }
        let days = hours / 24
        return "\(days) 天前"
    }

    private static func formatAuto(_ value: Double, base: Double, units: [String], compact: Bool) -> String {
        if value < base {
            let rounded = Int64(value.rounded())
            return compact ? "\(rounded)B" : "\(rounded) B"
        }
        var scaled = value
        var index = 0
        while scaled >= base && index < units.count - 1 {
            scaled /= base
            index += 1
        }
        let number: String
        if scaled >= 100 {
            number = String(format: compact ? "%.0f" : "%.1f", scaled)
        } else if scaled >= 10 {
            number = String(format: compact ? "%.1f" : "%.2f", scaled)
        } else {
            number = String(format: compact ? "%.1f" : "%.2f", scaled)
        }
        return compact ? "\(number)\(units[index])" : "\(number) \(units[index])"
    }
}

// MARK: - Core Traffic Totals & Ranges

public struct TrafficTotals: Equatable, Hashable, Codable, Sendable {
    public var upload: Int64
    public var download: Int64

    public var total: Int64 { upload + download }

    public static let zero = TrafficTotals(upload: 0, download: 0)

    public init(upload: Int64 = 0, download: Int64 = 0) {
        self.upload = max(0, upload)
        self.download = max(0, download)
    }

    public static func + (lhs: TrafficTotals, rhs: TrafficTotals) -> TrafficTotals {
        TrafficTotals(upload: lhs.upload + rhs.upload, download: lhs.download + rhs.download)
    }

    public static func deltaRatio(current: Int64, previous: Int64) -> Double? {
        guard previous > 0 else { return nil }
        return Double(current - previous) / Double(previous)
    }
}

public enum TimeRangePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case today
    case yesterday
    case last7Days
    case last30Days
    case thisMonth
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return "今日"
        case .yesterday: return "昨日"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .thisMonth: return "本月"
        case .custom: return "自定义"
        }
    }
}

public enum ChartGranularity: String, CaseIterable, Identifiable, Codable, Sendable {
    case minute
    case hour
    case day

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .minute: return "分钟"
        case .hour: return "小时"
        case .day: return "天"
        }
    }
}

public struct TimeWindow: Equatable, Hashable, Sendable {
    public let preset: TimeRangePreset
    public let start: Date
    public let end: Date
    public let previousStart: Date
    public let previousEnd: Date
    public let label: String
    public let previousLabel: String
    public let recommendedGranularity: ChartGranularity

    public var startEpoch: Int64 { Int64(start.timeIntervalSince1970) }
    public var endEpoch: Int64 { Int64(end.timeIntervalSince1970) }
    public var previousStartEpoch: Int64 { Int64(previousStart.timeIntervalSince1970) }
    public var previousEndEpoch: Int64 { Int64(previousEnd.timeIntervalSince1970) }

    public init(
        preset: TimeRangePreset,
        start: Date,
        end: Date,
        previousStart: Date,
        previousEnd: Date,
        label: String,
        previousLabel: String,
        recommendedGranularity: ChartGranularity
    ) {
        self.preset = preset
        self.start = start
        self.end = end
        self.previousStart = previousStart
        self.previousEnd = previousEnd
        self.label = label
        self.previousLabel = previousLabel
        self.recommendedGranularity = recommendedGranularity
    }

    public static func make(
        preset: TimeRangePreset,
        now: Date = Date(),
        customStart: Date? = nil,
        customEnd: Date? = nil,
        calendar: Calendar = .current
    ) -> TimeWindow {
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)!

        switch preset {
        case .today:
            let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)!
            return TimeWindow(
                preset: .today,
                start: startOfToday,
                end: startOfTomorrow,
                previousStart: startOfYesterday,
                previousEnd: startOfToday,
                label: "今日",
                previousLabel: "较昨日全天",
                recommendedGranularity: .minute
            )
        case .yesterday:
            let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)!
            let startOfTwoDaysAgo = calendar.date(byAdding: .day, value: -2, to: startOfToday)!
            return TimeWindow(
                preset: .yesterday,
                start: startOfYesterday,
                end: startOfToday,
                previousStart: startOfTwoDaysAgo,
                previousEnd: startOfYesterday,
                label: "昨日",
                previousLabel: "较前日",
                recommendedGranularity: .hour
            )
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: startOfToday)!
            let prevStart = calendar.date(byAdding: .day, value: -7, to: start)!
            return TimeWindow(
                preset: .last7Days,
                start: start,
                end: startOfTomorrow,
                previousStart: prevStart,
                previousEnd: start,
                label: "近 7 天",
                previousLabel: "较前 7 天",
                recommendedGranularity: .day
            )
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: startOfToday)!
            let prevStart = calendar.date(byAdding: .day, value: -30, to: start)!
            return TimeWindow(
                preset: .last30Days,
                start: start,
                end: startOfTomorrow,
                previousStart: prevStart,
                previousEnd: start,
                label: "近 30 天",
                previousLabel: "较前 30 天",
                recommendedGranularity: .day
            )
        case .thisMonth:
            let comps = calendar.dateComponents([.year, .month], from: startOfToday)
            let monthStart = calendar.date(from: comps)!
            let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart)!
            let prevMonthStart = calendar.date(byAdding: .month, value: -1, to: monthStart)!
            return TimeWindow(
                preset: .thisMonth,
                start: monthStart,
                end: nextMonthStart,
                previousStart: prevMonthStart,
                previousEnd: monthStart,
                label: "本月",
                previousLabel: "较上月",
                recommendedGranularity: .day
            )
        case .custom:
            let rawStart = customStart ?? startOfToday
            let rawEnd = customEnd ?? startOfToday
            let normalizedStart = calendar.startOfDay(for: min(rawStart, rawEnd))
            let normalizedEndDay = calendar.startOfDay(for: max(rawStart, rawEnd))
            let endExclusive = calendar.date(byAdding: .day, value: 1, to: normalizedEndDay)!
            let daySpan = max(1, calendar.dateComponents([.day], from: normalizedStart, to: endExclusive).day ?? 1)
            let prevStart = calendar.date(byAdding: .day, value: -daySpan, to: normalizedStart)!
            let recommended: ChartGranularity
            if daySpan == 1 {
                let ageHours = now.timeIntervalSince(normalizedStart) / 3600.0
                recommended = ageHours <= 46.0 ? .minute : .hour
            } else if daySpan <= 3 {
                recommended = .hour
            } else {
                recommended = .day
            }
            return TimeWindow(
                preset: .custom,
                start: normalizedStart,
                end: endExclusive,
                previousStart: prevStart,
                previousEnd: normalizedStart,
                label: "自定义（\(daySpan) 天）",
                previousLabel: "较前 \(daySpan) 天",
                recommendedGranularity: recommended
            )
        }
    }
}

// MARK: - Series & Rankings

public struct TrafficBucketPoint: Identifiable, Equatable, Hashable, Sendable {
    /// Day bars cover a civil day; line charts snap to the closest timestamp.
    public static func hit(at date: Date, in series: [Self], granularity: ChartGranularity,
                           calendar: Calendar = .current) -> Self? {
        guard !series.isEmpty else { return nil }
        let target = granularity == .day ? calendar.startOfDay(for: date) : date
        var low = 0
        var high = series.count
        while low < high {
            let mid = low + (high - low) / 2
            if series[mid].timestamp < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if granularity == .day {
            return low < series.count && series[low].timestamp == target ? series[low] : nil
        }
        if low == 0 { return series.first }
        if low == series.count { return series.last }
        let before = series[low - 1], after = series[low]
        return date.timeIntervalSince(before.timestamp) <= after.timestamp.timeIntervalSince(date) ? before : after
    }

    public var id: Int64 { Int64(timestamp.timeIntervalSince1970) }
    public let timestamp: Date
    public let upload: Int64
    public let download: Int64
    public var total: Int64 { upload + download }

    public init(timestamp: Date, upload: Int64, download: Int64) {
        self.timestamp = timestamp
        self.upload = max(0, upload)
        self.download = max(0, download)
    }
}

public struct AppTrafficRow: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { processName }
    public let processName: String
    public let displayName: String
    public let lastPath: String?
    public let upload: Int64
    public let download: Int64
    public let share: Double
    public var total: Int64 { upload + download }

    public init(
        processName: String,
        displayName: String,
        lastPath: String?,
        upload: Int64,
        download: Int64,
        share: Double
    ) {
        self.processName = processName
        self.displayName = displayName
        self.lastPath = lastPath
        self.upload = max(0, upload)
        self.download = max(0, download)
        self.share = max(0, min(1, share))
    }
}

public struct NodeTrafficRow: Identifiable, Equatable, Hashable, Sendable {
    public var id: Int64 { profileId }
    public let profileId: Int64
    public let name: String
    public let displayName: String
    public let groupName: String
    public let type: String
    public let isDirect: Bool
    public let upload: Int64
    public let download: Int64
    public let share: Double
    public var total: Int64 { upload + download }

    public init(
        profileId: Int64,
        name: String,
        displayName: String,
        groupName: String,
        type: String,
        isDirect: Bool,
        upload: Int64,
        download: Int64,
        share: Double
    ) {
        self.profileId = profileId
        self.name = name
        self.displayName = displayName
        self.groupName = groupName
        self.type = type
        self.isDirect = isDirect
        self.upload = max(0, upload)
        self.download = max(0, download)
        self.share = max(0, min(1, share))
    }
}

public enum AppSortOrder: String, CaseIterable, Identifiable, Sendable {
    case totalDesc = "total_desc"
    case downloadDesc = "down_desc"
    case uploadDesc = "up_desc"
    case nameAsc = "name_asc"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .totalDesc: return "按总流量"
        case .downloadDesc: return "按下载"
        case .uploadDesc: return "按上传"
        case .nameAsc: return "按名称"
        }
    }
}

// MARK: - Coverage, Health & Summaries

public struct DatabaseCoverage: Equatable, Hashable, Sendable {
    public let earliestTimestamp: Date?
    public let latestTimestamp: Date?
    public let minuteEarliest: Date?
    public let minuteLatest: Date?
    public let hourEarliest: Date?
    public let hourLatest: Date?
    public let configMinuteRows: Int
    public let configHourRows: Int
    public let appMinuteRows: Int
    public let appHourRows: Int
    public let journalMode: String

    public var isEmpty: Bool {
        configMinuteRows == 0 && configHourRows == 0 && appMinuteRows == 0 && appHourRows == 0
    }

    public init(
        earliestTimestamp: Date?,
        latestTimestamp: Date?,
        minuteEarliest: Date?,
        minuteLatest: Date?,
        hourEarliest: Date?,
        hourLatest: Date?,
        configMinuteRows: Int,
        configHourRows: Int,
        appMinuteRows: Int,
        appHourRows: Int,
        journalMode: String
    ) {
        self.earliestTimestamp = earliestTimestamp
        self.latestTimestamp = latestTimestamp
        self.minuteEarliest = minuteEarliest
        self.minuteLatest = minuteLatest
        self.hourEarliest = hourEarliest
        self.hourLatest = hourLatest
        self.configMinuteRows = configMinuteRows
        self.configHourRows = configHourRows
        self.appMinuteRows = appMinuteRows
        self.appHourRows = appHourRows
        self.journalMode = journalMode
    }
}

public enum DatabaseHealth: Equatable, Sendable {
    case connected(DatabaseCoverage)
    case missingFile(path: String)
    case permissionDenied(path: String)
    case schemaInvalid(detail: String)
    case unavailable(detail: String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var shortLabel: String {
        switch self {
        case .connected: return "只读连接正常"
        case .missingFile: return "未找到数据库"
        case .permissionDenied: return "权限不足"
        case .schemaInvalid: return "表结构不兼容"
        case .unavailable: return "数据库暂不可用"
        }
    }

    public var detailMessage: String {
        switch self {
        case .connected(let cov):
            return "只读模式（\(cov.journalMode.uppercased())），共 \(cov.configMinuteRows + cov.configHourRows) 条节点记录、\(cov.appMinuteRows + cov.appHourRows) 条应用记录"
        case .missingFile(let path):
            return "未在路径找到 Throne 统计数据库：\(path)"
        case .permissionDenied(let path):
            return "无读取权限，请检查文件权限或重新选择数据库：\(path)"
        case .schemaInvalid(let detail):
            return "数据库缺少必要表或结构异常：\(detail)"
        case .unavailable(let detail):
            return "无法读取统计数据库（可能被临时占用或损坏）：\(detail)"
        }
    }
}

public struct LatestMinuteProxyRate: Equatable, Sendable {
    public let bucketStart: Date
    public let uploadBytes: Int64
    public let downloadBytes: Int64
    public var avgUploadBytesPerSec: Double { Double(uploadBytes) / 60.0 }
    public var avgDownloadBytesPerSec: Double { Double(downloadBytes) / 60.0 }
    public var totalBytes: Int64 { uploadBytes + downloadBytes }

    public init(bucketStart: Date, uploadBytes: Int64, downloadBytes: Int64) {
        self.bucketStart = bucketStart
        self.uploadBytes = max(0, uploadBytes)
        self.downloadBytes = max(0, downloadBytes)
    }
}

public enum ProxyMinuteRateState: Equatable, Sendable {
    /// Fresh proxy traffic within the configured freshness window with non-zero bytes.
    case active(LatestMinuteProxyRate)
    /// Fresh minute window observed with zero proxy bytes (either explicit zero row or Direct-only recent minute).
    case zeroTraffic(bucketStart: Date)
    /// Only expired historical proxy data exists (older than freshness window); must not be shown as current rate.
    case historical(LatestMinuteProxyRate, ageSeconds: TimeInterval)
    /// Unavailable (database disconnected, query failure, or no proxy minute data exists).
    case unavailable(reason: String)

    public var activeRate: LatestMinuteProxyRate? {
        if case .active(let rate) = self { return rate }
        return nil
    }
}

public struct QuickPanelSummary: Equatable, Sendable {
    public let sourcePath: String
    public let today: TrafficTotals
    public let yesterday: TrafficTotals
    public let last7Days: TrafficTotals
    public let thisMonth: TrafficTotals
    public let todayTopApps: [AppTrafficRow]
    public let latestMinuteRate: LatestMinuteProxyRate?
    public let proxyMinuteRateState: ProxyMinuteRateState
    public let coverage: DatabaseCoverage
    public let fetchedAt: Date

    public init(
        sourcePath: String = "",
        today: TrafficTotals,
        yesterday: TrafficTotals,
        last7Days: TrafficTotals,
        thisMonth: TrafficTotals,
        todayTopApps: [AppTrafficRow],
        latestMinuteRate: LatestMinuteProxyRate?,
        proxyMinuteRateState: ProxyMinuteRateState,
        coverage: DatabaseCoverage,
        fetchedAt: Date
    ) {
        self.sourcePath = sourcePath
        self.today = today
        self.yesterday = yesterday
        self.last7Days = last7Days
        self.thisMonth = thisMonth
        self.todayTopApps = todayTopApps
        self.latestMinuteRate = latestMinuteRate
        self.proxyMinuteRateState = proxyMinuteRateState
        self.coverage = coverage
        self.fetchedAt = fetchedAt
    }
}

public struct AnalyticsReport: Equatable, Sendable {
    public let sourcePath: String
    public let window: TimeWindow
    public let requestedGranularity: ChartGranularity
    public let effectiveGranularity: ChartGranularity
    public let granularityFallbackReason: String?
    public let timezoneLimitationNote: String?
    public let totals: TrafficTotals
    public let previousTotals: TrafficTotals
    public let directTotals: TrafficTotals
    public let appDimensionTotals: TrafficTotals
    public let series: [TrafficBucketPoint]
    public let apps: [AppTrafficRow]
    public let nodes: [NodeTrafficRow]
    public let coverage: DatabaseCoverage
    public let fetchedAt: Date

    public var totalDeltaRatio: Double? {
        TrafficTotals.deltaRatio(current: totals.total, previous: previousTotals.total)
    }
    public var uploadDeltaRatio: Double? {
        TrafficTotals.deltaRatio(current: totals.upload, previous: previousTotals.upload)
    }
    public var downloadDeltaRatio: Double? {
        TrafficTotals.deltaRatio(current: totals.download, previous: previousTotals.download)
    }

    public init(
        sourcePath: String = "",
        window: TimeWindow,
        requestedGranularity: ChartGranularity,
        effectiveGranularity: ChartGranularity,
        granularityFallbackReason: String?,
        timezoneLimitationNote: String? = nil,
        totals: TrafficTotals,
        previousTotals: TrafficTotals,
        directTotals: TrafficTotals = .zero,
        appDimensionTotals: TrafficTotals,
        series: [TrafficBucketPoint],
        apps: [AppTrafficRow],
        nodes: [NodeTrafficRow],
        coverage: DatabaseCoverage,
        fetchedAt: Date
    ) {
        self.sourcePath = sourcePath
        self.window = window
        self.requestedGranularity = requestedGranularity
        self.effectiveGranularity = effectiveGranularity
        self.granularityFallbackReason = granularityFallbackReason
        self.timezoneLimitationNote = timezoneLimitationNote
        self.totals = totals
        self.previousTotals = previousTotals
        self.directTotals = directTotals
        self.appDimensionTotals = appDimensionTotals
        self.series = series
        self.apps = apps
        self.nodes = nodes
        self.coverage = coverage
        self.fetchedAt = fetchedAt
    }
}

// MARK: - System & Runtime Status

public struct SystemProxyStatus: Equatable, Sendable {
    public let httpEnabled: Bool
    public let httpHost: String?
    public let httpPort: Int?
    public let httpsEnabled: Bool
    public let httpsHost: String?
    public let httpsPort: Int?
    public let socksEnabled: Bool
    public let socksHost: String?
    public let socksPort: Int?

    public var isAnyEnabled: Bool { httpEnabled || httpsEnabled || socksEnabled }

    public var endpointSummary: String {
        var parts: [String] = []
        if httpEnabled, let host = httpHost, let port = httpPort {
            parts.append("HTTP \(host):\(port)")
        }
        if httpsEnabled, let host = httpsHost, let port = httpsPort {
            let label = "HTTPS \(host):\(port)"
            if !parts.contains(label) { parts.append(label) }
        }
        if socksEnabled, let host = socksHost, let port = socksPort {
            parts.append("SOCKS \(host):\(port)")
        }
        return parts.isEmpty ? "未开启系统代理" : parts.joined(separator: " · ")
    }

    public static let disabled = SystemProxyStatus(
        httpEnabled: false, httpHost: nil, httpPort: nil,
        httpsEnabled: false, httpsHost: nil, httpsPort: nil,
        socksEnabled: false, socksHost: nil, socksPort: nil
    )

    public init(
        httpEnabled: Bool, httpHost: String?, httpPort: Int?,
        httpsEnabled: Bool, httpsHost: String?, httpsPort: Int?,
        socksEnabled: Bool, socksHost: String?, socksPort: Int?
    ) {
        self.httpEnabled = httpEnabled
        self.httpHost = httpHost
        self.httpPort = httpPort
        self.httpsEnabled = httpsEnabled
        self.httpsHost = httpsHost
        self.httpsPort = httpsPort
        self.socksEnabled = socksEnabled
        self.socksHost = socksHost
        self.socksPort = socksPort
    }
}

public struct ThroneRuntimeStatus: Equatable, Sendable {
    public let isGuiRunning: Bool
    public let isCoreRunning: Bool
    public let guiPid: Int32?
    public let corePid: Int32?
    public let realtimeAPIAvailable: Bool
    public let realtimeAPINote: String

    public var isRunning: Bool { isGuiRunning || isCoreRunning }

    public var statusText: String {
        if isGuiRunning && isCoreRunning {
            return "Throne 运行中"
        } else if isCoreRunning {
            return "ThroneCore 运行中"
        } else if isGuiRunning {
            return "Throne 界面已启动（核心未运行）"
        } else {
            return "Throne 未运行"
        }
    }

    public static let notRunning = ThroneRuntimeStatus(
        isGuiRunning: false,
        isCoreRunning: false,
        guiPid: nil,
        corePid: nil,
        realtimeAPIAvailable: false,
        realtimeAPINote: "Throne 未开放非特权本地实时统计接口，代理流量按 SQLite 分钟级统计"
    )

    public init(
        isGuiRunning: Bool,
        isCoreRunning: Bool,
        guiPid: Int32?,
        corePid: Int32?,
        realtimeAPIAvailable: Bool,
        realtimeAPINote: String
    ) {
        self.isGuiRunning = isGuiRunning
        self.isCoreRunning = isCoreRunning
        self.guiPid = guiPid
        self.corePid = corePid
        self.realtimeAPIAvailable = realtimeAPIAvailable
        self.realtimeAPINote = realtimeAPINote
    }
}

public struct SpeedSample: Identifiable, Equatable, Sendable {
    public var id: Double { timestamp.timeIntervalSince1970 }
    public let timestamp: Date
    public let uploadBytesPerSec: Double
    public let downloadBytesPerSec: Double
    public let activeInterfaces: [String]

    public init(
        timestamp: Date,
        uploadBytesPerSec: Double,
        downloadBytesPerSec: Double,
        activeInterfaces: [String]
    ) {
        self.timestamp = timestamp
        self.uploadBytesPerSec = max(0, uploadBytesPerSec)
        self.downloadBytesPerSec = max(0, downloadBytesPerSec)
        self.activeInterfaces = activeInterfaces
    }
}

// MARK: - Profile Classification & Reconciliation Planning

public enum ProfileClassification: String, Equatable, Hashable, Codable, Sendable {
    case proxy = "PROXY"
    case direct = "DIRECT"
}

public struct ProfileMetaAuditRow: Equatable, Hashable, Sendable {
    public let profileId: Int64
    public let name: String
    public let type: String
    public let classification: ProfileClassification

    public init(profileId: Int64, name: String, type: String, classification: ProfileClassification) {
        self.profileId = profileId
        self.name = name
        self.type = type
        self.classification = classification
    }
}

public struct ReconciliationWindowSpec: Equatable, Hashable, Sendable {
    public let name: String
    public let start: Date
    public let end: Date
    public let granularity: ChartGranularity
    public let origin: String

    public var startEpoch: Int64 { Int64(start.timeIntervalSince1970) }
    public var endEpoch: Int64 { Int64(end.timeIntervalSince1970) }

    public init(name: String, start: Date, end: Date, granularity: ChartGranularity, origin: String) {
        self.name = name
        self.start = start
        self.end = end
        self.granularity = granularity
        self.origin = origin
    }
}

public enum ReconciliationWindowPlanner {
    public static func fixedRegressionWindows(calendar: Calendar = .current) -> [ReconciliationWindowSpec] {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.calendar = calendar
        df.timeZone = calendar.timeZone

        let defs: [(String, String, String, ChartGranularity)] = [
            ("fixed_yesterday_2026_12_25", "2026-12-25 00:00:00", "2026-12-26 00:00:00", .hour),
            ("fixed_archive_boundary_2026_12_24", "2026-12-24 00:00:00", "2026-12-25 00:00:00", .hour),
            ("fixed_last_7_days_2026_12_19_26", "2026-12-19 00:00:00", "2026-12-26 00:00:00", .day),
            ("fixed_nov_2026_11_19_to_12_01", "2026-11-19 00:00:00", "2026-12-01 00:00:00", .day),
            ("fixed_dec_01_to_dec_26", "2026-12-01 00:00:00", "2026-12-26 00:00:00", .day)
        ]
        return defs.compactMap { name, s, e, gran in
            guard let start = df.date(from: s), let end = df.date(from: e), start < end else { return nil }
            return ReconciliationWindowSpec(name: name, start: start, end: end, granularity: gran, origin: "fixed")
        }
    }

    /// Builds dynamic reconciliation windows directly from database coverage.
    /// When the DB appears live (latest timestamp within 5 minutes of `now`), prefers completed
    /// historical windows ending at `startOfDay(now)` to avoid live-write drift during reconciliation,
    /// falling back to a frozen minute cutoff if all data resides inside today.
    public static func dynamicWindows(
        from coverage: DatabaseCoverage,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ReconciliationWindowSpec] {
        guard let earliest = coverage.earliestTimestamp, let latest = coverage.latestTimestamp else {
            return []
        }

        let startOfToday = calendar.startOfDay(for: now)
        let isLiveDB = abs(now.timeIntervalSince(latest)) <= 300.0
        let latestDayStart = calendar.startOfDay(for: latest)
        let earliestDayStart = calendar.startOfDay(for: earliest)
        let latestDayEnd = calendar.date(byAdding: .day, value: 1, to: latestDayStart) ?? latest.addingTimeInterval(3600)

        var specs: [ReconciliationWindowSpec] = []

        if isLiveDB && earliest < startOfToday {
            // Completed yesterday (frozen, no live writes)
            if let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: startOfToday) {
                specs.append(ReconciliationWindowSpec(
                    name: "dynamic_last_completed_day",
                    start: yesterdayStart,
                    end: startOfToday,
                    granularity: .hour,
                    origin: "dynamic"
                ))
            }
            // Archive boundary day (day containing latest hour bucket, if before today)
            if let hrLatest = coverage.hourLatest {
                let boundaryDay = calendar.startOfDay(for: hrLatest)
                if let boundaryEnd = calendar.date(byAdding: .day, value: 1, to: boundaryDay),
                   boundaryEnd <= startOfToday {
                    specs.append(ReconciliationWindowSpec(
                        name: "dynamic_archive_boundary_day",
                        start: boundaryDay,
                        end: boundaryEnd,
                        granularity: .hour,
                        origin: "dynamic"
                    ))
                }
            }
            // Completed last 7 days
            if let sevenDaysStart = calendar.date(byAdding: .day, value: -7, to: startOfToday) {
                specs.append(ReconciliationWindowSpec(
                    name: "dynamic_last_7_completed_days",
                    start: sevenDaysStart,
                    end: startOfToday,
                    granularity: .day,
                    origin: "dynamic"
                ))
            }
            // All completed history
            specs.append(ReconciliationWindowSpec(
                name: "dynamic_all_completed_history",
                start: earliestDayStart,
                end: startOfToday,
                granularity: .day,
                origin: "dynamic"
            ))
        } else {
            // Static/synthetic DB or DB with data only inside today
            let frozenEnd: Date
            if isLiveDB {
                let cutoffEpoch = (Int64(now.timeIntervalSince1970) / 60) * 60 - 60
                let earliestEpoch = (Int64(earliest.timeIntervalSince1970) / 60) * 60
                frozenEnd = Date(timeIntervalSince1970: Double(max(cutoffEpoch, earliestEpoch + 60)))
            } else {
                frozenEnd = latestDayEnd
            }

            if latestDayStart < frozenEnd {
                specs.append(ReconciliationWindowSpec(
                    name: "dynamic_latest_day",
                    start: latestDayStart,
                    end: frozenEnd,
                    granularity: .hour,
                    origin: "dynamic"
                ))
            }

            if let hrLatest = coverage.hourLatest {
                let boundaryDay = calendar.startOfDay(for: hrLatest)
                if let boundaryEnd = calendar.date(byAdding: .day, value: 1, to: boundaryDay) {
                    let clampedEnd = min(boundaryEnd, frozenEnd)
                    if boundaryDay < clampedEnd {
                        specs.append(ReconciliationWindowSpec(
                            name: "dynamic_archive_boundary_day",
                            start: boundaryDay,
                            end: clampedEnd,
                            granularity: .hour,
                            origin: "dynamic"
                        ))
                    }
                }
            }

            if earliestDayStart < frozenEnd {
                specs.append(ReconciliationWindowSpec(
                    name: "dynamic_full_coverage",
                    start: earliestDayStart,
                    end: frozenEnd,
                    granularity: .day,
                    origin: "dynamic"
                ))
            }
        }

        // Deduplicate identical (startEpoch, endEpoch, granularity) windows while preserving order
        var seen = Set<String>()
        return specs.filter { spec in
            let key = "\(spec.startEpoch)|\(spec.endEpoch)|\(spec.granularity.rawValue)"
            return seen.insert(key).inserted
        }
    }

    public static func parseDate(_ raw: String, calendar: Calendar = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let epoch = Int64(trimmed) {
            return Date(timeIntervalSince1970: Double(epoch))
        }
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"]
        let df = DateFormatter()
        df.calendar = calendar
        df.timeZone = calendar.timeZone
        for fmt in formats {
            df.dateFormat = fmt
            if let parsed = df.date(from: trimmed) {
                return parsed
            }
        }
        return nil
    }
}
