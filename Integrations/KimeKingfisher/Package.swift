// swift-tools-version: 6.2
import PackageDescription

/// Kingfisher as Kime's image loader. A standalone package so that Kime itself keeps no third-party
/// dependencies. It depends on the Kime checkout it lives in (`../..`). Build and test with
/// xcodebuild against an iOS simulator: `scripts/verify-integrations.sh`.
let settings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
]

let package = Package(
    name: "KimeKingfisher",
    platforms: [.iOS(.v26), .tvOS(.v26)],
    products: [
        .library(name: "KimeKingfisher", targets: ["KimeKingfisher"]),
    ],
    dependencies: [
        .package(name: "Kime", path: "../.."),
        .package(url: "https://github.com/onevcat/Kingfisher.git", from: "8.17.0"),
    ],
    targets: [
        .target(
            name: "KimeKingfisher",
            dependencies: [
                .product(name: "KimeNodes", package: "Kime"),
                .product(name: "Kingfisher", package: "Kingfisher"),
            ],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeKingfisherTests",
            dependencies: [
                "KimeKingfisher",
                .product(name: "KimeNodes", package: "Kime"),
                .product(name: "Kingfisher", package: "Kingfisher"),
            ],
            swiftSettings: settings
        ),
    ]
)
