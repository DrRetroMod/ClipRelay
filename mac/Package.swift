// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipRelay",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ClipRelay", path: "Sources/ClipRelay"),
    ]
)
