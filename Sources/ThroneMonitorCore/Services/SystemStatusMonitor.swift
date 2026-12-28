import Foundation
import SystemConfiguration
import ServiceManagement
import AppKit
import Darwin

// MARK: - System Proxy Reader

public enum SystemProxyReader {
    public static func readStatus() -> SystemProxyStatus {
        guard let rawDict = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return .disabled
        }
        return parse(rawDict)
    }

    public static func parse(_ dict: [String: Any]) -> SystemProxyStatus {
        let httpEnabled = (dict[kSCPropNetProxiesHTTPEnable as String] as? NSNumber)?.intValue == 1
        let httpHost = dict[kSCPropNetProxiesHTTPProxy as String] as? String
        let httpPort = (dict[kSCPropNetProxiesHTTPPort as String] as? NSNumber)?.intValue

        let httpsEnabled = (dict[kSCPropNetProxiesHTTPSEnable as String] as? NSNumber)?.intValue == 1
        let httpsHost = dict[kSCPropNetProxiesHTTPSProxy as String] as? String
        let httpsPort = (dict[kSCPropNetProxiesHTTPSPort as String] as? NSNumber)?.intValue

        let socksEnabled = (dict[kSCPropNetProxiesSOCKSEnable as String] as? NSNumber)?.intValue == 1
        let socksHost = dict[kSCPropNetProxiesSOCKSProxy as String] as? String
        let socksPort = (dict[kSCPropNetProxiesSOCKSPort as String] as? NSNumber)?.intValue

        return SystemProxyStatus(
            httpEnabled: httpEnabled,
            httpHost: httpHost,
            httpPort: httpPort,
            httpsEnabled: httpsEnabled,
            httpsHost: httpsHost,
            httpsPort: httpsPort,
            socksEnabled: socksEnabled,
            socksHost: socksHost,
            socksPort: socksPort
        )
    }
}

// MARK: - Throne Process Detector

public enum ThroneProcessDetector {
    private static let realtimeNote = "Throne 未开放非特权本地实时统计接口，代理流量按 SQLite 分钟级统计"

    /// Detects `Throne` GUI and `ThroneCore` (which may run as root) via BSD `sysctl(KERN_PROC_ALL)`
    /// without spawning subprocesses or requiring elevated privileges.
    public static func detectStatus() -> ThroneRuntimeStatus {
        var guiPid: Int32? = nil
        var corePid: Int32? = nil

        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var byteSize: Int = 0
        if sysctl(&mib, UInt32(mib.count), nil, &byteSize, nil, 0) == 0, byteSize > 0 {
            let strideSize = MemoryLayout<kinfo_proc>.stride
            let count = (byteSize / strideSize) + 16
            var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
            var actualSize = count * strideSize
            if sysctl(&mib, UInt32(mib.count), &procs, &actualSize, nil, 0) == 0 {
                let procCount = actualSize / strideSize
                for idx in 0..<procCount {
                    let proc = procs[idx]
                    let pid = proc.kp_proc.p_pid
                    guard pid > 0 else { continue }
                    let comm = withUnsafeBytes(of: proc.kp_proc.p_comm) { raw -> String in
                        let bytes = raw.prefix { $0 != 0 }
                        return String(decoding: bytes, as: UTF8.self)
                    }
                    if comm == "Throne" {
                        guiPid = pid
                    } else if comm == "ThroneCore" {
                        corePid = pid
                    } else if comm.hasPrefix("Throne") {
                        // Fallback check using proc_pidpath for same-user processes
                        var pathBuf = [CChar](repeating: 0, count: 4096)
                        let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
                        if len > 0 {
                            let fullPath = pathBuf.withUnsafeBytes { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                            if fullPath.hasSuffix("/Throne") {
                                guiPid = pid
                            } else if fullPath.hasSuffix("/ThroneCore") {
                                corePid = pid
                            }
                        }
                    }
                }
            }
        }

        return ThroneRuntimeStatus(
            isGuiRunning: guiPid != nil,
            isCoreRunning: corePid != nil,
            guiPid: guiPid,
            corePid: corePid,
            realtimeAPIAvailable: false,
            realtimeAPINote: realtimeNote
        )
    }
}

// MARK: - App Icon Resolver

@MainActor
public final class AppIconResolver {
    public static let shared = AppIconResolver()

    private let cache = NSCache<NSString, NSImage>()
    private let misses = NSCache<NSString, NSDate>()

    private init() {
        cache.countLimit = 200
        misses.countLimit = 200
    }

    public func icon(forProcessName processName: String, lastPath: String?) -> NSImage? {
        guard let lastPath, !lastPath.isEmpty else { return nil }
        let key = lastPath as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        if let until = misses.object(forKey: key), until.timeIntervalSinceNow > 0 { return nil }
        let targetPath = Self.extractAppBundlePath(from: lastPath) ?? lastPath
        guard FileManager.default.fileExists(atPath: targetPath) else {
            misses.setObject(NSDate(timeIntervalSinceNow: 30), forKey: key)
            return nil
        }
        let image = NSWorkspace.shared.icon(forFile: targetPath)
        image.size = NSSize(width: 20, height: 20)
        cache.setObject(image, forKey: key)
        return image
    }

    public static func extractAppBundlePath(from executablePath: String) -> String? {
        // Find outermost .app bundle (e.g. /Applications/Google Chrome.app/Contents/... -> /Applications/Google Chrome.app)
        let components = (executablePath as NSString).pathComponents
        var built: [String] = []
        for comp in components {
            built.append(comp)
            if comp.hasSuffix(".app") {
                let candidate = NSString.path(withComponents: built)
                if FileManager.default.fileExists(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }
}

// MARK: - Launch at Login

public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable(String)

    public var description: String {
        switch self {
        case .enabled: return "已启用"
        case .disabled: return "已关闭"
        case .requiresApproval: return "需在系统设置 → 登录项中允许"
        case .unavailable(let reason): return "当前不可用（\(reason)）"
        }
    }
}

public enum LaunchAtLoginService {
    public static func currentStatus() -> LaunchAtLoginStatus {
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            return .unavailable("仅 .app 应用包支持注册登录项")
        }
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .notRegistered: return .disabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .unavailable("未找到应用包")
        @unknown default: return .disabled
        }
    }

    public static func setEnabled(_ enabled: Bool) -> Result<LaunchAtLoginStatus, Error> {
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            return .success(.unavailable("仅 .app 应用包支持注册登录项"))
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return .success(currentStatus())
        } catch {
            return .failure(error)
        }
    }
}
