import Kime
import UIKit

extension UIColor {
    static let darkBlue = UIColor(red: 18 / 255.0, green: 86 / 255.0, blue: 136 / 255.0, alpha: 1)
    static let lightBlue = UIColor(red: 0, green: 122 / 255.0, blue: 1, alpha: 1)
    static let dusk = UIColor(red: 255 / 255.0, green: 181 / 255.0, blue: 68 / 255.0, alpha: 1)
    static let customOrange = UIColor(red: 40 / 255.0, green: 43 / 255.0, blue: 53 / 255.0, alpha: 1)
}

extension UIImage {
    /// The image clipped to a circle of `size` on a white background, with a white border of
    /// `borderWidth` (half of it falls inside the circle, as with a stroked path).
    func makeCircularImage(size: CGSize, borderWidth: CGFloat) -> UIImage {
        let circleRect = CGRect(origin: .zero, size: size)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let circle = UIBezierPath(roundedRect: circleRect, cornerRadius: circleRect.width / 2)
            circle.addClip()
            UIColor.white.set()
            circle.fill()
            draw(in: circleRect)
            if borderWidth > 0 {
                circle.lineWidth = borderWidth
                UIColor.white.set()
                circle.stroke()
            }
        }
    }

    /// A `size` image of the shape `path` returns, filled with `fillColor`.
    static func draw(size: CGSize, fillColor: UIColor, shape path: () -> UIBezierPath) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let shape = path()
            shape.addClip()
            fillColor.setFill()
            shape.fill()
        }
    }
}

extension AttributedText {
    /// Formats an optional caption, preserving nil so the layout can omit it.
    static func bold(_ string: String?, fontSize: CGFloat, color: UIColor = .black) -> AttributedText? {
        guard let string else { return nil }
        return AttributedText(string: string, attributes: [
            .foregroundColor: color,
            .font: UIFont.boldSystemFont(ofSize: fontSize),
        ])
    }
}
