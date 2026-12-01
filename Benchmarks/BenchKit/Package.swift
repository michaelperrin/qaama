// swift-tools-version: 6.2
import PackageDescription

/// What the benchmarks share: timing, memory footprint, the report and its comparison with a baseline.
/// Never linked into the app.
let package = Package(
    name: "BenchKit",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BenchKit", targets: ["BenchKit"]),
    ],
    targets: [
        .target(
            name: "BenchKit",
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]
        ),
        .testTarget(name: "BenchKitTests", dependencies: ["BenchKit"]),
    ]
)
