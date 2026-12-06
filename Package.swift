// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AudioShare",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "AudioShare", targets: ["AudioShare"]),
    ],
    targets: [
        .executableTarget(name: "AudioShare"),
        .testTarget(name: "AudioShareTests", dependencies: ["AudioShare"]),
    ],
)
