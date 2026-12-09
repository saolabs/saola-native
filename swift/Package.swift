// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SaolaKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "SaolaKit", targets: ["SaolaKit"])],
    targets: [
        .target(name: "SaolaKit"),
        .testTarget(name: "SaolaKitTests", dependencies: ["SaolaKit"]),
    ]
)
