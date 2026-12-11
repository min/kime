// swift-tools-version: 6.2
import PackageDescription

/// Nuke as Kime's image loader. A standalone package so that Kime itself keeps no third-party
/// dependencies. It depends on the Kime checkout it lives in (`../..`). Build and test with
/// xcodebuild against an iOS simulator: `scripts/verify-integrations.sh`.
let settings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
]

let package = Package(
    name: "KimeNuke",
    platforms: [.iOS(.v26), .tvOS(.v26)],
    products: [
        .library(name: "KimeNuke", targets: ["KimeNuke"]),
    ],
    dependencies: [
        .package(name: "Kime", path: "../.."),
        .package(url: "https://github.com/kean/Nuke.git", from: "14.0.0"),
    ],
    targets: [
        .target(
            name: "KimeNuke",
            dependencies: [
                .product(name: "KimeNodes", package: "Kime"),
                .product(name: "Nuke", package: "Nuke"),
            ],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeNukeTests",
            dependencies: [
                "KimeNuke",
                .product(name: "KimeNodes", package: "Kime"),
                .product(name: "Nuke", package: "Nuke"),
            ],
            swiftSettings: settings
        ),
    ]
)
