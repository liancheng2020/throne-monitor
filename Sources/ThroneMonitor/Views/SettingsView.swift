import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ThroneMonitorCore

struct SettingsView: View {
    static let windowSize = CGSize(width: 560, height: 580)
    private enum Tab { case general, database }
    @State private var selectedTab: Tab = .general
    @Bindable var viewModel: MonitorViewModel
    @Bindable var settings: AppSettings
    @State private var draftPath: String = ""
    private var hasDraft: Bool { draftPath.trimmingCharacters(in: .whitespacesAndNewlines) != settings.databasePath }
    private var canCheck: Bool {
        !viewModel.isTestingConnection && !draftPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func editPath(_ path: String) {
        viewModel.discardCandidate()
        draftPath = path
    }

    init(viewModel: MonitorViewModel) {
        self.viewModel = viewModel
        self.settings = viewModel.settings
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置分类", selection: $selectedTab) {
                Text("通用与显示").tag(Tab.general)
                Text("数据源").tag(Tab.database)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(width: 188)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if viewModel.isDemo { MonitorStatus(viewModel: viewModel).padding(.trailing, 16) }
            }

            Divider()
            switch selectedTab {
            case .general: generalAndDisplayTab
            case .database: databaseTab
            }
            Divider()
            HStack {
                Text("Throne Monitor")
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("v\(version)")
                }
                Spacer()
                if let url = URL(string: "https://github.com/liancheng2020/throne-monitor") {
                    Link(destination: url) { Label("GitHub", systemImage: "arrow.up.right") }
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(TrafficTheme.secondaryInk)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .background(TrafficTheme.panelBackground)
        .task {
            draftPath = settings.databasePath
            viewModel.refreshLaunchAtLogin()
            await viewModel.testDatabaseConnection()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.refreshLaunchAtLogin()
        }
    }

    // MARK: - General & Menu Bar Display Tab

    private var generalAndDisplayTab: some View {
        Form {
            Section("启动与系统") {
                Toggle("登录时启动 Throne Monitor", isOn: Binding(
                    get: { viewModel.launchAtLoginStatus == .enabled },
                    set: { viewModel.updateLaunchAtLogin($0) }
                ))
                .disabled(loginToggleUnavailable)
                HStack {
                    Text("登录项状态")
                        .foregroundStyle(TrafficTheme.secondaryInk)
                    Spacer()
                    Text(viewModel.launchAtLoginStatus.description)
                        .foregroundStyle(TrafficTheme.secondaryInk)
                }
                .font(.system(size: 11.5))

                if let err = viewModel.launchAtLoginError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }

            Section("菜单栏显示") {
                Toggle("在菜单栏显示今日代理用量", isOn: $settings.showTodayUsageInMenuBar)
                Toggle("精简显示（紧凑单位与间距）", isOn: $settings.compactMenuBar)

                HStack {
                    Text("当前预览")
                        .foregroundStyle(TrafficTheme.secondaryInk)
                    Spacer()
                    HStack(spacing: 4) {
                        Image(nsImage: MonitorBrand.menuIcon)
                        Text(viewModel.menuBarLabelText)
                    }
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(TrafficTheme.ink.opacity(0.07))
                        )
                }
            }

            Section("刷新频率与单位") {
                Picker("实时网速刷新间隔", selection: $settings.speedRefreshInterval) {
                    ForEach(AppSettings.speedIntervalOptions, id: \.self) { sec in
                        Text(sec < 1 ? "\(Int(sec * 1000)) 毫秒" : "\(Int(sec)) 秒").tag(sec)
                    }
                }

                Picker("统计数据库刷新间隔", selection: $settings.statsRefreshInterval) {
                    ForEach(AppSettings.statsIntervalOptions, id: \.self) { sec in
                        Text("\(Int(sec)) 秒").tag(sec)
                    }
                }

                Picker("流量与速率单位", selection: $settings.unitMode) {
                    ForEach(ByteUnitMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(TrafficTheme.downloadLine)
    }

    private var loginToggleUnavailable: Bool {
        if case .unavailable = viewModel.launchAtLoginStatus { return true }
        return viewModel.launchAtLoginStatus == .requiresApproval
    }

    // MARK: - Database Tab

    private var databaseTab: some View {
        Form {
            if viewModel.isDemo {
                Section("演示数据源") {
                    Label("内存数据库 · 仅本次会话有效", systemImage: "memorychip")
                }
            } else {
                databasePathSection
            }

            connectionSection
            privacySection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(TrafficTheme.downloadText)
    }

    private var databasePathSection: some View {
        Section("Throne 统计数据库路径") {
            VStack(alignment: .leading, spacing: 8) {
                // Passing editPath directly crashes Swift 6.1.2 during IR generation.
                TextField("数据库路径", text: Binding(get: { draftPath }, set: { editPath($0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onSubmit {
                        if canCheck && hasDraft { viewModel.applyDatabasePath(draftPath) }
                    }

                HStack(spacing: 8) {
                    Button("选择文件…") {
                        chooseDatabaseFile()
                    }
                    Button("应用路径") {
                        viewModel.applyDatabasePath(draftPath)
                    }
                    .disabled(!canCheck || !hasDraft)
                    Button("恢复默认") {
                        editPath(ThroneStatsRepository.defaultDatabasePath)
                    }
                    Spacer()
                    Button {
                        Task {
                            await viewModel.testDatabaseConnection(candidate: hasDraft ? draftPath : nil)
                        }
                    } label: {
                        if viewModel.isTestingConnection {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("检测连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canCheck)
                    .tint(TrafficTheme.action)
                }
                .controlSize(.small)
                if hasDraft {
                    if let result = viewModel.candidateHealth {
                        Text("候选路径：\(result.shortLabel) · \(result.isConnected ? "尚未应用" : result.detailMessage)")
                            .font(.caption)
                            .foregroundStyle(result.isConnected ? TrafficTheme.connected : Color.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("尚未应用，仍使用原数据源").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var connectionSection: some View {
        Section("当前数据源") {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: viewModel.databaseHealth.isConnected ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(viewModel.databaseHealth.isConnected ? TrafficTheme.connected : Color.orange)
                    .font(.system(size: 15))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(viewModel.databaseHealth.shortLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        if let testedAt = viewModel.lastConnectionTestAt {
                            Text("检测于 \(DateFormatting.timeOnly.string(from: testedAt))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(TrafficTheme.secondaryInk)
                                .monospacedDigit()
                        }
                    }
                    Text(viewModel.databaseHealth.detailMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(TrafficTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)

                    if case .connected(let cov) = viewModel.databaseHealth,
                       let earliest = cov.earliestTimestamp,
                       let latest = cov.latestTimestamp {
                        Text("覆盖时间：\(DateFormatting.dateTimeShort.string(from: earliest)) ~ \(DateFormatting.dateTimeShort.string(from: latest))")
                            .font(.system(size: 11))
                            .foregroundStyle(TrafficTheme.secondaryInk)
                            .monospacedDigit()
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var privacySection: some View {
        Section("只读与隐私说明") {
            VStack(alignment: .leading, spacing: 4) {
                Label("以 SQLite 只读事务访问，兼容 WAL，不修改源库内容", systemImage: "lock.doc")
                Label("代理总量与趋势仅统计代理节点（已排除 Direct 直连记录），应用排行保持独立维度", systemImage: "line.3.horizontal.decrease.circle")
                Label("不读取订阅密钥或节点服务器地址，不抓包、不修改系统代理、不上传任何数据", systemImage: "hand.raised.shield")
            }
            .font(.system(size: 11))
            .foregroundStyle(TrafficTheme.secondaryInk)
        }
    }

    private func chooseDatabaseFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 Throne 统计数据库（throne_stats.db）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let currentURL = URL(fileURLWithPath: settings.expandedDatabasePath).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: currentURL.path) {
            panel.directoryURL = currentURL
        }
        if panel.runModal() == .OK, let selected = panel.url {
            editPath(selected.path)
        }
    }
}
