import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// Renders a selection that runs from a paragraph through a list into a code block, as the system draws
/// it (highlight and handles), in light and dark. Writes the PNGs to `.dd/markdown-selection/` for
/// looking at and compares them with the references in `ReferenceImages/` (recorded when missing).
@Suite(.serialized) @MainActor struct MarkdownSelectionSnapshotTests {
    nonisolated static let references = MarkdownShowcaseTests.references
    nonisolated static let output = MarkdownShowcaseTests.output.deletingLastPathComponent()
        .appendingPathComponent("markdown-selection")

    static let document = doc(
        heading(1, level: 2, "Selection"),
        paragraph(2, "A paragraph that wraps onto a second line so the highlight has a middle part."),
        list(3, item(31, paragraph(311, "First item")), item(32, paragraph(321, "Second item, which is longer"))),
        code(4, "let selected = true\nprint(selected)\n", language: "swift"),
        paragraph(5, "After the code.")
    )

    // new: the system highlight hugs the lines of each text node across three block kinds
    @Test(arguments: [false, true]) func selectionAcrossBlocks(dark: Bool) async throws {
        let harness = SelectionHarness(Self.document)
        defer { harness.tearDown() }
        let style: UIUserInterfaceStyle = dark ? .dark : .light
        harness.window.overrideUserInterfaceStyle = style
        harness.node.traitCollection = TraitCollection(uiTraitCollection: UITraitCollection { traits in
            traits.userInterfaceStyle = style
            traits.displayScale = 3
        })
        harness.layOutInWindow()
        await harness.node.environment.waitForPendingWork()
        harness.layOutInWindow()
        let lower = harness.offset(of: "wraps")
        let upper = harness.range(of: "print").upperBound
        harness.node.selectedRange = lower..<upper
        harness.node.view.layoutIfNeeded()
        // Let the system's selection views take their final frames.
        await waitUntil(timeout: 2) {
            harness.node.view.subviews.contains { String(describing: type(of: $0)).contains("Highlight") }
        }
        var content = UIImage()
        UITraitCollection(userInterfaceStyle: style).performAsCurrent {
            content = SnapshotSupport.image(of: harness.node, scale: 2)
        }
        // The system's highlight views do not draw into a layer rendering, so draw the rectangles the
        // text input hands to the system the way it shows them: tinted fills and the two handle bars.
        let rects = harness.input.selectionRects(for: harness.range(lower, upper))
        let tint = UIColor.tintColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: content.size, format: format).image { context in
            content.draw(at: .zero)
            for selectionRect in rects {
                if selectionRect.containsStart || selectionRect.containsEnd {
                    tint.setFill()
                    context.fill(CGRect(
                        x: selectionRect.rect.minX - 1,
                        y: selectionRect.rect.minY,
                        width: 2,
                        height: selectionRect.rect.height
                    ))
                } else {
                    tint.withAlphaComponent(0.25).setFill()
                    context.fill(selectionRect.rect, blendMode: .normal)
                }
            }
        }
        let name = "selection-\(dark ? "dark" : "light")"
        let data = try #require(image.pngData())
        try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
        try data.write(to: Self.output.appendingPathComponent("\(name).png"))
        let referenceURL = Self.references.appendingPathComponent("\(name).png")
        guard let reference = UIImage(contentsOfFile: referenceURL.path) else {
            try data.write(to: referenceURL)
            print("Recorded reference \(referenceURL.lastPathComponent)")
            return
        }
        let difference = ImageDifference(image, reference)
        #expect(difference.sameSize, "size \(image.size) differs from the reference \(reference.size)")
        #expect(difference.fraction <= 0.005, "\(name): \(difference.fraction * 100)% of pixels differ")
    }
}
