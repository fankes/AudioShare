// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AudioShare",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "AudioShare", targets: ["AudioShare"]),
    ],
    targets: [
        .executableTarget(name: "AudioShare", resources: [.process("Resources")]),
        .testTarget(name: "AudioShareTests", dependencies: ["AudioShare"]),
    ],
)
