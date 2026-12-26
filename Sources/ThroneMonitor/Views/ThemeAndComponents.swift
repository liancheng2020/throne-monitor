import SwiftUI
import AppKit
import ThroneMonitorCore

enum TrafficTheme {
    static let uploadColor = Color.orange
    static let downloadColor = Color.blue
    static let totalAccent = Color.accentColor

    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let subtleBorder = Color(nsColor: .separatorColor).opacity(0.6)
}

struct StatusPill: View {
    let title: String
    let symbol: String
    let isPositive: Bool
    var tooltip: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isPositive ? Color.green : Color.secondary.opacity(0.6))
                .frame(width: 6, height: 6)
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill((isPositive ? Color.green : Color.secondary).opacity(0.12))
        )
        .foregroundStyle(isPositive ? Color.primary : Color.secondary)
        .help(tooltip ?? title)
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
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.72))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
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
        case .connected: return .green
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
                    .fill(Color.primary.opacity(0.08))
                HStack(spacing: 0) {
                    if downFill > 0 {
                        Rectangle().fill(TrafficTheme.downloadColor.opacity(0.85)).frame(width: downFill)
                    }
                    if upFill > 0 {
                        Rectangle().fill(TrafficTheme.uploadColor.opacity(0.85)).frame(width: upFill)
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
        .foregroundStyle(color)
    }

    private var color: Color {
        guard let ratio else { return .secondary }
        if ratio > 0.0005 { return TrafficTheme.uploadColor }
        if ratio < -0.0005 { return .green }
        return .secondary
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
