// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TwinlyCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TwinlyCore", targets: ["TwinlyCore"]),
    ],
    targets: [
        .target(name: "TwinlyCore"),
        .testTarget(name: "TwinlyCoreTests", dependencies: ["TwinlyCore"]),
    ]
)
