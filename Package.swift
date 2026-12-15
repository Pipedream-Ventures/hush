// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hush",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(
            name: "Hush",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
