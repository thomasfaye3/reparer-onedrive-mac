// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ReparerOneDrive",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "ReparerOneDrive", path: "Sources/ReparerOneDrive")
    ]
)
