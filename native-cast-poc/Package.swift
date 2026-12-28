// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NativeCastCore",
    platforms: [
        .iOS(.v15),
        .macOS(.v12)
    ],
    products: [
        .library(name: "NativeCastCore", targets: ["NativeCastCore"])
    ],
    targets: [
        .target(name: "NativeCastCore"),
        .testTarget(name: "NativeCastCoreTests", dependencies: ["NativeCastCore"])
    ]
)
