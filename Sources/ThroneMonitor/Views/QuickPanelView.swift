import SwiftUI
import Charts
import ThroneMonitorCore

struct QuickPanelView: View {
    @Bindable var viewModel: MonitorViewModel
    let onOpenAnalytics: (TimeRangePreset?) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if !viewModel.throneStatus.isRunning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text("Throne 当前未运行，历史统计仍可离线查看")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
            }

            if !viewModel.databaseHealth.isConnected {
                DatabaseHealthBanner(
                    health: viewModel.databaseHealth,
                    onOpenSettings: onOpenSettings,
                    onRetry: { viewModel.refreshAllNow() }
                )
            }

            realtimeSpeedSection

            Divider()

            proxySummarySection

            Divider()

            topAppsSection

            Divider()

            footerSection
        }
        .padding(12)
        .frame(width: 356)
        .onAppear {
            viewModel.setQuickPanelVisible(true)
        }
        .onDisappear {
            viewModel.setQuickPanelVisible(false)
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "network.badge.shield.half.filled")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TrafficTheme.totalAccent)
                Text("Throne Monitor")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if viewModel.isLoadingQuickSummary {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.8)
                }
                Button {
                    viewModel.refreshAllNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("立即刷新统计")
            }

            HStack(spacing: 6) {
                StatusPill(
                    title: viewModel.throneStatus.statusText,
                    symbol: "bolt.shield",
                    isPositive: viewModel.throneStatus.isRunning,
                    tooltip: throneTooltip
                )
                StatusPill(
                    title: viewModel.systemProxyStatus.isAnyEnabled ? "系统代理已开启" : "系统代理未开启",
                    symbol: "globe",
                    isPositive: viewModel.systemProxyStatus.isAnyEnabled,
                    tooltip: viewModel.systemProxyStatus.endpointSummary
                )
                Spacer(minLength: 0)
            }
        }
    }

    private var throneTooltip: String {
        var lines = [viewModel.throneStatus.statusText]
        if let guiPid = viewModel.throneStatus.guiPid { lines.append("Throne PID: \(guiPid)") }
        if let corePid = viewModel.throneStatus.corePid { lines.append("ThroneCore PID: \(corePid)") }
        lines.append(viewModel.throneStatus.realtimeAPINote)
        return lines.joined(separator: "\n")
    }

    // MARK: - Real-time Speed (System NIC)

    private var realtimeSpeedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("全机实时网速")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !viewModel.currentSpeed.activeInterfaces.isEmpty {
                    Text(viewModel.currentSpeed.activeInterfaces.joined(separator: ", "))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("物理网卡 · 非代理单独速率")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 12) {
                speedReadout(
                    symbol: "arrow.up",
                    label: "上传",
                    value: TrafficFormatter.formatSpeed(viewModel.currentSpeed.uploadBytesPerSec, mode: viewModel.settings.unitMode),
                    color: TrafficTheme.uploadColor
                )
                speedReadout(
                    symbol: "arrow.down",
                    label: "下载",
                    value: TrafficFormatter.formatSpeed(viewModel.currentSpeed.downloadBytesPerSec, mode: viewModel.settings.unitMode),
                    color: TrafficTheme.downloadColor
                )
            }

            realtimeSparkline

            proxyMinuteRateRow
        }
    }

    @ViewBuilder
    private var proxyMinuteRateRow: some View {
        switch viewModel.currentProxyMinuteRateState {
        case .active(let latest):
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("代理分钟均值（\(DateFormatting.minuteShort.string(from: latest.bucketStart))）：")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("↑\(TrafficFormatter.formatSpeed(latest.avgUploadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(TrafficTheme.uploadColor)
                Text("↓\(TrafficFormatter.formatSpeed(latest.avgDownloadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(TrafficTheme.downloadColor)
                Spacer(minLength: 0)
            }
            .help(viewModel.throneStatus.realtimeAPINote)

        case .zeroTraffic(let bucketStart):
            HStack(spacing: 4) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("代理分钟均值（\(DateFormatting.minuteShort.string(from: bucketStart))）：\(TrafficFormatter.formatSpeed(0, mode: viewModel.settings.unitMode, compact: true))（近期零代理流量）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .help("最近一分钟内未产生代理节点流量（已排除 Direct 直连）")

        case .historical(let rate, _):
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "clock.badge.exclamationmark")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                    TimelineView(.everyMinute) { context in
                        let age = context.date.timeIntervalSince(rate.bucketStart)
                        Text("代理速率无近期数据 · 最近历史（\(DateFormatting.minuteShort.string(from: rate.bucketStart))，\(TrafficFormatter.formatStaleDuration(age))）")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text("历史分钟均值（已过期，非当前速率）：↑\(TrafficFormatter.formatSpeed(rate.avgUploadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))  ↓\(TrafficFormatter.formatSpeed(rate.avgDownloadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))")
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .help("该条代理记录已超过 3 分钟时效窗口，仅作历史参考，不作为当前代理速率展示")

        case .unavailable(let reason):
            HStack(spacing: 4) {
                Image(systemName: "slash.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Text("代理分钟均值：不可用（\(reason)）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .help(viewModel.throneStatus.realtimeAPINote)
        }
    }

    private func speedReadout(symbol: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(TrafficTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.5)
        )
    }

    private var realtimeSparkline: some View {
        let points = Array(viewModel.speedHistory.enumerated())
        return Group {
            if points.count >= 2 {
                Chart {
                    ForEach(points, id: \.offset) { idx, sample in
                        AreaMark(
                            x: .value("采样", idx),
                            y: .value("下载", sample.downloadBytesPerSec),
                            series: .value("类型", "下载")
                        )
                        .foregroundStyle(TrafficTheme.downloadColor.opacity(0.14))
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("采样", idx),
                            y: .value("下载", sample.downloadBytesPerSec),
                            series: .value("类型", "下载")
                        )
                        .foregroundStyle(TrafficTheme.downloadColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("采样", idx),
                            y: .value("上传", sample.uploadBytesPerSec),
                            series: .value("类型", "上传")
                        )
                        .foregroundStyle(TrafficTheme.uploadColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .frame(height: 44)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(TrafficTheme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.5)
                )
            } else {
                HStack {
                    Spacer()
                    Text("正在采样近期网速趋势…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(TrafficTheme.cardBackground)
                )
            }
        }
    }

    // MARK: - Proxy Summary (2x2 Grid)

    private var proxySummarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("代理流量统计")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("代理节点口径（已排除直连）· 只读 SQLite")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            let summary = viewModel.databaseHealth.isConnected ? viewModel.quickSummary : nil
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                summaryTile(title: "今日", totals: summary?.today, preset: .today)
                summaryTile(title: "昨日", totals: summary?.yesterday, preset: .yesterday)
                summaryTile(title: "近 7 天", totals: summary?.last7Days, preset: .last7Days)
                summaryTile(title: "本月", totals: summary?.thisMonth, preset: .thisMonth)
            }
        }
    }

    private func summaryTile(title: String, totals: TrafficTotals?, preset: TimeRangePreset) -> some View {
        Button {
            onOpenAnalytics(preset)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                if let totals {
                    Text(TrafficFormatter.formatBytes(totals.total, mode: viewModel.settings.unitMode))
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text("↑\(TrafficFormatter.formatBytes(totals.upload, mode: viewModel.settings.unitMode, compact: true))")
                            .foregroundStyle(TrafficTheme.uploadColor)
                        Text("↓\(TrafficFormatter.formatBytes(totals.download, mode: viewModel.settings.unitMode, compact: true))")
                            .foregroundStyle(TrafficTheme.downloadColor)
                    }
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .lineLimit(1)
                } else {
                    Text("--")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("暂无数据")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(TrafficTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Today Top 5 Apps

    private var topAppsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("今日应用流量 TOP 5")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("独立维度 · 不与节点叠加")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            let apps = viewModel.quickSummary?.todayTopApps ?? []
            if apps.isEmpty {
                HStack {
                    Spacer()
                    Text(viewModel.databaseHealth.isConnected ? "今日暂无应用流量记录" : "等待数据库连接")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 12)
                    Spacer()
                }
            } else {
                VStack(spacing: 6) {
                    ForEach(apps) { app in
                        VStack(spacing: 3) {
                            HStack(spacing: 7) {
                                AppIconView(processName: app.processName, lastPath: app.lastPath, size: 16)
                                Text(app.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 6)
                                Text(TrafficFormatter.formatBytes(app.total, mode: viewModel.settings.unitMode))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .monospacedDigit()
                            }
                            HStack(spacing: 8) {
                                ShareProgressBar(
                                    share: app.share,
                                    uploadRatio: app.total > 0 ? Double(app.upload) / Double(app.total) : 0
                                )
                                Text(TrafficFormatter.formatPercentage(app.share))
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                        .help("\(app.displayName)\n上传：\(TrafficFormatter.formatBytes(app.upload, mode: viewModel.settings.unitMode))\n下载：\(TrafficFormatter.formatBytes(app.download, mode: viewModel.settings.unitMode))\(app.lastPath.map { "\n路径：\($0)" } ?? "")")
                    }
                }
            }
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 8) {
            Button {
                onOpenAnalytics(nil)
            } label: {
                Label("详细统计", systemImage: "chart.bar.xaxis")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .controlSize(.small)

            Button {
                onOpenSettings()
            } label: {
                Label("设置", systemImage: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .controlSize(.small)

            Spacer()

            if let updated = viewModel.quickSummary?.fetchedAt {
                Text(DateFormatting.timeOnly.string(from: updated))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            Button("退出") {
                onQuit()
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
    }
}
