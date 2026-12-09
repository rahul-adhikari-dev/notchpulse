// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NotchPulse",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "NotchPulse",
            path: "Sources/NotchPulse",
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)
