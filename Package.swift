// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Underway",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "UnderwayCore"),
        .executableTarget(name: "underway-cli", dependencies: ["UnderwayCore"]),
        .executableTarget(name: "UnderwayApp", dependencies: ["UnderwayCore"]),
        .testTarget(name: "UnderwayCoreTests", dependencies: ["UnderwayCore", "UnderwayApp"]),
    ]
)
