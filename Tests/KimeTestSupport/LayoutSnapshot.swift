import CoreGraphics
import Foundation
import KimeLayout

/// Identifies the upstream reference image of a layout snapshot test.
///
/// FBSnapshotTestCase names images `<testName>[_<identifier>]@3x.png` inside a directory named after
/// the suite; `Fixtures.referenceImage(suite:name:)` resolves them. KimeDisplay can render the same
/// layout and compare it with `imageURL` pixel by pixel.
public struct SnapshotReference: Sendable, Equatable, CustomStringConvertible {
    /// Upstream suite (directory) name, e.g. `"ASStackLayoutSpecSnapshotTests"`.
    public let suite: String
    /// Upstream test method name, e.g. `"testStackLayoutSpecWithJustify"`.
    public let test: String
    /// Upstream snapshot identifier, or `nil` when the test passed none.
    public let identifier: String?

    public init(suite: String, test: String, identifier: String? = nil) {
        self.suite = suite
        self.test = test
        self.identifier = identifier
    }

    /// File name without scale suffix: `test` or `test_identifier`.
    public var imageName: String {
        guard let identifier, !identifier.isEmpty else { return test }
        return "\(test)_\(identifier)"
    }

    /// The reference PNG, or `nil` if the fixture is missing.
    public var imageURL: URL? {
        Fixtures.referenceImage(suite: suite, name: imageName)
    }

    public var description: String {
        "\(suite)/\(imageName)"
    }
}

/// The result of laying out a spec in a test host: the host's size (the size of the reference image,
/// in points) and the frame of each subnode in the host's coordinates.
public struct FrameTree: Sendable, CustomStringConvertible {
    /// One subnode's frame; `nil` when the subnode is not in the flattened layout (not rendered).
    public struct Entry: Sendable {
        public let name: String
        public let color: TestColor
        public let frame: CGRect?
    }

    /// The reference image this tree corresponds to.
    public let reference: SnapshotReference
    /// Size of the host, i.e. the bounds the snapshot renders.
    public let size: CGSize
    /// Subnodes in draw order (the `subnodes` order; later entries are drawn on top).
    public let entries: [Entry]

    public init(reference: SnapshotReference, size: CGSize, entries: [Entry]) {
        self.reference = reference
        self.size = size
        self.entries = entries
    }

    /// The frame of the subnode named `name`.
    public subscript(name: String) -> CGRect? {
        entries.first { $0.name == name }?.frame
    }

    public var description: String {
        var lines = ["\(reference) size=\(size)"]
        for entry in entries {
            lines.append("  \(entry.name): \(entry.frame.map { "\($0)" } ?? "not laid out")")
        }
        return lines.joined(separator: "\n")
    }
}

/// Lays out specs the way upstream's `ASLayoutSpecSnapshotTestCase.testLayoutSpec:sizeRange:subnodes:identifier:` does.
public enum LayoutSnapshot {
    /// Embeds `spec` in a `TestHost`, sizes the host with `host.layoutThatFits(sizeRange)` (upstream
    /// `ASDisplayNodeSizeToFitSizeRange`), and returns the host size and each subnode's frame from
    /// the flattened layout.
    ///
    /// - Parameters:
    ///   - spec: The spec under test.
    ///   - sizeRange: The range the host is sized to fit.
    ///   - subnodes: Every node used in the spec, in upstream's `subnodes:` order (= draw order).
    ///   - reference: The upstream reference image this layout must reproduce.
    public static func layout(
        _ spec: any LayoutContainer,
        sizeRange: SizeRange,
        subnodes: [TestNode],
        reference: SnapshotReference
    ) -> FrameTree {
        let host = TestHost(spec: spec)
        let layout = host.measure(sizeRange: sizeRange)
        let entries = subnodes.map { node in
            FrameTree.Entry(name: node.name, color: node.color, frame: layout.frame(element: node))
        }
        return FrameTree(reference: reference, size: layout.size, entries: entries)
    }
}
