import Foundation

// Stand-in for the package's KimeTestSupport module (a test-only target, not a product, so this
// project cannot depend on it) with just what Tests/KimeNodesTests/Text/TextNodePerformanceTests.swift
// uses: the upstream test resources, copied into the KimeNodesPerf test bundle.

public enum Fixtures {
    /// File from upstream `Tests/TestResources`, e.g. `resource("AttributedStringsFixture0.plist")`.
    public static func resource(_ name: String) -> URL {
        let bundle = Bundle(identifier: "dev.kime.bench.KimeNodesPerf")
            ?? Bundle.allBundles.first { $0.bundlePath.hasSuffix("KimeNodesPerf.xctest") }
        guard let url = bundle?.resourceURL?.appendingPathComponent(name) else {
            fatalError("KimeNodesPerf.xctest not loaded")
        }
        return url
    }
}
