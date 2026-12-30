// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MouseCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MouseCore", targets: ["MouseCore"])],
    targets: [
        .target(name: "MouseCore"),
        .testTarget(name: "MouseCoreTests", dependencies: ["MouseCore"]),
    ]
)
