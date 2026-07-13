// swift-tools-version:6.0
import PackageDescription

// The logic lives in this package, not in the app target: reducers, the generated
// API client, and the graph simulation all build and test headlessly (`swift test`),
// leaving the Xcode app target as a thin SwiftUI shell.
let package = Package(
    name: "MyMind",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "MyMindAPI", targets: ["MyMindAPI"]),
        .library(name: "MyMindCore", targets: ["MyMindCore"])
    ],
    dependencies: [
        // Dependency budget (design D8): TCA, swift-openapi-generator/runtime, Nuke.
        // Anything else must displace one of these in review.
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.26.0"),
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.10.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.8.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", from: "1.1.0"),
        .package(url: "https://github.com/kean/Nuke", from: "12.8.0")
    ],
    targets: [
        .target(
            name: "MyMindAPI",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession")
            ],
            // Models and the HTTP client are generated from `openapi.json` at build
            // time — never hand-written, so the Swift surface cannot drift from the
            // shared contract.
            plugins: [.plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator")]
        ),
        .testTarget(name: "MyMindAPITests", dependencies: ["MyMindAPI"]),

        // Reducers, views and (later) the graph simulation. The app target is a shell
        // over this; everything here is exercised by `swift test` without a simulator.
        .target(
            name: "MyMindCore",
            dependencies: [
                "MyMindAPI",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
                .product(name: "Nuke", package: "Nuke"),
                .product(name: "NukeUI", package: "Nuke")
            ]
        ),
        .testTarget(name: "MyMindCoreTests", dependencies: ["MyMindCore"])
    ]
)
