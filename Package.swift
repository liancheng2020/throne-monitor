// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ThroneMonitor",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ThroneMonitorCore", targets: ["ThroneMonitorCore"]),
        .executable(name: "ThroneMonitor", targets: ["ThroneMonitor"]),
        .executable(name: "ThroneMonitorAudit", targets: ["ThroneMonitorAudit"])
    ],
    targets: [
        .target(
            name: "ThroneMonitorCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "ThroneMonitor",
            dependencies: ["ThroneMonitorCore"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "ThroneMonitorAudit",
            dependencies: ["ThroneMonitorCore"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "ThroneMonitorTests",
            dependencies: ["ThroneMonitorCore"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)
