import AppKit

// Run only in an interactive macOS session with both architectures available.
func check(_ arch: String, _ binary: String) throws -> Bool {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
    child.arguments = ["-\(arch)", binary, "--demo", "--open-analytics"]
    try child.run()
    defer {
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
    }

    let pid = child.processIdentifier
    let expected = arch == "arm64" ? NSBundleExecutableArchitectureARM64 : NSBundleExecutableArchitectureX86_64
    let deadline = Date().addingTimeInterval(20)
    while child.isRunning && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        guard let app = NSRunningApplication(processIdentifier: pid),
              app.isFinishedLaunching, app.executableArchitecture == expected,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { continue }
        if windows.contains(where: {
            ($0[kCGWindowOwnerPID as String] as? Int32) == pid &&
            ($0[kCGWindowLayer as String] as? Int) == 0 &&
            (($0[kCGWindowBounds as String] as? [String: Any])?["Width"] as? Double ?? 0) > 200
        }) {
            print("Demo window opened: \(arch)")
            return true
        }
    }
    return false
}

guard CommandLine.arguments.count == 2 else { exit(2) }
for arch in ["arm64", "x86_64"] {
    guard try check(arch, CommandLine.arguments[1]) else {
        print("No matching \(arch) demo window. Check the GUI session and Rosetta availability.")
        exit(1)
    }
}
