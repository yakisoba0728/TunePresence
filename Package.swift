// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TunePresence",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "TunePresence", targets: ["TunePresence"]),
        .library(name: "TunePresenceCore", targets: ["TunePresenceCore"]),
        .library(name: "TunePresenceL10n", targets: ["TunePresenceL10n"]),
    ],
    targets: [
        .target(
            name: "TunePresenceCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "TunePresenceL10n",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TunePresence",
            dependencies: ["TunePresenceCore", "TunePresenceL10n"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TunePresenceAppTests",
            dependencies: ["TunePresence", "TunePresenceCore", "TunePresenceL10n"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TunePresenceCoreTests",
            dependencies: ["TunePresenceCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TunePresenceL10nTests",
            dependencies: ["TunePresenceL10n"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
