import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

/// Renders the showcase document (every element) in light and dark, narrow and wide, and at a large
/// Dynamic Type size; writes the PNGs to `.dd/markdown-showcase/` for looking at and compares them with
/// the references in `ReferenceImages/` (a missing reference is recorded).
///
/// References are recorded on iPhone 17, iOS 26.5 (`scripts/sim.sh`); other runtimes render text
/// differently. To re-record, delete the reference PNGs and run the suite.
@Suite(.serialized) @MainActor struct MarkdownShowcaseTests {
    struct Variant: Sendable, CustomTestStringConvertible {
        var name: String
        var width: CGFloat
        var dark = false
        var category: UIContentSizeCategory = .large
        var rightToLeft = false
        var testDescription: String {
            name
        }
    }

    nonisolated static let variants: [Variant] = [
        Variant(name: "light-narrow", width: 320),
        Variant(name: "dark-narrow", width: 320, dark: true),
        Variant(name: "light-wide", width: 700),
        Variant(name: "dark-wide", width: 700, dark: true),
        Variant(name: "large-type", width: 390, category: .accessibilityLarge),
        Variant(name: "rtl-narrow", width: 320, rightToLeft: true),
    ]

    nonisolated static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    nonisolated static let references = root.appendingPathComponent("ReferenceImages")
    nonisolated static let output = root.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".dd/markdown-showcase")

    // new: the showcase renders, matches its reference, and is written out for review
    @Test(arguments: variants) func showcase(variant: Variant) async throws {
        let image = await render(Showcase.document(), variant: variant)
        let data = try #require(image.pngData())
        try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
        try data.write(to: Self.output.appendingPathComponent("showcase-\(variant.name).png"))

        let referenceURL = Self.references.appendingPathComponent("showcase-\(variant.name).png")
        guard let reference = UIImage(contentsOfFile: referenceURL.path) else {
            try FileManager.default.createDirectory(at: Self.references, withIntermediateDirectories: true)
            try data.write(to: referenceURL)
            print("Recorded reference \(referenceURL.lastPathComponent)")
            return
        }
        let difference = ImageDifference(image, reference)
        #expect(difference.sameSize, "size \(image.size) differs from the reference \(reference.size)")
        #expect(difference.fraction <= 0.005, "\(variant.name): \(difference.fraction * 100)% of pixels differ")
    }

    func render(_ document: MarkdownDocument, variant: Variant) async -> UIImage {
        let uiTraits = UITraitCollection { traits in
            traits.userInterfaceStyle = variant.dark ? .dark : .light
            traits.preferredContentSizeCategory = variant.category
            traits.layoutDirection = variant.rightToLeft ? .rightToLeft : .leftToRight
            traits.displayScale = 3
        }
        let loader = FakeImageLoader(size: CGSize(width: 600, height: 300))
        let environment = MarkdownEnvironment(highlighter: WordHighlighter(), imageLoader: loader, imageCache: nil)
        environment.copiesToPasteboard.store(false, ordering: .relaxed)
        let node = MarkdownNode(document: document, environment: environment)
        node.backgroundColor = .systemBackground
        node.traitCollection = TraitCollection(uiTraitCollection: uiTraits)

        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: variant.width, height: 6000))
        window.overrideUserInterfaceStyle = variant.dark ? .dark : .light
        window.traitOverrides.preferredContentSizeCategory = variant.category
        window.traitOverrides.layoutDirection = variant.rightToLeft ? .rightToLeft : .leftToRight
        func layOutInWindow() {
            let size = layOut(node, width: variant.width)
            node.frame = CGRect(origin: .zero, size: size)
            node.setNeedsLayout()
            node.layoutIfNeeded()
        }
        layOutInWindow()
        window.addSubview(node.view)
        layOutInWindow()
        let imageURL = URL(string: "https://example.com/picture.png")!
        await environment.waitForPendingWork()
        let loaded = await waitUntil(timeout: 5) { environment.imageSize(url: imageURL) != nil }
        #expect(loaded, "the showcase image did not load")
        await environment.waitForPendingWork()
        layOutInWindow()
        // The image is redrawn at its final size asynchronously, and network image nodes are exempt from
        // `ensureDisplay` (as upstream), so wait for each image node's own redraw; a fixed pause is not
        // enough on a busy machine.
        var imageNodes: [ImageNode] = []
        DisplayNodeExtras.performOnEveryNode(node) { subnode in
            if let imageNode = subnode as? ImageNode {
                imageNodes.append(imageNode)
            }
        }
        for imageNode in imageNodes {
            _ = await imageNode.redisplay()
        }
        var image = UIImage()
        uiTraits.performAsCurrent {
            image = SnapshotSupport.image(of: node, scale: 2)
        }
        node.view.removeFromSuperview()
        return image
    }
}

/// The share of pixels whose colour differs noticeably between two images of the same size.
struct ImageDifference {
    var sameSize: Bool
    var fraction: Double

    init(_ lhs: UIImage, _ rhs: UIImage) {
        guard let a = Self.pixels(lhs), let b = Self.pixels(rhs), a.width == b.width, a.height == b.height else {
            sameSize = false
            fraction = 1
            return
        }
        sameSize = true
        var differing = 0
        let tolerance = 8
        for index in stride(from: 0, to: a.bytes.count, by: 4) {
            for channel in 0..<4 where abs(Int(a.bytes[index + channel]) - Int(b.bytes[index + channel])) > tolerance {
                differing += 1
                break
            }
        }
        fraction = Double(differing) / Double(max(a.width * a.height, 1))
    }

    static func pixels(_ image: UIImage) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (width, height, bytes) : nil
    }
}
