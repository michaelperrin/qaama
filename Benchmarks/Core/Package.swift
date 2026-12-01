// swift-tools-version: 6.2
import PackageDescription

// What the packages cost, measured without the app: renders per slider move as the canvas draws
// them, the editor's work on the main actor, retouch fills, library scans and writes, exports.
// Hermetic: every image is generated into a temporary folder. Never linked into the app.
let package = Package(
    name: "QaamaCoreBench",
    platforms: [.macOS("27.0")],
    dependencies: [
        .package(path: "../BenchKit"),
        .package(path: "../../Packages/EditModel"),
        .package(path: "../../Packages/ImageIOKit"),
        .package(path: "../../Packages/RenderEngine"),
        .package(path: "../../Packages/LibraryKit"),
        .package(path: "../../Packages/EditorKit"),
    ],
    targets: [
        .executableTarget(
            name: "qaama-bench",
            dependencies: [
                "BenchKit",
                .product(name: "EditModel", package: "EditModel"),
                .product(name: "ImageIOKit", package: "ImageIOKit"),
                .product(name: "RenderEngine", package: "RenderEngine"),
                .product(name: "LibraryKit", package: "LibraryKit"),
                .product(name: "EditorKit", package: "EditorKit"),
            ],
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
    ]
)
