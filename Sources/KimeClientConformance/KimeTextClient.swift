import Kime
import UIKit

// Typical client use of KimeText's public API from app code: building layouts off the main actor,
// handing them to the main actor, and keeping TextKit state inside an actor. Compiles under Swift 6
// with no unsafe annotations.

/// A main-actor view model that lays out text in the background and draws it on the main actor.
@MainActor final class TextPreviewModel {
    private(set) var layout: TextLayout?
    private(set) var image: UIImage?

    func update(text: String, width: CGFloat) async {
        let attributed = AttributedText(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        var container = TextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.maximumNumberOfRows = 3
        container.truncationType = .end
        let finalContainer = container

        // Layouts are immutable and Sendable: build one in a detached task, use it here.
        let layout = await Task.detached(priority: .userInitiated) {
            TextLayout(container: finalContainer, text: attributed)
        }.value
        self.layout = layout

        guard let layout else { image = nil; return }
        let size = layout.textBoundingSize
        image = UIGraphicsImageRenderer(size: size).image { context in
            layout.draw(context: context.cgContext, size: size)
        }
    }

    /// Hit-testing a tap against the current layout.
    func characterRange(at point: CGPoint) -> NSRange? {
        layout?.textRange(point: point)?.nsRange
    }
}

/// An actor owning a legacy TextKit renderer and answering measurement questions.
actor TextKitMeasurer {
    private var renderers: [CGFloat: TextKitRenderer] = [:]
    private let attributes: TextKitAttributes

    init(text: String) {
        attributes = TextKitAttributes(
            attributedString: AttributedText(string: text, attributes: [.font: UIFont.systemFont(ofSize: 15)]),
            truncationAttributedString: AttributedText(string: "…"),
            maximumNumberOfLines: 2
        )
    }

    func size(forWidth width: CGFloat) -> CGSize {
        renderer(width).size
    }

    func isTruncated(atWidth width: CGFloat) -> Bool {
        renderer(width).isTruncated
    }

    private func renderer(_ width: CGFloat) -> TextKitRenderer {
        if let cached = renderers[width] {
            return cached
        }
        let renderer = TextKitRenderer(
            attributes: attributes,
            constrainedSize: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        renderers[width] = renderer
        return renderer
    }
}
