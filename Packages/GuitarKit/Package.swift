// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GuitarKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GuitarKit", targets: ["GuitarKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "GuitarKit", dependencies: [.product(name: "Atomics", package: "swift-atomics")]),
        .testTarget(name: "GuitarKitTests", dependencies: ["GuitarKit"]),
    ]
)
