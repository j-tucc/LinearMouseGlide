// swift-tools-version: 6.0
// Experiment: trackpad-like scrolling for a free-spinning wheel. Not part of the app.

import PackageDescription

let package = Package(
    name: "SmoothWheel",
    platforms: [.macOS(.v12)],
    dependencies: [.package(path: "../../Modules/GestureKit")],
    targets: [.executableTarget(name: "SmoothWheel", dependencies: ["GestureKit"])],
    swiftLanguageModes: [.v5]
)
