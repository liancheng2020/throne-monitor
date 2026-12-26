import Foundation
import Observation

@MainActor
@Observable
public final class AppSettings {
    public enum Keys {
        public static let launchAtLogin = "tm.launchAtLogin"
        public static let showTodayUsageInMenuBar = "tm.showTodayUsageInMenuBar"
        public static let compactMenuBar = "tm.compactMenuBar"
        public static let speedRefreshInterval = "tm.speedRefreshInterval"
        public static let statsRefreshInterval = "tm.statsRefreshInterval"
        public static let unitMode = "tm.unitMode"
        public static let databasePath = "tm.databasePath"
    }

    public static let speedIntervalOptions: [Double] = [0.5, 1.0, 2.0, 3.0]
    public static let statsIntervalOptions: [Double] = [15.0, 30.0, 60.0]

    private let defaults: UserDefaults?

    public var launchAtLogin: Bool {
        didSet { defaults?.set(launchAtLogin, forKey: Keys.launchAtLogin) }
    }

    public var showTodayUsageInMenuBar: Bool {
        didSet { defaults?.set(showTodayUsageInMenuBar, forKey: Keys.showTodayUsageInMenuBar) }
    }

    public var compactMenuBar: Bool {
        didSet { defaults?.set(compactMenuBar, forKey: Keys.compactMenuBar) }
    }

    public var speedRefreshInterval: Double {
        didSet {
            let clamped = Self.clampSpeedInterval(speedRefreshInterval)
            if clamped != speedRefreshInterval {
                speedRefreshInterval = clamped
                return
            }
            defaults?.set(clamped, forKey: Keys.speedRefreshInterval)
        }
    }

    public var statsRefreshInterval: Double {
        didSet {
            let clamped = Self.clampStatsInterval(statsRefreshInterval)
            if clamped != statsRefreshInterval {
                statsRefreshInterval = clamped
                return
            }
            defaults?.set(clamped, forKey: Keys.statsRefreshInterval)
        }
    }

    public var unitMode: ByteUnitMode {
        didSet { defaults?.set(unitMode.rawValue, forKey: Keys.unitMode) }
    }

    public var databasePath: String {
        didSet { defaults?.set(databasePath, forKey: Keys.databasePath) }
    }

    public init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        guard let defaults else {
            launchAtLogin = false
            showTodayUsageInMenuBar = true
            compactMenuBar = false
            speedRefreshInterval = 1
            statsRefreshInterval = 30
            unitMode = .autoDecimal
            databasePath = DemoData.path
            return
        }

        self.launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false
        self.showTodayUsageInMenuBar = defaults.object(forKey: Keys.showTodayUsageInMenuBar) as? Bool ?? true
        self.compactMenuBar = defaults.object(forKey: Keys.compactMenuBar) as? Bool ?? false

        let savedSpeed = defaults.object(forKey: Keys.speedRefreshInterval) as? Double ?? 1.0
        self.speedRefreshInterval = Self.clampSpeedInterval(savedSpeed)

        let savedStats = defaults.object(forKey: Keys.statsRefreshInterval) as? Double ?? 30.0
        self.statsRefreshInterval = Self.clampStatsInterval(savedStats)

        if let rawUnit = defaults.string(forKey: Keys.unitMode),
           let parsedUnit = ByteUnitMode(rawValue: rawUnit) {
            self.unitMode = parsedUnit
        } else {
            self.unitMode = .autoDecimal
        }

        if let savedPath = defaults.string(forKey: Keys.databasePath),
           !savedPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.databasePath = savedPath
        } else {
            self.databasePath = ThroneStatsRepository.defaultDatabasePath
        }
    }

    public func resetDatabasePathToDefault() {
        databasePath = ThroneStatsRepository.defaultDatabasePath
    }

    public var expandedDatabasePath: String {
        ThroneStatsRepository.normalizePath(databasePath)
    }

    private static func clampSpeedInterval(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, 0.5), 10.0)
    }

    private static func clampStatsInterval(_ value: Double) -> Double {
        guard value.isFinite else { return 30.0 }
        return min(max(value, 5.0), 300.0)
    }
}
