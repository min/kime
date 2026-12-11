import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// Renders the showcase through `MarkdownDocumentNode` (one cell per block) and compares it with
/// `MarkdownNode`'s showcase references: the two views must look the same. Writes the PNGs to
/// `.dd/markdown-showcase/document-*.png` and keeps its own references (`document-*.png`).
@Suite(.serialized) @MainActor struct MarkdownDocumentShowcaseTests {
    nonisolated static let variants: [MarkdownShowcaseTests.Variant] = [
        MarkdownShowcaseTests.Variant(name: "light-narrow", width: 320),
        MarkdownShowcaseTests.Variant(name: "dark-wide", width: 700, dark: true),
    ]

    // new: the document node draws the showcase like MarkdownNode does, at two widths
    @Test(arguments: variants) func showcase(variant: MarkdownShowcaseTests.Variant) async throws {
        let image = try await render(Showcase.document(), variant: variant)
        let data = try #require(image.pngData())
        try FileManager.default.createDirectory(at: MarkdownShowcaseTests.output, withIntermediateDirectories: true)
        try data.write(to: MarkdownShowcaseTests.output.appendingPathComponent("document-\(variant.name).png"))

        let markdownNodeReference = try #require(UIImage(contentsOfFile: MarkdownShowcaseTests.references
                .appendingPathComponent("showcase-\(variant.name).png").path))
        let parity = ImageDifference(image, markdownNodeReference)
        #expect(parity.sameSize, "size differs from MarkdownNode's reference")
        #expect(
            parity.fraction <= 0.005,
            "\(variant.name): \(parity.fraction * 100)% of pixels differ from MarkdownNode"
        )

        let referenceURL = MarkdownShowcaseTests.references.appendingPathComponent("document-\(variant.name).png")
        guard let reference = UIImage(contentsOfFile: referenceURL.path) else {
            try data.write(to: referenceURL)
            print("Recorded reference \(referenceURL.lastPathComponent)")
            return
        }
        let difference = ImageDifference(image, reference)
        #expect(difference.sameSize)
        #expect(difference.fraction <= 0.005, "\(variant.name): \(difference.fraction * 100)% of pixels differ")
    }

    func render(_ document: MarkdownDocument, variant: MarkdownShowcaseTests.Variant) async throws -> UIImage {
        let uiTraits = UITraitCollection { traits in
            traits.userInterfaceStyle = variant.dark ? .dark : .light
            traits.preferredContentSizeCategory = variant.category
            traits.layoutDirection = variant.rightToLeft ? .rightToLeft : .leftToRight
            traits.displayScale = 3
        }
        let traits = TraitCollection(uiTraitCollection: uiTraits)
        func makeEnvironment() -> MarkdownEnvironment {
            let loader = FakeImageLoader(size: CGSize(width: 600, height: 300))
            let environment = MarkdownEnvironment(highlighter: WordHighlighter(), imageLoader: loader, imageCache: nil)
            environment.copiesToPasteboard.store(false, ordering: .relaxed)
            return environment
        }

        // As tall as MarkdownNode's reference image (drawn at scale 2), so the whole document is on screen.
        let imageURL = try #require(URL(string: "https://example.com/picture.png"))
        let referenceImage = UIImage(contentsOfFile: MarkdownShowcaseTests.references
            .appendingPathComponent("showcase-\(variant.name).png").path)
        let height = (referenceImage?.cgImage.map { CGFloat($0.height) / 2 }) ?? 2000

        let environment = makeEnvironment()
        let node = MarkdownDocumentNode(document: document, environment: environment)
        node.backgroundColor = .systemBackground
        node.traitCollection = traits
        let host = DocumentHost(node, size: CGSize(width: variant.width, height: height))
        host.window.overrideUserInterfaceStyle = variant.dark ? .dark : .light
        host.window.traitOverrides.preferredContentSizeCategory = variant.category
        host.view.backgroundColor = .systemBackground
        await host.update()
        await environment.waitForPendingWork()
        let loaded = await waitUntil(timeout: 10) { environment.imageSize(url: imageURL) != nil }
        #expect(loaded, "the showcase image did not load")
        await environment.waitForPendingWork()
        await host.update()
        _ = await waitUntil(timeout: 10) { abs(host.view.contentSize.height - height) < 0.5 }
        #expect(
            abs(host.view.contentSize.height - height) < 0.5,
            "content \(host.view.contentSize.height) vs \(height)"
        )
        host.settle()
        await host.renderCells()
        var image = UIImage()
        uiTraits.performAsCurrent {
            image = SnapshotSupport.image(of: node, scale: 2)
        }
        node.view.removeFromSuperview()
        return image
    }
}
