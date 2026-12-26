import Foundation
import ThroneMonitorCore

private enum AuditMode: String {
    case all
    case dynamic
    case fixed
    case custom
}

@main
struct ThroneMonitorAuditCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("-h") || args.contains("--help") {
            printUsage()
            exit(0)
        }

        var dbPath = ThroneStatsRepository.defaultDatabasePath
        var diagnostics = false
        var explicitMode: AuditMode? = nil
        var fromRaw: String? = nil
        var toRaw: String? = nil
        var customGranularity: ChartGranularity? = nil
        var customWindowArgs: [String] = []

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--diagnostics":
                diagnostics = true
                i += 1
            case "--db":
                guard i + 1 < args.count else { failUsage("Missing value for --db") }
                dbPath = args[i + 1]
                i += 2
            case "--mode":
                guard i + 1 < args.count, let parsed = AuditMode(rawValue: args[i + 1].lowercased()) else {
                    failUsage("Invalid --mode value (expected all|dynamic|fixed|custom)")
                }
                explicitMode = parsed
                i += 2
            case "--from":
                guard i + 1 < args.count else { failUsage("Missing value for --from") }
                fromRaw = args[i + 1]
                i += 2
            case "--to":
                guard i + 1 < args.count else { failUsage("Missing value for --to") }
                toRaw = args[i + 1]
                i += 2
            case "--granularity":
                guard i + 1 < args.count, let g = ChartGranularity(rawValue: args[i + 1].lowercased()) else {
                    failUsage("Invalid --granularity value (expected minute|hour|day)")
                }
                customGranularity = g
                i += 2
            case "--window":
                guard i + 1 < args.count else { failUsage("Missing value for --window") }
                customWindowArgs.append(args[i + 1])
                i += 2
            default:
                failUsage("Unknown argument: \(arg)")
            }
        }

        let cal = Calendar.current
        var customSpecs: [ReconciliationWindowSpec] = []

        if fromRaw != nil || toRaw != nil {
            guard let fromStr = fromRaw, let toStr = toRaw,
                  let start = ReconciliationWindowPlanner.parseDate(fromStr, calendar: cal),
                  let end = ReconciliationWindowPlanner.parseDate(toStr, calendar: cal),
                  start < end else {
                failUsage("Both --from and --to must be valid dates with start < end")
            }
            let spanHours = end.timeIntervalSince(start) / 3600.0
            let gran = customGranularity ?? (spanHours > 72 ? .day : .hour)
            customSpecs.append(ReconciliationWindowSpec(
                name: "custom_\(sanitizeField(fromStr))_to_\(sanitizeField(toStr))",
                start: start,
                end: end,
                granularity: gran,
                origin: "custom"
            ))
        }

        for rawSpec in customWindowArgs {
            guard let parsed = parseWindowSpec(rawSpec, defaultGranularity: customGranularity, calendar: cal) else {
                failUsage("Invalid --window format: \(rawSpec). Expected name=START..END[:minute|hour|day]")
            }
            customSpecs.append(parsed)
        }

        let mode: AuditMode = explicitMode ?? (customSpecs.isEmpty ? .all : .custom)
        if (mode == .fixed || mode == .dynamic) && !customSpecs.isEmpty {
            failUsage("--mode \(mode.rawValue) cannot be combined with --from/--to or --window; use --mode all or custom")
        }
        if customGranularity != nil && customSpecs.isEmpty {
            failUsage("--granularity requires --from/--to or --window")
        }
        if mode == .custom && customSpecs.isEmpty {
            failUsage("--mode custom requires --from/--to or --window")
        }

        let repo = ThroneStatsRepository(databasePath: dbPath)
        let health = await repo.checkHealth()
        print("HEALTH: \(health.shortLabel) | \(health.detailMessage)")

        guard case .connected(let coverage) = health else {
            fputs("ERROR: Database is not connected: \(health.detailMessage)\n", stderr)
            exit(1)
        }

        // 1. Export all profiles & app classifications for independent verification.
        do {
            let profiles = try await repo.fetchProfileClassifications()
            print("PROFILE_HEADER|PROFILE_ID|NAME|TYPE|CLASSIFICATION")
            for p in profiles {
                let expected = ThroneStatsRepository.classifyProfile(profileId: p.profileId, type: p.type, name: p.name)
                guard p.classification == expected else {
                    fputs("ERROR: Profile classification mismatch for id \(p.profileId)\n", stderr)
                    exit(1)
                }
                let name = diagnostics ? sanitizeField(p.name) : ""
                let type = diagnostics ? sanitizeField(p.type) : ""
                print("PROFILE|\(p.profileId)|\(name)|\(type)|\(p.classification.rawValue)")
            }
        } catch {
            fputs("ERROR: Failed to fetch profile classifications: \(error)\n", stderr)
            exit(1)
        }

        // 2. Assemble target reconciliation windows.
        var windows: [ReconciliationWindowSpec] = []
        let now = Date()
        switch mode {
        case .all:
            windows.append(contentsOf: ReconciliationWindowPlanner.dynamicWindows(from: coverage, now: now, calendar: cal))
            windows.append(contentsOf: ReconciliationWindowPlanner.fixedRegressionWindows(calendar: cal))
            windows.append(contentsOf: customSpecs)
        case .dynamic:
            windows.append(contentsOf: ReconciliationWindowPlanner.dynamicWindows(from: coverage, now: now, calendar: cal))
        case .fixed:
            windows.append(contentsOf: ReconciliationWindowPlanner.fixedRegressionWindows(calendar: cal))
        case .custom:
            windows.append(contentsOf: customSpecs)
        }

        print("WINDOW_HEADER|NAME|ORIGIN|START_EPOCH|END_EPOCH|GRANULARITY|ROW_COUNT|PROXY_UP|PROXY_DOWN|PROXY_TOTAL|SERIES_UP|SERIES_DOWN|NODES_UP|NODES_DOWN|NODES_DIRECT_CNT|NODE_IDS|DIRECT_UP|DIRECT_DOWN|DIRECT_TOTAL|APP_UP|APP_DOWN|APP_TOTAL|HAS_VALID_SAMPLE")

        var validWindows = 0
        var emptyWindows = 0

        for spec in windows {
            let startEpoch = spec.startEpoch
            let endEpoch = spec.endEpoch
            let prevStart = cal.date(byAdding: .day, value: -1, to: spec.start) ?? spec.start.addingTimeInterval(-86400)
            let window = TimeWindow(
                preset: .custom,
                start: spec.start,
                end: spec.end,
                previousStart: prevStart,
                previousEnd: spec.start,
                label: spec.name,
                previousLabel: "prev",
                recommendedGranularity: spec.granularity
            )
            do {
                let rowCount = try await repo.fetchWindowRowCount(startEpoch: startEpoch, endEpoch: endEpoch)
                let report = try await repo.fetchAnalyticsReport(
                    window: window,
                    requestedGranularity: spec.granularity,
                    now: spec.end,
                    calendar: cal
                )
                let seriesUp = report.series.reduce(Int64(0)) { $0 + $1.upload }
                let seriesDown = report.series.reduce(Int64(0)) { $0 + $1.download }
                let nodesUp = report.nodes.reduce(Int64(0)) { $0 + $1.upload }
                let nodesDown = report.nodes.reduce(Int64(0)) { $0 + $1.download }
                let nodesDirectCnt = report.nodes.filter {
                    $0.isDirect || ThroneStatsRepository.isDirectProfile(profileId: $0.profileId, type: $0.type, name: $0.name)
                }.count
                let nodeIds = report.nodes.map(\.profileId).sorted().map(String.init).joined(separator: ",")
                let directUp = report.directTotals.upload
                let directDown = report.directTotals.download
                let directTotal = directUp + directDown
                let appUp = report.appDimensionTotals.upload
                let appDown = report.appDimensionTotals.download
                let appTotal = appUp + appDown
                let hasValidSample = rowCount > 0 && (report.totals.total > 0 || directTotal > 0 || appTotal > 0)
                if hasValidSample {
                    validWindows += 1
                } else {
                    emptyWindows += 1
                }
                print("WINDOW|\(spec.name)|\(spec.origin)|\(startEpoch)|\(endEpoch)|\(spec.granularity.rawValue)|\(rowCount)|\(report.totals.upload)|\(report.totals.download)|\(report.totals.total)|\(seriesUp)|\(seriesDown)|\(nodesUp)|\(nodesDown)|\(nodesDirectCnt)|\(nodeIds)|\(directUp)|\(directDown)|\(directTotal)|\(appUp)|\(appDown)|\(appTotal)|\(hasValidSample ? 1 : 0)")
            } catch {
                fputs("ERROR: Query failed for \(spec.name): \(error)\n", stderr)
                exit(1)
            }
        }

        if diagnostics {
            let proxy = SystemProxyReader.readStatus()
            let throne = ThroneProcessDetector.detectStatus()
            let nics = SystemNetworkCounterReader().readCounters()
            print("PROXY: enabled=\(proxy.isAnyEnabled) summary=\(proxy.endpointSummary)")
            print("THRONE: \(throne.statusText) guiPid=\(String(describing: throne.guiPid)) corePid=\(String(describing: throne.corePid)) realtimeAPI=\(throne.realtimeAPIAvailable)")
            print("ACTIVE_NICS: \(nics.map { "\($0.name)(rx=\($0.rxBytes),tx=\($0.txBytes))" }.joined(separator: ", "))")
        }

        let auditStatus = validWindows > 0 ? "OK" : "INSUFFICIENT_DATA"
        print("AUDIT_SUMMARY|total_windows=\(windows.count)|valid_windows=\(validWindows)|empty_windows=\(emptyWindows)|status=\(auditStatus)")
        print("AUDIT_STATUS: \(auditStatus)")

        if validWindows == 0 {
            exit(2)
        }
    }

    private static func parseWindowSpec(
        _ raw: String,
        defaultGranularity: ChartGranularity?,
        calendar: Calendar
    ) -> ReconciliationWindowSpec? {
        guard let eqIdx = raw.firstIndex(of: "=") else { return nil }
        let name = String(raw[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let remainder = String(raw[raw.index(after: eqIdx)...])

        var rangePart = remainder
        var gran = defaultGranularity
        for suffix in [":minute", ":hour", ":day"] {
            if remainder.lowercased().hasSuffix(suffix) {
                rangePart = String(remainder.dropLast(suffix.count))
                gran = ChartGranularity(rawValue: String(suffix.dropFirst()))
                break
            }
        }

        let parts = rangePart.components(separatedBy: "..")
        guard parts.count == 2,
              let start = ReconciliationWindowPlanner.parseDate(parts[0], calendar: calendar),
              let end = ReconciliationWindowPlanner.parseDate(parts[1], calendar: calendar),
              start < end else {
            return nil
        }
        let resolvedGran = gran ?? (end.timeIntervalSince(start) > 72 * 3600 ? .day : .hour)
        return ReconciliationWindowSpec(
            name: sanitizeField(name),
            start: start,
            end: end,
            granularity: resolvedGran,
            origin: "custom"
        )
    }

    private static func sanitizeField(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "_")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: " ", with: "_")
    }

    private static func printUsage() {
        print("""
        Usage: ThroneMonitorAudit [options]
          --db <path>                                 Path to throne_stats.db
          --diagnostics                               Include private node names, types, proxy and network details (local only)
          --mode <all|dynamic|fixed|custom>           Window set to audit (default: all, or custom when --from/--to/--window passed)
                                                     Only all and custom accept custom windows.
          --from <YYYY-MM-DD[ HH:MM:SS]|epoch>        Custom start (inclusive)
          --to <YYYY-MM-DD[ HH:MM:SS]|epoch>          Custom end (exclusive)
          --granularity <minute|hour|day>             Granularity for custom window
          --window <name>=<start>..<end>[:gran]       Repeatable custom window
        Exit codes:
          0 = OK (at least one valid sample window)
          1 = Error
          2 = INSUFFICIENT_DATA (all audited windows empty)
        """)
    }

    private static func failUsage(_ message: String) -> Never {
        fputs("ERROR: \(message)\n", stderr)
        printUsage()
        exit(1)
    }
}
