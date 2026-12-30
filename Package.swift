// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CClaude",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "CClaude", path: "Sources/CClaude")
    ]
)
