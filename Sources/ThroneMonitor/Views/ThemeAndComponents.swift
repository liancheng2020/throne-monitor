import SwiftUI
import AppKit
import ThroneMonitorCore

@MainActor
enum MonitorBrand {
    // Match the app icon's folded M without its tile so macOS can tint the menu item.
    static let menuIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: 2, y: 4.5))
            mark.line(to: NSPoint(x: 5.5, y: 11.5))
            mark.line(to: NSPoint(x: 9, y: 4.5))
            mark.line(to: NSPoint(x: 12.5, y: 11.5))
            mark.line(to: NSPoint(x: 16, y: 4.5))
            mark.lineWidth = 3
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            NSColor.black.setStroke()
            mark.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()

    // A plain SwiftPM executable has no bundled AppIcon.icns.
    static let panelIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? menuIcon
}

enum TrafficTheme {
    static let panelBackground = adaptive(light: 0xF9F8F6, dark: 0x242422)
    static let cardBackground = adaptive(light: 0xFFFEFB, dark: 0x30302D)
    static let ink = adaptive(light: 0x272621, dark: 0xF5F3ED)
    static let secondaryInk = adaptive(light: 0x686660, dark: 0xB7B5AE)
    static let subtleBorder = ink.opacity(0.10)
    static let connected = adaptive(light: 0x32835D, dark: 0x75CC98)

    static let footerTime = adaptive(light: 0x85837D, dark: 0xA5A39C)
    static let quitIcon = adaptive(light: 0x686660, dark: 0xC2C1B9)
    static let quitBackground = adaptive(light: 0xEAE9E5, dark: 0x383835)
    static let quitHoverIcon = adaptive(light: 0xC44536, dark: 0xFF9287)
    static let quitHoverBackground = adaptive(light: 0xFCE8E6, dark: 0x503432)

    // The light palette needs stronger contrast for small text than for graphics.
    static let uploadText = adaptive(light: 0x706F69, dark: 0xC2C1B9)
    static let downloadText = adaptive(light: 0xB65331, dark: 0xF59F79)
    static let uploadLine = adaptive(light: 0x83837D, dark: 0xC2C1B9)
    static let downloadLine = adaptive(light: 0xD07049, dark: 0xF59F79)
    static let downloadFill = Color(.sRGB, red: 245/255, green: 159/255, blue: 121/255).opacity(0.12)
    static let downloadBar = adaptive(light: 0xC6633E, dark: 0xF59F79)
    static let track = adaptive(light: 0xEAE9E5, dark: 0x42423E)
    // Prominent buttons retain white labels in both appearances.
    static let action = Color(.sRGB, red: 169/255, green: 75/255, blue: 44/255)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }
}

struct MonitorStatus: View {
    let viewModel: MonitorViewModel

    private var throneTooltip: String {
        let status = viewModel.throneStatus
        var lines = [status.statusText]
        if let pid = status.guiPid { lines.append("Throne PID: \(pid)") }
        if let pid = status.corePid { lines.append("ThroneCore PID: \(pid)") }
        lines.append(status.realtimeAPINote)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        if viewModel.isDemo {
            Label("演示数据", systemImage: "play.rectangle")
                .font(.callout.weight(.medium))
                .foregroundStyle(TrafficTheme.downloadText)
                .help("模拟数据，不读取本机流量和代理状态")
        } else {
            HStack(spacing: 14) {
                status(viewModel.throneStatus.statusText, active: viewModel.throneStatus.isRunning)
                    .help(throneTooltip)
                status(viewModel.systemProxyStatus.isAnyEnabled ? "系统代理开启" : "系统代理关闭",
                       active: viewModel.systemProxyStatus.isAnyEnabled)
                    .help(viewModel.systemProxyStatus.endpointSummary)
            }
        }
    }

    private func status(_ title: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(active ? TrafficTheme.connected : TrafficTheme.secondaryInk)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(TrafficTheme.secondaryInk)
    }
}

struct AppIconView: View {
    let processName: String
    let lastPath: String?
    var size: CGFloat = 18

    var body: some View {
        if let nsImage = AppIconResolver.shared.icon(forProcessName: processName, lastPath: lastPath) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            Image(systemName: placeholder)
                .font(.system(size: size * 0.72))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }

    private var placeholder: String {
        switch processName {
        case "Demo Browser": "globe"
        case "Demo Mail": "envelope"
        case "Demo Drive": "externaldrive"
        case "Demo Studio": "slider.horizontal.3"
        case "Demo Music": "music.note"
        default: "app.dashed"
        }
    }
}

struct DatabaseHealthBanner: View {
    let health: DatabaseHealth
    let onOpenSettings: () -> Void
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tintColor)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(health.shortLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(health.detailMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("重试") { onRetry() }
                        .controlSize(.small)
                    Button("打开设置") { onOpenSettings() }
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tintColor.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tintColor.opacity(0.32), lineWidth: 1)
        )
    }

    private var iconName: String {
        switch health {
        case .connected: return "checkmark.circle.fill"
        case .missingFile: return "doc.questionmark.fill"
        case .permissionDenied: return "lock.shield.fill"
        case .schemaInvalid: return "exclamationmark.triangle.fill"
        case .unavailable: return "externaldrive.badge.exclamationmark"
        }
    }

    private var tintColor: Color {
        switch health {
        case .connected: return TrafficTheme.connected
        case .permissionDenied, .schemaInvalid: return .orange
        case .missingFile, .unavailable: return .red
        }
    }
}

struct ShareProgressBar: View {
    let share: Double
    let uploadRatio: Double

    var body: some View {
        GeometryReader { geo in
            let width = max(0, geo.size.width)
            let totalFill = max(share > 0 ? 2 : 0, width * min(1, max(0, share)))
            let upFill = totalFill * min(1, max(0, uploadRatio))
            let downFill = max(0, totalFill - upFill)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(TrafficTheme.track)
                HStack(spacing: 0) {
                    if downFill > 0 {
                        Rectangle().fill(TrafficTheme.downloadBar).frame(width: downFill)
                    }
                    if upFill > 0 {
                        Rectangle().fill(TrafficTheme.uploadLine).frame(width: upFill)
                    }
                }
                .clipShape(Capsule(style: .continuous))
            }
        }
        .frame(height: 5)
    }
}

struct DeltaBadge: View {
    let ratio: Double?
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            if let ratio {
                Image(systemName: ratio > 0.0005 ? "arrow.up.right" : (ratio < -0.0005 ? "arrow.down.right" : "minus"))
                    .font(.system(size: 9.5, weight: .bold))
            }
            Text(TrafficFormatter.formatDelta(ratio))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(TrafficTheme.ink)
    }
}

enum DateFormatting {
    static let timeOnly: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static let minuteShort: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static let dateShort: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let dateTimeShort: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static let monthDayHour: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()
}
