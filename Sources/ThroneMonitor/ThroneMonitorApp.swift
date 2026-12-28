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
                Image(nsImage: MonitorBrand.menuIcon)
                    .accessibilityLabel("Throne Monitor")
                Text((viewModel.isDemo ? "演示 " : "") + viewModel.menuBarLabelText)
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
        if viewModel.isDemo {
            appDelegate.presentAnalytics(viewModel)
        } else if !appDelegate.showHostedWindow(.analytics) {
            openWindow(id: "analytics")
        }
    }

    private func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if viewModel.isDemo {
            appDelegate.presentSettingsHostedWindow(viewModel: viewModel)
        } else if !appDelegate.showHostedWindow(.settings) {
            openWindow(id: "settings")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var sharedViewModel: MonitorViewModel?
    enum HostedWindow: String {
        case analytics = "Throne Monitor 统计详情"
        case settings = "Throne Monitor 设置"
        case quickPanel = "Throne Monitor 快捷面板"
    }

    private var auxiliaryWindows: [HostedWindow: NSWindow] = [:]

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

        if viewModel.isDemo && args.contains("--open-quick-panel") {
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                MonitorMenu.button(selected: false)?.performClick(nil)
            }
            return
        }
        if args.contains("--open-analytics") || (viewModel.isDemo && !args.contains("--open-settings")) {
            presentAnalytics(viewModel)
        }
        if args.contains("--open-settings") {
            presentSettingsHostedWindow(viewModel: viewModel)
        }
        if args.contains("--open-quick-panel") {
            presentHostedWindow(
                .quickPanel,
                size: NSSize(width: 356, height: 650),
                rootView: QuickPanelView(
                    viewModel: viewModel,
                    standalone: true,
                    onOpenAnalytics: { [weak self] preset in
                        if let preset { viewModel.selectPreset(preset) }
                        self?.presentAnalytics(viewModel)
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

    func presentAnalytics(_ viewModel: MonitorViewModel) {
        presentHostedWindow(
            .analytics,
            size: NSSize(width: 1020, height: 740),
            rootView: AnalyticsWindowView(
                viewModel: viewModel,
                onOpenSettings: { [weak self] in self?.presentSettingsHostedWindow(viewModel: viewModel) }
            )
        )
    }

    func presentSettingsHostedWindow(viewModel: MonitorViewModel) {
        presentHostedWindow(
            .settings,
            size: SettingsView.windowSize,
            rootView: SettingsView(viewModel: viewModel)
        )
    }

    // Command-line previews are AppKit windows, outside SwiftUI's single-window scenes.
    func showHostedWindow(_ kind: HostedWindow) -> Bool {
        guard let window = auxiliaryWindows[kind] else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private func presentHostedWindow<Content: View>(_ kind: HostedWindow, size: NSSize, rootView: Content) {
        if showHostedWindow(kind) { return }
        let controller = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: controller)
        let title = kind.rawValue
        window.title = Self.sharedViewModel?.isDemo == true ? "\(title) · 演示数据" : title
        window.setContentSize(size)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        auxiliaryWindows[kind] = window
    }
}
