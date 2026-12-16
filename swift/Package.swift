// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SaolaNative",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "SaolaNative", targets: ["SaolaNative"])],
    targets: [
        .target(name: "SaolaNative"),
        .testTarget(name: "SaolaNativeTests", dependencies: ["SaolaNative"]),
    ]
)
