// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DavesFeedbackKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DavesFeedbackShared", targets: ["DavesFeedbackShared"]),
        .library(name: "DavesFeedbackKit", targets: ["DavesFeedbackKit"]),
    ],
    targets: [
        .target(name: "DavesFeedbackShared"),
        .target(name: "DavesFeedbackKit", dependencies: ["DavesFeedbackShared"]),
        .testTarget(name: "DavesFeedbackSharedTests", dependencies: ["DavesFeedbackShared"]),
        .testTarget(name: "DavesFeedbackKitTests", dependencies: ["DavesFeedbackKit", "DavesFeedbackShared"]),
    ],
    swiftLanguageModes: [.v6]
)
