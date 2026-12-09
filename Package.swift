// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeCow",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ClaudeCowCore", targets: ["ClaudeCowCore"]),
        .executable(name: "ClaudeCow", targets: ["ClaudeCow"]),
    ],
    targets: [
        .target(
            name: "ClaudeCowCore",
            path: "Sources/ClaudeCowCore"
        ),
        .executableTarget(
            name: "ClaudeCow",
            dependencies: ["ClaudeCowCore"],
            path: "Sources/ClaudeCow"
        ),
        .testTarget(
            name: "ClaudeCowCoreTests",
            dependencies: ["ClaudeCowCore"],
            path: "Tests/ClaudeCowCoreTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
