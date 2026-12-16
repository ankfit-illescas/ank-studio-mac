// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ANKStudio",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ANKStudio",
            path: "Sources/ANKStudio"
        ),
        .testTarget(
            name: "ANKStudioTests",
            dependencies: ["ANKStudio"],
            path: "Tests/ANKStudioTests"
        )
    ]
)
