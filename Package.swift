// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FreeMacStorage",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FreeMacStorage", targets: ["FreeMacStorage"]),
        .library(name: "FreeMacStorageCore", targets: ["FreeMacStorageCore"]),
    ],
    targets: [
        .target(name: "FreeMacStorageCore"),
        .executableTarget(name: "FreeMacStorage", dependencies: ["FreeMacStorageCore"]),
        .testTarget(name: "FreeMacStorageCoreTests", dependencies: ["FreeMacStorageCore"]),
    ]
)
