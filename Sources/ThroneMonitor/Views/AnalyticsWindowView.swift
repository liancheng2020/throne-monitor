import SwiftUI
import Charts
import ThroneMonitorCore

struct AnalyticsWindowView: View {
    @Bindable var viewModel: MonitorViewModel
    let onOpenSettings: () -> Void

    @State private var hoveredBucket: TrafficBucketPoint? = nil
    @State private var draftStartDate: Date = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var draftEndDate: Date = Calendar.current.startOfDay(for: Date())

    var body: some View {
        VStack(spacing: 0) {
            toolbarSection
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !viewModel.databaseHealth.isConnected {
                        DatabaseHealthBanner(
                            health: viewModel.databaseHealth,
                            onOpenSettings: onOpenSettings,
                            onRetry: { viewModel.refreshAllNow() }
                        )
                    }

                    kpiSection
                    chartSection
                    rankingsSection
                    metadataFooterSection
                }
                .padding(16)
            }
        }
        .frame(minWidth: 780, minHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            draftStartDate = viewModel.customStartDate
            draftEndDate = viewModel.customEndDate
            viewModel.setAnalyticsWindowVisible(true)
        }
        .onDisappear {
            viewModel.setAnalyticsWindowVisible(false)
        }
        .onChange(of: viewModel.analyticsReport?.fetchedAt) {
            hoveredBucket = nil
        }
    }

    // MARK: - Top Filter Toolbar

    private var toolbarSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("时间范围", selection: Binding(
                    get: { viewModel.selectedPreset },
                    set: { preset in
                        if preset == .custom {
                            viewModel.applyCustomDateRange(start: draftStartDate, end: draftEndDate)
                        } else {
                            viewModel.selectPreset(preset)
                        }
                    }
                )) {
                    ForEach(TimeRangePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 460)

                Spacer()

                StatusPill(
                    title: viewModel.throneStatus.isRunning ? "Throne 运行中" : "Throne 未运行",
                    symbol: "bolt.shield",
                    isPositive: viewModel.throneStatus.isRunning,
                    tooltip: viewModel.throneStatus.realtimeAPINote
                )

                StatusPill(
                    title: viewModel.systemProxyStatus.isAnyEnabled ? "系统代理开启" : "系统代理关闭",
                    symbol: "globe",
                    isPositive: viewModel.systemProxyStatus.isAnyEnabled,
                    tooltip: viewModel.systemProxyStatus.endpointSummary
                )

                Button {
                    viewModel.refreshAllNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("刷新数据")

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .controlSize(.small)
                .help("打开设置")
            }

            if viewModel.selectedPreset == .custom {
                HStack(spacing: 10) {
                    Text("日期范围：")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    DatePicker("开始", selection: $draftStartDate, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                    Text("至")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    DatePicker("结束", selection: $draftEndDate, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                    Button("应用范围") {
                        viewModel.applyCustomDateRange(start: draftStartDate, end: draftEndDate)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    // MARK: - KPI Cards

    private var kpiSection: some View {
        let report = viewModel.analyticsReport
        let totals = report?.totals ?? .zero
        let prev = report?.previousTotals ?? .zero
        let prevLabel = report?.window.previousLabel ?? "环比"

        return HStack(spacing: 12) {
            kpiCard(
                title: "代理总流量",
                symbol: "arrow.up.arrow.down.circle.fill",
                color: TrafficTheme.totalAccent,
                value: report != nil ? TrafficFormatter.formatBytes(totals.total, mode: viewModel.settings.unitMode) : "--",
                delta: report?.totalDeltaRatio,
                prevLabel: prevLabel,
                prevValue: report != nil ? TrafficFormatter.formatBytes(prev.total, mode: viewModel.settings.unitMode) : nil
            )
            kpiCard(
                title: "上传流量",
                symbol: "arrow.up.circle.fill",
                color: TrafficTheme.uploadColor,
                value: report != nil ? TrafficFormatter.formatBytes(totals.upload, mode: viewModel.settings.unitMode) : "--",
                delta: report?.uploadDeltaRatio,
                prevLabel: prevLabel,
                prevValue: report != nil ? TrafficFormatter.formatBytes(prev.upload, mode: viewModel.settings.unitMode) : nil
            )
            kpiCard(
                title: "下载流量",
                symbol: "arrow.down.circle.fill",
                color: TrafficTheme.downloadColor,
                value: report != nil ? TrafficFormatter.formatBytes(totals.download, mode: viewModel.settings.unitMode) : "--",
                delta: report?.downloadDeltaRatio,
                prevLabel: prevLabel,
                prevValue: report != nil ? TrafficFormatter.formatBytes(prev.download, mode: viewModel.settings.unitMode) : nil
            )
        }
    }

    private func kpiCard(
        title: String,
        symbol: String,
        color: Color,
        value: String,
        delta: Double?,
        prevLabel: String,
        prevValue: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .font(.system(size: 13))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            Text(value)
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            HStack(spacing: 6) {
                DeltaBadge(ratio: delta, label: prevLabel)
                if let prevValue {
                    Text("(\(prevValue))")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(TrafficTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    // MARK: - Traffic Trend Chart

    private var chartSection: some View {
        let report = viewModel.analyticsReport
        let series = report?.series ?? []
        let granularity = report?.effectiveGranularity ?? viewModel.selectedGranularity

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("代理流量趋势")
                            .font(.system(size: 13.5, weight: .semibold))
                        if viewModel.isLoadingAnalytics {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                    Text("按代理节点流量表（config_traffic_*，已排除 Direct 直连）汇总，悬停可查看各时段上传/下载明细")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 12) {
                    legendItem(label: "上传", color: TrafficTheme.uploadColor)
                    legendItem(label: "下载", color: TrafficTheme.downloadColor)
                }
                .padding(.trailing, 6)

                Picker("粒度", selection: Binding(
                    get: { viewModel.selectedGranularity },
                    set: { viewModel.selectGranularity($0) }
                )) {
                    ForEach(ChartGranularity.allCases) { g in
                        Text(g.title).tag(g)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }

            if let fallback = report?.granularityFallbackReason {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11))
                    Text(fallback)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.08))
                )
            }

            if let tzNote = report?.timezoneLimitationNote {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "globe.badge.chevron.backward")
                        .foregroundStyle(.orange)
                        .font(.system(size: 11))
                        .padding(.top, 1)
                    Text(tzNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.09))
                )
            }

            if series.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text(viewModel.databaseHealth.isConnected ? "当前时间范围内无代理流量数据" : "数据库不可用，无法加载趋势图")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
            } else {
                ZStack(alignment: .topLeading) {
                    trafficChart(series: series, granularity: granularity)
                        .frame(height: 230)

                    if let hovered = hoveredBucket {
                        hoverTooltipCard(point: hovered, granularity: granularity)
                            .padding(.top, 4)
                            .padding(.leading, 8)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(TrafficTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    private func legendItem(label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 10, height: 4)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func trafficChart(series: [TrafficBucketPoint], granularity: ChartGranularity) -> some View {
        Chart {
            if granularity == .day {
                ForEach(series) { point in
                    BarMark(
                        x: .value("时间", point.timestamp, unit: .day),
                        y: .value("下载", Double(point.download))
                    )
                    .foregroundStyle(TrafficTheme.downloadColor.opacity(0.85))
                    .position(by: .value("方向", "下载"))

                    BarMark(
                        x: .value("时间", point.timestamp, unit: .day),
                        y: .value("上传", Double(point.upload))
                    )
                    .foregroundStyle(TrafficTheme.uploadColor.opacity(0.85))
                    .position(by: .value("方向", "上传"))
                }
            } else {
                ForEach(series) { point in
                    AreaMark(
                        x: .value("时间", point.timestamp),
                        y: .value("下载", Double(point.download)),
                        series: .value("方向", "下载")
                    )
                    .foregroundStyle(TrafficTheme.downloadColor.opacity(0.14))
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("时间", point.timestamp),
                        y: .value("下载", Double(point.download)),
                        series: .value("方向", "下载")
                    )
                    .foregroundStyle(TrafficTheme.downloadColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .interpolationMethod(.monotone)

                    AreaMark(
                        x: .value("时间", point.timestamp),
                        y: .value("上传", Double(point.upload)),
                        series: .value("方向", "上传")
                    )
                    .foregroundStyle(TrafficTheme.uploadColor.opacity(0.12))
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("时间", point.timestamp),
                        y: .value("上传", Double(point.upload)),
                        series: .value("方向", "上传")
                    )
                    .foregroundStyle(TrafficTheme.uploadColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .interpolationMethod(.monotone)
                }
            }

            if let hovered = hoveredBucket {
                RuleMark(x: .value("悬停", hovered.timestamp))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading) { val in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(Color.secondary.opacity(0.25))
                AxisValueLabel {
                    if let bytes = val.as(Double.self) {
                        Text(TrafficFormatter.formatBytes(Int64(bytes), mode: viewModel.settings.unitMode, compact: true))
                            .font(.system(size: 10))
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { val in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                    .foregroundStyle(Color.secondary.opacity(0.15))
                AxisValueLabel {
                    if let date = val.as(Date.self) {
                        Text(formatAxisDate(date, granularity: granularity))
                            .font(.system(size: 10))
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plotFrame = proxy.plotFrame else { return }
                            let plotRect = geo[plotFrame]
                            let xInPlot = location.x - plotRect.origin.x
                            guard xInPlot >= 0, xInPlot <= plotRect.width,
                                  let date: Date = proxy.value(atX: xInPlot) else {
                                hoveredBucket = nil
                                return
                            }
                            hoveredBucket = nearestBucket(to: date, in: series)
                        case .ended:
                            hoveredBucket = nil
                        }
                    }
            }
        }
    }

    private func nearestBucket(to date: Date, in series: [TrafficBucketPoint]) -> TrafficBucketPoint? {
        guard !series.isEmpty else { return nil }
        let target = date.timeIntervalSince1970
        var best = series[0]
        var bestDist = abs(best.timestamp.timeIntervalSince1970 - target)
        for item in series.dropFirst() {
            let d = abs(item.timestamp.timeIntervalSince1970 - target)
            if d < bestDist {
                best = item
                bestDist = d
            }
        }
        return best
    }

    private func hoverTooltipCard(point: TrafficBucketPoint, granularity: ChartGranularity) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(formatTooltipDate(point.timestamp, granularity: granularity))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
            HStack(spacing: 10) {
                Label(TrafficFormatter.formatBytes(point.upload, mode: viewModel.settings.unitMode), systemImage: "arrow.up")
                    .foregroundStyle(TrafficTheme.uploadColor)
                Label(TrafficFormatter.formatBytes(point.download, mode: viewModel.settings.unitMode), systemImage: "arrow.down")
                    .foregroundStyle(TrafficTheme.downloadColor)
                Text("合计 \(TrafficFormatter.formatBytes(point.total, mode: viewModel.settings.unitMode))")
                    .foregroundStyle(.primary)
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    private func formatAxisDate(_ date: Date, granularity: ChartGranularity) -> String {
        switch granularity {
        case .minute: return DateFormatting.minuteShort.string(from: date)
        case .hour: return DateFormatting.monthDayHour.string(from: date)
        case .day: return DateFormatting.monthDay.string(from: date)
        }
    }

    private func formatTooltipDate(_ date: Date, granularity: ChartGranularity) -> String {
        switch granularity {
        case .minute: return DateFormatting.dateTimeShort.string(from: date)
        case .hour: return "\(DateFormatting.dateTimeShort.string(from: date)) (1 小时)"
        case .day: return DateFormatting.dateShort.string(from: date)
        }
    }

    // MARK: - Rankings (Apps + Nodes)

    private var rankingsSection: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                appRankingCard
                    .frame(maxWidth: .infinity)
                nodeRankingCard
                    .frame(width: 340)
            }
            VStack(spacing: 12) {
                appRankingCard
                nodeRankingCard
            }
        }
    }

    private var appRankingCard: some View {
        let apps = viewModel.filteredApps
        let appTotals = viewModel.analyticsReport?.appDimensionTotals ?? .zero

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("应用消耗排行（\(apps.count)）")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("基于 app_traffic_* 独立统计 · 合计 \(TrafficFormatter.formatBytes(appTotals.total, mode: viewModel.settings.unitMode))（不与节点总量相加）")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11.5))
                    TextField("搜索应用或进程名…", text: $viewModel.appSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !viewModel.appSearchQuery.isEmpty {
                        Button {
                            viewModel.appSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.75)
                )

                Picker("排序", selection: $viewModel.appSortOrder) {
                    ForEach(AppSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .labelsHidden()
                .frame(width: 105)
            }

            if apps.isEmpty {
                VStack(spacing: 4) {
                    Text(viewModel.appSearchQuery.isEmpty ? "所选时间段无应用流量记录" : "未匹配到包含“\(viewModel.appSearchQuery)”的应用")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(apps) { app in
                        VStack(spacing: 4) {
                            HStack(spacing: 8) {
                                AppIconView(processName: app.processName, lastPath: app.lastPath, size: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if let path = app.lastPath {
                                        Text(path)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(TrafficFormatter.formatBytes(app.total, mode: viewModel.settings.unitMode))
                                        .font(.system(size: 12, weight: .semibold))
                                        .monospacedDigit()
                                    HStack(spacing: 6) {
                                        Text("↑\(TrafficFormatter.formatBytes(app.upload, mode: viewModel.settings.unitMode, compact: true))")
                                            .foregroundStyle(TrafficTheme.uploadColor)
                                        Text("↓\(TrafficFormatter.formatBytes(app.download, mode: viewModel.settings.unitMode, compact: true))")
                                            .foregroundStyle(TrafficTheme.downloadColor)
                                    }
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                }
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
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(TrafficTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    private var nodeRankingCard: some View {
        let nodes = viewModel.analyticsReport?.nodes ?? []

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("代理节点消耗排行（\(nodes.count)）")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("代理总量口径（config_traffic_*，已排除 Direct 直连）与占比")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            if nodes.isEmpty {
                VStack(spacing: 4) {
                    Text("所选时间段无代理节点流量记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                VStack(spacing: 10) {
                    ForEach(nodes) { node in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: "server.rack")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(TrafficTheme.totalAccent)
                                Text(node.displayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(TrafficFormatter.formatBytes(node.total, mode: viewModel.settings.unitMode))
                                    .font(.system(size: 12, weight: .semibold))
                                    .monospacedDigit()
                            }

                            HStack(spacing: 6) {
                                let subtitle = [node.groupName, node.type].filter { !$0.isEmpty }.joined(separator: " · ")
                                Text(subtitle.isEmpty ? "Profile #\(node.profileId)" : subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("↑\(TrafficFormatter.formatBytes(node.upload, mode: viewModel.settings.unitMode, compact: true))")
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(TrafficTheme.uploadColor)
                                Text("↓\(TrafficFormatter.formatBytes(node.download, mode: viewModel.settings.unitMode, compact: true))")
                                    .font(.system(size: 10))
                                    .monospacedDigit()
                                    .foregroundStyle(TrafficTheme.downloadColor)
                            }

                            HStack(spacing: 8) {
                                ShareProgressBar(
                                    share: node.share,
                                    uploadRatio: node.total > 0 ? Double(node.upload) / Double(node.total) : 0
                                )
                                Text(TrafficFormatter.formatPercentage(node.share))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 42, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(TrafficTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(TrafficTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    // MARK: - Footer Metadata

    private var metadataFooterSection: some View {
        let report = viewModel.analyticsReport
        let cov = report?.coverage

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 12) {
                if let fetched = report?.fetchedAt {
                    Label("数据更新于 \(DateFormatting.dateTimeShort.string(from: fetched))", systemImage: "clock")
                }
                if let earliest = cov?.earliestTimestamp, let latest = cov?.latestTimestamp {
                    Label("历史覆盖：\(DateFormatting.dateShort.string(from: earliest)) ~ \(DateFormatting.dateShort.string(from: latest))", systemImage: "calendar")
                }
                if let minEarliest = cov?.minuteEarliest, let minLatest = cov?.minuteLatest {
                    Label("分钟明细：\(DateFormatting.monthDayHour.string(from: minEarliest)) ~ \(DateFormatting.monthDayHour.string(from: minLatest))", systemImage: "timer")
                }
                Label("单位：\(viewModel.settings.unitMode.unitSystemDescription)", systemImage: "ruler")
                Spacer(minLength: 0)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)

            if let direct = report?.directTotals, direct.total > 0 {
                Text("本时段已排除 Direct 直连流量：\(TrafficFormatter.formatBytes(direct.total, mode: viewModel.settings.unitMode))（↑\(TrafficFormatter.formatBytes(direct.upload, mode: viewModel.settings.unitMode, compact: true)) · ↓\(TrafficFormatter.formatBytes(direct.download, mode: viewModel.settings.unitMode, compact: true))），未计入上方代理总量、趋势与节点占比。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text("统计口径：代理总量、趋势图与节点排行基于 Throne SQLite 代理节点流量（config_traffic_hour + config_traffic_minute 事务快照合并，已严格排除 Direct 直连记录）；应用排行基于 app_traffic_* 独立统计，不与节点总量相加；顶部菜单栏实时网速为全机物理网卡速率，与代理流量严格区分。")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(TrafficTheme.cardBackground.opacity(0.6))
        )
    }
}
