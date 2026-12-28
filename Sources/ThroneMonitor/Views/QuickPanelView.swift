import AppKit
import SwiftUI
import Charts
import ThroneMonitorCore

struct QuickPanelView: View {
    @Bindable var viewModel: MonitorViewModel
    var standalone = false
    let onOpenAnalytics: (TimeRangePreset?) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void
    @State private var panel = QuickPanelHost.Reference()
    @FocusState private var panelFocused: Bool
    @State private var isRefreshHovered = false
    @State private var isQuitHovered = false
    @State private var contentHeight: CGFloat = 480
    @State private var visibleHeight: CGFloat = 720

    private var statistics: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !viewModel.isDemo && !viewModel.throneStatus.isRunning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text("Throne 当前未运行，历史统计仍可离线查看")
                        .font(.system(size: 11))
                        .foregroundStyle(TrafficTheme.secondaryInk)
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
                    onOpenSettings: openSettings,
                    onRetry: { viewModel.refreshAllNow() }
                )
            }

            realtimeSpeedSection

            Divider().opacity(0.55)

            proxySummarySection

            Divider().opacity(0.55)

            topAppsSection
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection
            ScrollView {
                statistics
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Reserve room for the header, footer, padding and screen edges.
            .frame(height: min(ceil(contentHeight), max(100, visibleHeight - 140)))
            Divider().opacity(0.55)

            footerSection
        }
        .padding(12)
        .frame(width: 356)
        .foregroundStyle(TrafficTheme.ink)
        .tint(TrafficTheme.downloadText)
        // Let MenuBarExtra clip the entire surface to the system window's corners.
        .background(TrafficTheme.panelBackground)
        .background(QuickPanelHost(reference: panel, isDemo: viewModel.isDemo))
        .focusable()
        .focusEffectDisabled()
        .focused($panelFocused)
        .onExitCommand { dismissPanel() }
        .onAppear {
            updateVisibleHeight()
            panelFocused = true
            viewModel.setQuickPanelVisible(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { event in
            if let window = event.object as? NSWindow, window === panel.window { updateVisibleHeight() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            updateVisibleHeight()
        }
        .onDisappear {
            viewModel.setQuickPanelVisible(false)
        }
    }

    private func updateVisibleHeight() {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? panel.window?.screen ?? NSScreen.main
        if let screen { visibleHeight = screen.visibleFrame.height }
    }

    private func dismissPanel() {
        // Closing the window alone can leave MenuBarExtra selected until the next click.
        if !standalone, let button = MonitorMenu.button(selected: true) {
            button.performClick(nil)
        } else {
            panel.window?.close()
        }
    }

    private func openSettings() {
        dismissPanel()
        onOpenSettings()
    }

    private func openAnalytics(_ preset: TimeRangePreset?) {
        dismissPanel()
        onOpenAnalytics(preset)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(nsImage: MonitorBrand.panelIcon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                    Text("Throne Monitor")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                MonitorStatus(viewModel: viewModel)
            }

            Spacer(minLength: 0)
            if viewModel.isLoadingQuickSummary {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("正在刷新统计")
            }
            Button {
                viewModel.refreshAllNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(45))
                    .foregroundStyle(isRefreshHovered ? TrafficTheme.ink : TrafficTheme.secondaryInk)
                    .frame(width: 28, height: 26)
                    .background(TrafficTheme.ink.opacity(isRefreshHovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isRefreshHovered = $0 }
            .accessibilityLabel("立即刷新统计")
            .help("立即刷新统计")
        }
    }

    // MARK: - Real-time Speed (System NIC)

    private var realtimeSpeedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(viewModel.isDemo ? "模拟网速" : "全机实时网速")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TrafficTheme.secondaryInk)
                if !viewModel.currentSpeed.activeInterfaces.isEmpty {
                    Text(viewModel.currentSpeed.activeInterfaces.joined(separator: ", "))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                }
                Spacer()
                Text(viewModel.isDemo ? "离线样例 · 非真实网速" : "物理网卡 · 非代理单独速率")
                    .font(.system(size: 10))
                    .foregroundStyle(TrafficTheme.secondaryInk)
            }

            HStack(spacing: 8) {
                speedReadout(
                    symbol: "arrow.up",
                    label: "上传",
                    value: TrafficFormatter.formatSpeed(viewModel.currentSpeed.uploadBytesPerSec, mode: viewModel.settings.unitMode),
                    color: TrafficTheme.uploadLine
                )
                speedReadout(
                    symbol: "arrow.down",
                    label: "下载",
                    value: TrafficFormatter.formatSpeed(viewModel.currentSpeed.downloadBytesPerSec, mode: viewModel.settings.unitMode),
                    color: TrafficTheme.downloadLine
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
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Text("代理分钟均值（\(DateFormatting.minuteShort.string(from: latest.bucketStart))）：")
                    .font(.system(size: 10.5))
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Text("↑\(TrafficFormatter.formatSpeed(latest.avgUploadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(TrafficTheme.uploadText)
                Text("↓\(TrafficFormatter.formatSpeed(latest.avgDownloadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(TrafficTheme.downloadText)
                Spacer(minLength: 0)
            }
            .help(viewModel.throneStatus.realtimeAPINote)

        case .zeroTraffic(let bucketStart):
            HStack(spacing: 4) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Text("代理分钟均值（\(DateFormatting.minuteShort.string(from: bucketStart))）：\(TrafficFormatter.formatSpeed(0, mode: viewModel.settings.unitMode, compact: true))（近期零代理流量）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(TrafficTheme.secondaryInk)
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
                            .foregroundStyle(TrafficTheme.secondaryInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text("历史分钟均值（已过期，非当前速率）：↑\(TrafficFormatter.formatSpeed(rate.avgUploadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))  ↓\(TrafficFormatter.formatSpeed(rate.avgDownloadBytesPerSec, mode: viewModel.settings.unitMode, compact: true))")
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(TrafficTheme.secondaryInk)
                    .lineLimit(1)
            }
            .help("该条代理记录已超过 3 分钟时效窗口，仅作历史参考，不作为当前代理速率展示")

        case .unavailable(let reason):
            HStack(spacing: 4) {
                Image(systemName: "slash.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Text("代理分钟均值：不可用（\(reason)）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(TrafficTheme.secondaryInk)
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
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Text(value)
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PanelCard())
    }

    private var realtimeSparkline: some View {
        let points = Array(viewModel.speedHistory.enumerated())
        return Group {
            if points.count >= 2 {
                let peak = points.reduce(1.0) { max($0, $1.element.uploadBytesPerSec, $1.element.downloadBytesPerSec) }
                Chart {
                    ForEach(points, id: \.offset) { idx, sample in
                        AreaMark(
                            x: .value("采样", idx),
                            y: .value("下载", sample.downloadBytesPerSec),
                            series: .value("类型", "下载")
                        )
                        .foregroundStyle(TrafficTheme.downloadFill)
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("采样", idx),
                            y: .value("下载", sample.downloadBytesPerSec),
                            series: .value("类型", "下载")
                        )
                        .foregroundStyle(TrafficTheme.downloadLine)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("采样", idx),
                            y: .value("上传", sample.uploadBytesPerSec),
                            series: .value("类型", "上传")
                        )
                        .foregroundStyle(TrafficTheme.uploadLine)
                        .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
                        .interpolationMethod(.monotone)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .chartXScale(domain: 0...(points.count - 1), range: .plotDimension(padding: 0))
                .chartYScale(domain: 0...peak, range: .plotDimension(padding: 0))
                .padding(.top, 3)
            } else {
                HStack {
                    Spacer()
                    Text("正在采样近期网速趋势…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                    Spacer()
                }
            }
        }
        .frame(height: 50)
        .modifier(PanelCard())
    }

    // MARK: - Proxy Summary (2x2 Grid)

    private var proxySummarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("代理流量统计")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Spacer()
                Text("已排除直连")
                    .font(.system(size: 10))
                    .foregroundStyle(TrafficTheme.secondaryInk)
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
            openAnalytics(preset)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                }

                if let totals {
                    Text(TrafficFormatter.formatBytes(totals.total, mode: viewModel.settings.unitMode))
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(TrafficTheme.ink)
                    HStack(spacing: 6) {
                        Text("↑\(TrafficFormatter.formatBytes(totals.upload, mode: viewModel.settings.unitMode, compact: true))")
                            .foregroundStyle(TrafficTheme.uploadText)
                        Text("↓\(TrafficFormatter.formatBytes(totals.download, mode: viewModel.settings.unitMode, compact: true))")
                            .foregroundStyle(TrafficTheme.downloadText)
                    }
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .lineLimit(1)
                } else {
                    Text("--")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                    Text("暂无数据")
                        .font(.system(size: 10))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PanelCard())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Today Top 5 Apps

    private var topAppsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("今日应用流量 TOP 5")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TrafficTheme.secondaryInk)
                Spacer()
                Text("独立统计")
                    .font(.system(size: 10))
                    .foregroundStyle(TrafficTheme.secondaryInk)
            }

            let apps = viewModel.quickSummary?.todayTopApps ?? []
            if apps.isEmpty {
                HStack {
                    Spacer()
                    Text(viewModel.databaseHealth.isConnected ? "今日暂无应用流量记录" : "等待数据库连接")
                        .font(.system(size: 11.5))
                        .foregroundStyle(TrafficTheme.secondaryInk)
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
                                    .foregroundStyle(TrafficTheme.secondaryInk)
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

    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .accessibilityHidden(true)
                Text(title)
            }
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(TrafficTheme.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footerSection: some View {
        HStack(spacing: 8) {
            footerButton("详细统计", symbol: "chart.bar.xaxis") { openAnalytics(nil) }
            footerButton("设置", symbol: "gearshape", action: openSettings)

            Spacer()

            HStack(spacing: 10) {
                if let updated = viewModel.quickSummary?.fetchedAt {
                    Text(DateFormatting.timeOnly.string(from: updated))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(TrafficTheme.footerTime)
                }

                Button(action: onQuit) {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isQuitHovered ? TrafficTheme.quitHoverIcon : TrafficTheme.quitIcon)
                        .frame(width: 28, height: 26)
                        .background(
                            isQuitHovered ? TrafficTheme.quitHoverBackground : TrafficTheme.quitBackground,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isQuitHovered = $0 }
                .accessibilityLabel("退出 Throne Monitor")
                .help("退出 Throne Monitor")
            }
        }
    }
}

private struct PanelCard: ViewModifier {
    @Environment(\.pixelLength) private var pixelLength

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content
            .background(TrafficTheme.cardBackground)
            .clipShape(shape)
            .overlay(shape.strokeBorder(TrafficTheme.subtleBorder, lineWidth: pixelLength))
    }
}

// There is one status item, with a separate button on each display.
@MainActor
enum MonitorMenu {
    static func button(selected: Bool) -> NSStatusBarButton? {
        func find(in view: NSView) -> NSStatusBarButton? {
            if let button = view as? NSStatusBarButton { return button }
            for child in view.subviews {
                if let button = find(in: child) { return button }
            }
            return nil
        }
        for window in NSApp.windows where window.isVisible && window.frame.height <= NSStatusBar.system.thickness + 12 {
            if let view = window.contentView, let button = find(in: view),
               (button.state == .on) == selected { return button }
        }
        return nil
    }
}

// Resolve the panel from its own view, never from NSApp.keyWindow (which may be a detail window).
private struct QuickPanelHost: NSViewRepresentable {
    @MainActor
    final class Reference {
        weak var window: NSWindow?

    }

    let reference: Reference
    let isDemo: Bool

    final class Anchor: NSView {
        var reference: Reference?
        var isDemo = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reference?.window = window
            if isDemo { window?.title = "Throne Monitor 快捷面板 · 演示数据" }
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.reference = reference
        anchor.isDemo = isDemo
        return anchor
    }

    func updateNSView(_ nsView: Anchor, context: Context) {}
}
