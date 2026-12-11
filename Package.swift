// swift-tools-version: 6.2
import Foundation
import PackageDescription

/// KIME_PURE=1 restricts the package to the UIKit-free modules so that
/// `swift build` / `swift test` work on the macOS host. Without it the full
/// package is declared (build with xcodebuild against an iOS simulator).
let pureOnly = ProcessInfo.processInfo.environment["KIME_PURE"] != nil

let settings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
]

// MARK: UIKit-free modules (macOS + iOS + tvOS)

var products: [Product] = [
    .library(name: "KimeCore", targets: ["KimeCore"]),
    .library(name: "KimeLayout", targets: ["KimeLayout"]),
    .library(name: "KimeData", targets: ["KimeData"]),
    .library(name: "KimeMarkdown", targets: ["KimeMarkdown"]),
]

var targets: [Target] = [
    .target(name: "KimeCore", swiftSettings: settings),
    .target(name: "KimeLayout", dependencies: ["KimeCore"], swiftSettings: settings),
    .target(name: "KimeData", dependencies: ["KimeCore", "KimeLayout"], swiftSettings: settings),
    // Markdown parser, document model and code highlighter: no UIKit, no dependencies.
    .target(name: "KimeMarkdown", swiftSettings: settings),

    .target(
        name: "KimeTestSupport",
        dependencies: ["KimeCore", "KimeLayout"],
        path: "Tests/KimeTestSupport",
        resources: [.copy("Fixtures")],
        swiftSettings: settings
    ),

    .testTarget(name: "KimeCoreTests", dependencies: ["KimeCore", "KimeTestSupport"], swiftSettings: settings),
    .testTarget(name: "KimeLayoutTests", dependencies: ["KimeLayout", "KimeTestSupport"], swiftSettings: settings),
    .testTarget(name: "KimeDataTests", dependencies: ["KimeData", "KimeTestSupport"], swiftSettings: settings),
    .testTarget(
        name: "KimeMarkdownTests",
        dependencies: ["KimeMarkdown"],
        resources: [.copy("Fixtures")],
        swiftSettings: settings
    ),
]

// MARK: UIKit modules (iOS + tvOS)

if !pureOnly {
    products += [
        .library(name: "Kime", targets: ["Kime"]),
        .library(name: "KimeText", targets: ["KimeText"]),
        .library(name: "KimeDisplay", targets: ["KimeDisplay"]),
        .library(name: "KimeNodes", targets: ["KimeNodes"]),
        .library(name: "KimeLists", targets: ["KimeLists"]),
        .library(name: "KimeControllers", targets: ["KimeControllers"]),
        .library(name: "KimeMarkdownUI", targets: ["KimeMarkdownUI"]),
        .library(name: "KimeSwiftUI", targets: ["KimeSwiftUI"]),
    ]

    targets += [
        .target(name: "KimeText", dependencies: ["KimeCore"], swiftSettings: settings),
        .target(name: "KimeDisplay", dependencies: ["KimeCore", "KimeLayout"], swiftSettings: settings),
        .target(
            name: "KimeNodes",
            dependencies: ["KimeCore", "KimeLayout", "KimeText", "KimeDisplay"],
            swiftSettings: settings
        ),
        .target(
            name: "KimeLists",
            dependencies: ["KimeCore", "KimeLayout", "KimeData", "KimeDisplay", "KimeNodes"],
            swiftSettings: settings
        ),
        .target(
            name: "KimeControllers",
            dependencies: ["KimeCore", "KimeLayout", "KimeData", "KimeText", "KimeDisplay", "KimeNodes", "KimeLists"],
            swiftSettings: settings
        ),
        // Markdown shown with nodes: one node per block, updated in place as the source grows.
        .target(
            name: "KimeMarkdownUI",
            dependencies: [
                "KimeCore", "KimeLayout", "KimeData", "KimeText", "KimeDisplay", "KimeNodes", "KimeLists",
                "KimeMarkdown",
            ],
            swiftSettings: settings
        ),
        // SwiftUI hosting bridge for Kime nodes, collections, and streaming Markdown.
        .target(
            name: "KimeSwiftUI",
            dependencies: [
                "KimeCore", "KimeLayout", "KimeData", "KimeDisplay", "KimeNodes", "KimeLists",
                "KimeMarkdown", "KimeMarkdownUI",
            ],
            swiftSettings: settings
        ),
        .target(
            name: "Kime",
            dependencies: [
                "KimeCore", "KimeLayout", "KimeData", "KimeText",
                "KimeDisplay", "KimeNodes", "KimeLists", "KimeControllers",
                "KimeMarkdown", "KimeMarkdownUI", "KimeSwiftUI",
            ],
            swiftSettings: settings
        ),

        // Compiled on every gate: public API used the way an app would use it,
        // with no unsafe concurrency annotations. See Docs/Porting/CONVENTIONS.md.
        .testTarget(
            name: "KimeClientConformance",
            dependencies: ["Kime"],
            path: "Sources/KimeClientConformance",
            swiftSettings: settings
        ),

        .target(
            name: "KimeUITestSupport",
            dependencies: ["KimeTestSupport", "KimeCore", "KimeLayout", "KimeDisplay"],
            path: "Tests/KimeUITestSupport",
            swiftSettings: settings
        ),

        .testTarget(name: "KimeTextTests", dependencies: ["KimeText", "KimeTestSupport"], swiftSettings: settings),
        .testTarget(
            name: "KimeDisplayTests",
            dependencies: ["KimeDisplay", "KimeTestSupport", "KimeUITestSupport"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeNodesTests",
            dependencies: ["KimeNodes", "KimeTestSupport", "KimeUITestSupport"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeListsTests",
            dependencies: ["KimeLists", "KimeTestSupport", "KimeUITestSupport"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeMarkdownUITests",
            dependencies: ["KimeMarkdownUI", "KimeMarkdown", "KimeTestSupport", "KimeUITestSupport"],
            exclude: ["ReferenceImages"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeControllersTests",
            dependencies: ["KimeControllers", "KimeTestSupport", "KimeUITestSupport"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "KimeSwiftUITests",
            dependencies: [
                "KimeSwiftUI", "KimeCore", "KimeLayout", "KimeData", "KimeText", "KimeDisplay",
                "KimeNodes", "KimeLists", "KimeMarkdown", "KimeMarkdownUI",
                "KimeTestSupport", "KimeUITestSupport",
            ],
            swiftSettings: settings
        ),
    ]
}

let package = Package(
    name: "Kime",
    platforms: [.iOS(.v26), .tvOS(.v26), .macOS(.v26)],
    products: products,
    targets: targets
)
