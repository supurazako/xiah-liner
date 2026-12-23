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
    dependencies: [
        .package(url: "https://github.com/tree-sitter/swift-tree-sitter", from: "0.9.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-rust", from: "0.24.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-cpp", from: "0.23.0")
    ],
    targets: [
        .target(
            name: "XiahLinerCore",
            path: "Sources/XiahLinerCore"
        ),
        .target(
            name: "XiahLinerEditor",
            dependencies: [
                "XiahLinerCore",
                .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
                .product(name: "TreeSitterRust", package: "tree-sitter-rust"),
                .product(name: "TreeSitterCPP", package: "tree-sitter-cpp")
            ],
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
