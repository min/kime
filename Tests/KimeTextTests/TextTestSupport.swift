import CoreText
import UIKit

// Helpers for KimeText tests. Expected values are computed here directly with CoreText/UIKit, never
// with the engines under test.

enum Fonts {
    static func system(_ size: CGFloat = 17) -> UIFont {
        UIFont.systemFont(ofSize: size)
    }
}

/// Builds an attributed string with a font (and optional extra attributes).
func attributed(
    _ string: String,
    font: UIFont = Fonts.system(),
    _ extra: [NSAttributedString.Key: Any] = [:]
) -> NSAttributedString {
    var attributes = extra
    attributes[.font] = font
    return NSAttributedString(string: string, attributes: attributes)
}

/// Reference measurements made with CoreText directly.
enum Reference {
    struct LineMetrics {
        var width: CGFloat
        var ascent: CGFloat
        var descent: CGFloat
        var leading: CGFloat
        var height: CGFloat {
            ascent + descent
        }
    }

    /// Typographic bounds of `string` laid out as one CTLine.
    static func lineMetrics(_ string: NSAttributedString) -> LineMetrics {
        let line = CTLineCreateWithAttributedString(string)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return LineMetrics(width: CGFloat(width), ascent: ascent, descent: descent, leading: leading)
    }

    /// A standalone CTLine for `string`.
    static func line(_ string: NSAttributedString) -> CTLine {
        CTLineCreateWithAttributedString(string)
    }

    /// The string ranges of the lines CoreText produces for `string` in a rect of `width`
    /// and unbounded height.
    static func lineRanges(_ string: NSAttributedString, width: CGFloat) -> [NSRange] {
        let setter = CTFramesetterCreateWithAttributedString(string)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        return lines.map {
            let range = CTLineGetStringRange($0)
            return NSRange(location: range.location, length: range.length)
        }
    }
}

/// An RGBA8 bitmap with UIKit orientation (row 0 is the top).
struct Bitmap {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    /// Renders `draw` into a transparent bitmap of `size` points at scale 1. The context is flipped
    /// so (0, 0) is the top-left corner and y grows downward, like a UIKit graphics context.
    static func render(size: CGSize, _ draw: (CGContext) -> Void) -> Bitmap {
        let width = Int(size.width.rounded(.up))
        let height = Int(size.height.rounded(.up))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            draw(context)
        }
        return Bitmap(width: width, height: height, pixels: pixels)
    }

    func alpha(x: Int, y: Int) -> UInt8 {
        pixels[(y * width + x) * 4 + 3]
    }

    /// The smallest rect (in points) containing every pixel with non-zero alpha; `nil` if blank.
    var inkBounds: CGRect? {
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for y in 0..<height {
            for x in 0..<width where alpha(x: x, y: y) != 0 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard minX != Int.max else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// Whether any pixel inside `rect` (points) has ink.
    func hasInk(in rect: CGRect) -> Bool {
        let clipped = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clipped.isNull, !clipped.isEmpty else { return false }
        for y in Int(clipped.minY)..<Int(clipped.maxY) {
            for x in Int(clipped.minX)..<Int(clipped.maxX) where alpha(x: x, y: y) != 0 {
                return true
            }
        }
        return false
    }
}

/// Pixel-exact comparison of two images (replaces upstream's FBSnapshotTestController comparison
/// with zero tolerance). Both images are redrawn into RGBA8 buffers of the same size first.
func imagesAreIdentical(_ lhs: CGImage, _ rhs: CGImage) -> Bool {
    guard lhs.width == rhs.width, lhs.height == rhs.height else { return false }
    func rgba(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }
    return rgba(lhs) == rgba(rhs)
}

/// The fonts of the glyph runs of `line`, in visual order.
func runFonts(_ line: CTLine) -> [UIFont] {
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    return runs.compactMap { run in
        let attributes = CTRunGetAttributes(run) as NSDictionary
        if let font = attributes[NSAttributedString.Key.font] as? UIFont {
            return font
        }
        if let ctFont = attributes[kCTFontAttributeName as String] {
            return ctFont as! CTFont as UIFont
        }
        return nil
    }
}

/// The attribute dictionaries of the glyph runs of `line`, in visual order.
func runAttributes(_ line: CTLine) -> [NSDictionary] {
    (CTLineGetGlyphRuns(line) as! [CTRun]).map { CTRunGetAttributes($0) as NSDictionary }
}

/// The string of `line`'s runs re-assembled from `source` (only meaningful when the line was laid
/// out from `source` itself).
func lineString(_ line: CTLine, in source: String) -> String {
    let range = CTLineGetStringRange(line)
    return (source as NSString).substring(with: NSRange(location: range.location, length: range.length))
}

extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}
