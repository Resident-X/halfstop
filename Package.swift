// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Halfstop",
    platforms: [.macOS(.v14)],
    targets: [
        // All behaviour, with no input, output or clock of its own.
        .target(name: "HalfstopCore"),
        // The menu bar panel, Bluetooth, the camera, the real timer and the settings file.
        .executableTarget(name: "Halfstop", dependencies: ["HalfstopCore"]),
        .testTarget(name: "HalfstopCoreTests", dependencies: ["HalfstopCore", "Halfstop"]),
    ]
)
