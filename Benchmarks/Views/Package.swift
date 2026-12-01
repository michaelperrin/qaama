// swift-tools-version: 6.2
import PackageDescription

/// The app's real views measured off screen: the executable compiles the `Qaama/` folder through a
/// symbolic link (`Sources/QaamaViewBench/Qaama`), so nothing is copied and the app's code is never
/// touched. Never linked into the app.
let package = Package(
    name: "QaamaViewBench",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "qaama-view-bench", targets: ["QaamaViewBench"]),
    ],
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
            name: "QaamaViewBench",
            dependencies: ["BenchKit", "EditModel", "ImageIOKit", "RenderEngine", "LibraryKit", "EditorKit"],
            // What only builds inside the app: its `@main`, and what the app target bundles.
            exclude: [
                "Qaama/App/QaamaApp.swift",
                "Qaama/Info.plist",
                "Qaama/Qaama.entitlements",
                "Qaama/Resources",
            ],
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
    ]
)
