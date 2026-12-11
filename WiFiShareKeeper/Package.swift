// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WiFiShareKeeper",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "WiFiShareKeeper"),
        .executableTarget(name: "SharingHelper"),
        .testTarget(name: "SharingHelperTests", dependencies: ["SharingHelper"]),
    ]
)
