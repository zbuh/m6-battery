// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "M6Battery",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "M6Battery", path: "Sources/M6Battery")
    ]
)
