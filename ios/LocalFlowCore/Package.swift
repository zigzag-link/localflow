// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalFlowCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "LocalFlowCore", targets: ["LocalFlowCore"])],
    targets: [
        .target(name: "LocalFlowCore"),
        .testTarget(name: "LocalFlowCoreTests", dependencies: ["LocalFlowCore"], exclude: ["pc-harness.js"]),
    ],
    swiftLanguageModes: [.v6]
)
