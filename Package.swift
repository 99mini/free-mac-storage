// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiskTidy",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DiskTidy", targets: ["DiskTidy"]),
        .library(name: "DiskTidyCore", targets: ["DiskTidyCore"]),
    ],
    targets: [
        .target(name: "DiskTidyCore"),
        .executableTarget(name: "DiskTidy", dependencies: ["DiskTidyCore"]),
        .testTarget(name: "DiskTidyCoreTests", dependencies: ["DiskTidyCore"]),
    ]
)
