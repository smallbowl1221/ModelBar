// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ModelBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ModelBar", targets: ["ModelBar"])],
    targets: [
        .target(name: "ModelBarNative"),
        .target(name: "ModelBarCore", dependencies: ["ModelBarNative"]),
        .executableTarget(name: "ModelBar", dependencies: ["ModelBarCore", "ModelBarNative"]),
        .testTarget(name: "ModelBarCoreTests", dependencies: ["ModelBarCore"])
    ]
)
