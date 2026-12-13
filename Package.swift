// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DriveViewer",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "DriveViewer", targets: ["DriveViewer"])],
    targets: [
        .target(name: "DriveViewerCore"),
        .executableTarget(name: "DriveViewer", dependencies: ["DriveViewerCore"]),
        .testTarget(name: "DriveViewerCoreTests", dependencies: ["DriveViewerCore", "DriveViewer"])
    ]
)
