// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Reverbird",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PlayerCore"),
        .executableTarget(name: "Reverbird", dependencies: ["PlayerCore"]),
        .testTarget(name: "PlayerCoreTests", dependencies: ["PlayerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
