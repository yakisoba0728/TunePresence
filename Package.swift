// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TunePresence",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "TunePresence", targets: ["TunePresence"]),
        .library(name: "TunePresenceCore", targets: ["TunePresenceCore"]),
    ],
    targets: [
        .target(
            name: "TunePresenceCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TunePresence",
            dependencies: ["TunePresenceCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TunePresenceCoreTests",
            dependencies: ["TunePresenceCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
