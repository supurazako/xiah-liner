// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "XiahLiner",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "XiahLinerCore", targets: ["XiahLinerCore"]),
        .library(name: "XiahLinerEditor", targets: ["XiahLinerEditor"]),
        .executable(name: "XiahLiner", targets: ["XiahLinerApp"])
    ],
    targets: [
        .target(
            name: "XiahLinerCore",
            path: "Sources/XiahLinerCore"
        ),
        .target(
            name: "XiahLinerEditor",
            dependencies: ["XiahLinerCore"],
            path: "Sources/XiahLinerEditor"
        ),
        .target(
            name: "XiahLinerUI",
            dependencies: ["XiahLinerCore", "XiahLinerEditor"],
            path: "Sources/XiahLinerUI"
        ),
        .executableTarget(
            name: "XiahLinerApp",
            dependencies: ["XiahLinerUI"],
            path: "Sources/XiahLinerApp"
        ),
        .testTarget(
            name: "XiahLinerCoreTests",
            dependencies: ["XiahLinerCore"],
            path: "Tests/XiahLinerCoreTests"
        ),
        .testTarget(
            name: "XiahLinerEditorTests",
            dependencies: ["XiahLinerEditor", "XiahLinerCore"],
            path: "Tests/XiahLinerEditorTests"
        ),
        .testTarget(
            name: "XiahLinerUITests",
            dependencies: ["XiahLinerUI", "XiahLinerCore", "XiahLinerEditor"],
            path: "Tests/XiahLinerUITests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
