// swift-tools-version: 6.0
// A throwaway guide for DEC-CAMERA-OBSERVATION. The application never uses it. It is deleted once the decision is made.
import PackageDescription

let package = Package(
  name: "call-trial",
  platforms: [.macOS(.v14)],
  targets: [
    // The whole flow and every rule. It is given the camera, the signs, the answers and the time.
    .target(name: "Trial"),
    // The terminal, the camera, the signs and the kept file of a real Mac.
    .executableTarget(
      name: "call-trial", dependencies: ["Trial"], exclude: ["Info.plist"],
      linkerSettings: [
        .unsafeFlags([
          "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
          "-Xlinker", "\(Context.packageDirectory)/Sources/call-trial/Info.plist",
        ])
      ]),
    .testTarget(name: "TrialTests", dependencies: ["Trial", "call-trial"]),
  ]
)
