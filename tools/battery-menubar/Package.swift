// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardBattery",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BatteryCore"),
        .executableTarget(name: "KeyboardBattery", dependencies: ["BatteryCore"]),
        .testTarget(name: "BatteryCoreTests", dependencies: ["BatteryCore"]),
    ],
    swiftLanguageModes: [.v6]
)
