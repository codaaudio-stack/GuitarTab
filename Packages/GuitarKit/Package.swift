// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GuitarKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GuitarKit", targets: ["GuitarKit"]),
    ],
    targets: [
        .target(name: "GuitarKit"),
        .testTarget(name: "GuitarKitTests", dependencies: ["GuitarKit"]),
    ]
)
