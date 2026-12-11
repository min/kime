import UIKit

/// Typesets LaTeX math into an image off the main thread.
public protocol MarkdownMathRenderer: Sendable {
    func image(latex: String, isDisplay: Bool, fontSize: CGFloat, color: UIColor, scale: CGFloat) async
        -> MarkdownMathImage?
}

/// Typeset math image with its baseline descent in points.
public struct MarkdownMathImage: Sendable {
    public var image: UIImage
    public var descent: CGFloat

    public init(image: UIImage, descent: CGFloat) {
        self.image = image
        self.descent = descent
    }
}
