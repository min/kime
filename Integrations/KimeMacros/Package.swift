// swift-tools-version: 6.2
import CompilerPluginSupport
import PackageDescription

/// Swift macros for Kime (`@NodeLayout`). A standalone package so that Kime itself keeps no
/// dependency on swift-syntax. It depends on the Kime checkout it lives in (`../..`). Build and test
/// with xcodebuild against an iOS simulator: `scripts/verify-integrations.sh`.
///
/// The macro logic lives in a plain library target (`KimeMacrosImplementation`) so that its
/// expansion tests build and run on the simulator like the other tests; the compiler plug-in
/// (`KimeMacrosPlugin`) only registers it.
let settings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
]

let package = Package(
    name: "KimeMacros",
    platforms: [.iOS(.v26), .tvOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "KimeMacros", targets: ["KimeMacros"]),
    ],
    dependencies: [
        .package(name: "Kime", path: "../.."),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", "602.0.0"..<"700.0.0"),
    ],
    targets: [
        .target(
            name: "KimeMacrosImplementation",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            ],
            swiftSettings: settings
        ),
        .macro(
            name: "KimeMacrosPlugin",
            dependencies: [
                "KimeMacrosImplementation",
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ],
            swiftSettings: settings
        ),
        .target(
            name: "KimeMacros",
            dependencies: [
                "KimeMacrosPlugin",
                .product(name: "KimeDisplay", package: "Kime"),
                .product(name: "KimeLayout", package: "Kime"),
            ],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeMacrosExpansionTests",
            dependencies: [
                "KimeMacrosImplementation",
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
            ],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeMacrosTests",
            dependencies: [
                "KimeMacros",
                .product(name: "Kime", package: "Kime"),
            ],
            swiftSettings: settings
        ),
    ]
)
