// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodexQuotaMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "StatusLineKit"),
        .executableTarget(name: "QuotaStatusLine", dependencies: ["StatusLineKit"]),
        .executableTarget(name: "CodexQuotaMonitor", dependencies: ["StatusLineKit"]),
        .testTarget(name: "CodexQuotaMonitorTests", dependencies: ["CodexQuotaMonitor", "StatusLineKit"])
    ]
)
