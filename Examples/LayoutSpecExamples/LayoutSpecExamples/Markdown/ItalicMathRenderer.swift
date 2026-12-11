import Kime
import UIKit

/// Draws the LaTeX source in an italic serif font. It does not typeset anything: it shows where a real
/// math library plugs in (`MarkdownNode.mathRenderer`). Called off the main thread.
struct ItalicMathRenderer: MarkdownMathRenderer {
    func image(latex: String, isDisplay: Bool, fontSize: CGFloat, color: UIColor, scale: CGFloat) async
        -> MarkdownMathImage? {
        let size = fontSize // display math arrives already scaled by `MarkdownStyle.math.displayScale`
        let base = UIFont.systemFont(ofSize: size)
        let descriptor = base.fontDescriptor.withDesign(.serif)?.withSymbolicTraits(.traitItalic)
        let font = descriptor.map { UIFont(descriptor: $0, size: size) } ?? base
        let text = NSAttributedString(string: latex, attributes: [.font: font, .foregroundColor: color])
        let bounds = text.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            context: nil
        ).integral
        guard bounds.width > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
            text.draw(at: .zero)
        }
        // The line box ends `descender` below the baseline.
        return MarkdownMathImage(image: image, descent: -font.descender)
    }
}
