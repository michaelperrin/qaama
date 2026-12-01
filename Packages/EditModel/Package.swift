// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "EditModel",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "EditModel", targets: ["EditModel"]),
    ],
    targets: [
        .target(
            name: "EditModel",
            // Pure data and the formulas of the adjustments, some evaluated for every entry of a
            // lookup table (`HSL.Evaluator`, `ColorRange.weight`: tens of thousands of colors per
            // slider move). Always optimized, as RenderEngine's pixel targets are, since the app is
            // developed and tested in Debug builds.
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .debug)),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
        .testTarget(
            name: "EditModelTests",
            dependencies: ["EditModel"]
        ),
    ]
)
