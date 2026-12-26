import SwiftUI
import AppKit
import ThroneMonitorCore

@main
struct ThroneMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel: MonitorViewModel
    @Environment(\.openWindow) private var openWindow

    init() {
        let vm = CommandLine.arguments.contains("--demo") ? MonitorViewModel.demo() : MonitorViewModel()
        _viewModel = State(initialValue: vm)
        AppDelegate.sharedViewModel = vm
    }

    var body: some Scene {
        MenuBarExtra {
            QuickPanelView(
                viewModel: viewModel,
                onOpenAnalytics: { preset in
                    openAnalyticsWindow(preset: preset)
                },
                onOpenSettings: {
                    openSettingsWindow()
                },
                onQuit: {
                    viewModel.stop()
                    NSApp.terminate(nil)
                }
            )
        } label: {
            HStack(spacing: 4) {
                if viewModel.isDemo { Text("演示") }
                Image(systemName: "arrow.up.arrow.down")
                Text(viewModel.menuBarLabelText)
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)

        Window("Throne Monitor 统计详情", id: "analytics") {
            AnalyticsWindowView(
                viewModel: viewModel,
                onOpenSettings: { openSettingsWindow() }
            )
        }
        .defaultSize(width: 980, height: 700)
        .windowToolbarStyle(.unifiedCompact)

        Window("Throne Monitor 设置", id: "settings") {
            SettingsView(viewModel: viewModel)
        }
        .windowResizability(.contentSize)
    }

    private func openAnalyticsWindow(preset: TimeRangePreset?) {
        if let preset {
            viewModel.selectPreset(preset)
        }
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "analytics")
    }

    private func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "settings")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var sharedViewModel: MonitorViewModel?
    private var auxiliaryWindows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }

        guard let viewModel = Self.sharedViewModel else { return }
        viewModel.start()

        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--appearance"), idx + 1 < args.count {
            let mode = args[idx + 1].lowercased()
            if mode == "dark" {
                NSApp.appearance = NSAppearance(named: .darkAqua)
            } else if mode == "light" {
                NSApp.appearance = NSAppearance(named: .aqua)
            }
        }

        if let idx = args.firstIndex(of: "--preset"), idx + 1 < args.count {
            if let preset = TimeRangePreset(rawValue: args[idx + 1]) {
                viewModel.selectPreset(preset)
            }
        }

        if args.contains("--open-analytics") || (viewModel.isDemo && !args.contains("--open-quick-panel") && !args.contains("--open-settings")) {
            presentHostedWindow(
                title: "Throne Monitor 统计详情",
                size: NSSize(width: 1020, height: 740),
                rootView: AnalyticsWindowView(
                    viewModel: viewModel,
                    onOpenSettings: { [weak self] in self?.presentSettingsHostedWindow(viewModel: viewModel) }
                )
            )
        }
        if args.contains("--open-settings") {
            presentSettingsHostedWindow(viewModel: viewModel)
        }
        if args.contains("--open-quick-panel") {
            presentHostedWindow(
                title: "Throne Monitor 快捷面板",
                size: NSSize(width: 356, height: 650),
                rootView: QuickPanelView(
                    viewModel: viewModel,
                    onOpenAnalytics: { [weak self] preset in
                        if let preset { viewModel.selectPreset(preset) }
                        self?.presentHostedWindow(
                            title: "Throne Monitor 统计详情",
                            size: NSSize(width: 1020, height: 740),
                            rootView: AnalyticsWindowView(
                                viewModel: viewModel,
                                onOpenSettings: { [weak self] in self?.presentSettingsHostedWindow(viewModel: viewModel) }
                            )
                        )
                    },
                    onOpenSettings: { [weak self] in self?.presentSettingsHostedWindow(viewModel: viewModel) },
                    onQuit: {
                        viewModel.stop()
                        NSApp.terminate(nil)
                    }
                )
            )
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.sharedViewModel?.stop()
    }

    private func presentSettingsHostedWindow(viewModel: MonitorViewModel) {
        presentHostedWindow(
            title: "Throne Monitor 设置",
            size: SettingsView.windowSize,
            rootView: SettingsView(viewModel: viewModel)
        )
    }

    private func presentHostedWindow<Content: View>(title: String, size: NSSize, rootView: Content) {
        let controller = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: controller)
        window.title = Self.sharedViewModel?.isDemo == true ? "\(title) · 演示数据" : title
        window.setContentSize(size)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        auxiliaryWindows.append(window)
    }
}
