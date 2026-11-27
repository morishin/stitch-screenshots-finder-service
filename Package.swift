// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "screenshot-stitch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "screenshot-stitch", targets: ["screenshot-stitch"]),
    ],
    targets: [
        .target(name: "StitchCore"),
        .executableTarget(name: "screenshot-stitch", dependencies: ["StitchCore"]),
        .testTarget(
            name: "StitchCoreTests",
            dependencies: ["StitchCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
