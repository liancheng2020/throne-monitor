import Foundation
import Darwin
import Network

public struct InterfaceCounterSnapshot: Equatable, Sendable {
    public let name: String
    public let rxBytes: UInt64
    public let txBytes: UInt64

    public init(name: String, rxBytes: UInt64, txBytes: UInt64) {
        self.name = name
        self.rxBytes = rxBytes
        self.txBytes = txBytes
    }
}

public enum NetworkInterfaceFilter {
    private static let excludedPrefixes: [String] = [
        "lo", "gif", "stf", "awdl", "llw", "ap", "anpi",
        "bridge", "utun", "ipsec", "pktap", "vmnet", "vmenet",
        "feth", "XHC", "vhc"
    ]

    /// Includes active physical/external NICs (e.g., `en0`, `en1`, `pdp_ip*`) and excludes
    /// loopback (`lo0`, where local proxy traffic 127.0.0.1:2080 lives) and virtual/tunnel
    /// interfaces (`utun*`, `awdl*`, `bridge*`) to avoid double counting.
    public static func shouldInclude(interfaceName: String, flags: Int32) -> Bool {
        guard !interfaceName.isEmpty else { return false }
        let isUp = (flags & IFF_UP) != 0
        let isRunning = (flags & IFF_RUNNING) != 0
        let isLoopback = (flags & IFF_LOOPBACK) != 0
        guard isUp && isRunning && !isLoopback else { return false }

        for prefix in excludedPrefixes {
            if interfaceName.hasPrefix(prefix) {
                return false
            }
        }
        return true
    }
}

public struct NetworkCounterDeltaCalculator: Sendable {
    private var previousCounters: [String: InterfaceCounterSnapshot] = [:]
    private var previousTimestamp: Date?
    private let maxValidGapSeconds: TimeInterval

    public init(maxValidGapSeconds: TimeInterval = 15.0) {
        self.maxValidGapSeconds = maxValidGapSeconds
    }

    public mutating func reset() {
        previousCounters.removeAll()
        previousTimestamp = nil
    }

    public mutating func ingest(
        snapshots: [InterfaceCounterSnapshot],
        at timestamp: Date
    ) -> SpeedSample {
        let activeNames = snapshots.map(\.name).sorted()
        var currentMap: [String: InterfaceCounterSnapshot] = [:]
        currentMap.reserveCapacity(snapshots.count)
        for snap in snapshots {
            currentMap[snap.name] = snap
        }

        guard let prevTime = previousTimestamp else {
            previousCounters = currentMap
            previousTimestamp = timestamp
            return SpeedSample(
                timestamp: timestamp,
                uploadBytesPerSec: 0,
                downloadBytesPerSec: 0,
                activeInterfaces: activeNames
            )
        }

        let dt = timestamp.timeIntervalSince(prevTime)
        defer {
            previousCounters = currentMap
            previousTimestamp = timestamp
        }

        guard dt >= 0.05 && dt <= maxValidGapSeconds else {
            return SpeedSample(
                timestamp: timestamp,
                uploadBytesPerSec: 0,
                downloadBytesPerSec: 0,
                activeInterfaces: activeNames
            )
        }

        var deltaRx: UInt64 = 0
        var deltaTx: UInt64 = 0

        for (name, current) in currentMap {
            guard let prev = previousCounters[name] else {
                continue
            }
            if current.rxBytes >= prev.rxBytes {
                deltaRx &+= (current.rxBytes - prev.rxBytes)
            }
            if current.txBytes >= prev.txBytes {
                deltaTx &+= (current.txBytes - prev.txBytes)
            }
        }

        return SpeedSample(
            timestamp: timestamp,
            uploadBytesPerSec: Double(deltaTx) / dt,
            downloadBytesPerSec: Double(deltaRx) / dt,
            activeInterfaces: activeNames
        )
    }
}

public final class SystemNetworkCounterReader: Sendable {
    public init() {}

    public func readCounters() -> [InterfaceCounterSnapshot] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var bufferLength: Int = 0

        guard sysctl(&mib, UInt32(mib.count), nil, &bufferLength, nil, 0) == 0, bufferLength > 0 else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: bufferLength + 512)
        var actualLength = buffer.count
        guard sysctl(&mib, UInt32(mib.count), &buffer, &actualLength, nil, 0) == 0, actualLength > 0 else {
            return []
        }

        var results: [InterfaceCounterSnapshot] = []
        let hdrSize = MemoryLayout<if_msghdr>.size
        let hdr2Size = MemoryLayout<if_msghdr2>.size
        let sdlSize = MemoryLayout<sockaddr_dl>.size

        buffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0

            while offset + hdrSize <= actualLength {
                var hdr = if_msghdr()
                memcpy(&hdr, base.advanced(by: offset), hdrSize)
                let msgLen = Int(hdr.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= actualLength else { break }

                if hdr.ifm_type == UInt8(RTM_IFINFO2), offset + hdr2Size <= actualLength {
                    var hdr2 = if_msghdr2()
                    memcpy(&hdr2, base.advanced(by: offset), hdr2Size)

                    let sdlOffset = offset + hdr2Size
                    if sdlOffset + sdlSize <= offset + msgLen {
                        var sdl = sockaddr_dl()
                        memcpy(&sdl, base.advanced(by: sdlOffset), sdlSize)

                        if sdl.sdl_family == UInt8(AF_LINK) {
                            let nameLen = Int(sdl.sdl_nlen)
                            let nameStartInSdl = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) ?? 8
                            let absNameOffset = sdlOffset + nameStartInSdl
                            if nameLen > 0 && absNameOffset + nameLen <= offset + msgLen {
                                let nameBytes = UnsafeBufferPointer(
                                    start: base.advanced(by: absNameOffset).assumingMemoryBound(to: UInt8.self),
                                    count: nameLen
                                )
                                let name = String(decoding: nameBytes, as: UTF8.self)
                                let flags = Int32(hdr2.ifm_flags)
                                if NetworkInterfaceFilter.shouldInclude(interfaceName: name, flags: flags) {
                                    results.append(
                                        InterfaceCounterSnapshot(
                                            name: name,
                                            rxBytes: hdr2.ifm_data.ifi_ibytes,
                                            txBytes: hdr2.ifm_data.ifi_obytes
                                        )
                                    )
                                }
                            }
                        }
                    }
                }

                offset += msgLen
            }
        }

        return results
    }
}

public final class NetworkSpeedMonitor: @unchecked Sendable {
    private let reader = SystemNetworkCounterReader()
    private let queue = DispatchQueue(label: "com.thronemonitor.network-speed", qos: .utility)
    private var calculator = NetworkCounterDeltaCalculator()
    private var pathMonitor: NWPathMonitor?

    public init() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.resetBaseline()
        }
        monitor.start(queue: queue)
        self.pathMonitor = monitor
    }

    deinit {
        pathMonitor?.cancel()
    }

    public func resetBaseline() {
        queue.async { [weak self] in
            self?.calculator.reset()
        }
    }

    public func sample() async -> SpeedSample {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: SpeedSample(timestamp: Date(), uploadBytesPerSec: 0, downloadBytesPerSec: 0, activeInterfaces: []))
                    return
                }
                let snaps = self.reader.readCounters()
                let sample = self.calculator.ingest(snapshots: snaps, at: Date())
                continuation.resume(returning: sample)
            }
        }
    }
}
