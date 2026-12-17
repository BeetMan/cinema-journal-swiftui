// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MovieTrackerCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "MovieTrackerCore", targets: ["MovieTrackerCore"]),
    ],
    targets: [
        .target(
            name: "MovieTrackerCore",
            path: "Sources/MovieTrackerCore"
        ),
        .testTarget(
            name: "MovieTrackerCoreTests",
            dependencies: ["MovieTrackerCore"],
            path: "Tests/MovieTrackerCoreTests"
        ),
    ]
)
