import CoreText
import KimeCore
import UIKit

enum TextUtilities {
    static func isLinebreak(_ character: unichar) -> Bool {
        character == 0x000D || character == 0x2028 || character == 0x000A || character == 0x2029
    }

    static func isLinebreak(_ string: String) -> Bool {
        let units = Array(string.utf16)
        switch units.count {
        case 1: return isLinebreak(units[0])
        case 2: return units[0] == 0x0D && units[1] == 0x0A
        default: return false
        }
    }

    static func linebreakTailLength(_ string: String) -> Int {
        let units = string.utf16
        guard let last = units.last, isLinebreak(last) else { return 0 }
        if units.count >= 2, last == 0x0A, units[units.index(units.endIndex, offsetBy: -2)] == 0x0D {
            return 2
        }
        return 1
    }

    static func fontContainsColorBitmapGlyphs(_ font: CTFont) -> Bool {
        CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
    }

    static func emojiAscent(fontSize: CGFloat) -> CGFloat {
        fontSize < 16 ? 1.25 * fontSize : (fontSize <= 24 ? 0.5 * fontSize + 12 : fontSize)
    }

    static func emojiDescent(fontSize: CGFloat) -> CGFloat {
        fontSize < 16 ? 0.390625 * fontSize : (fontSize <= 24 ? 0.15625 * fontSize + 3.75 : 0.3125 * fontSize)
    }

    static func emojiGlyphBoundingRect(fontSize: CGFloat) -> CGRect {
        let side = emojiAscent(fontSize: fontSize)
        let y: CGFloat = fontSize < 16 ? -0.2525 * fontSize :
            (fontSize <= 24 ? 0.1225 * fontSize - 6 : -0.1275 * fontSize)
        return CGRect(x: 0.75, y: y, width: side, height: side)
    }

    static var verticalFormRotateCharacters: CharacterSet {
        verticalRotateSet
    }

    static var verticalFormRotateAndMoveCharacters: CharacterSet {
        verticalRotateMoveSet
    }

    private static let verticalRotateSet: CharacterSet = {
        var set = CharacterSet()
        let addedRanges: [(UInt32, UInt32)] = [
            (0x1100, 256), (0x2460, 160), (0x2600, 256), (0x2700, 192), (0x2E80, 128), (0x2F00, 224),
            (0x2FF0, 16), (0x3000, 64), (0x3040, 96), (0x30A0, 96), (0x3100, 48), (0x3130, 96),
            (0x3190, 16), (0x31A0, 32), (0x31C0, 48), (0x31F0, 16), (0x3200, 256), (0x3300, 256),
            (0x3400, 2582), (0x4E00, 20941), (0xAC00, 11172), (0xD7B0, 80), (0xF8FF, 1), (0xF900, 512),
            (0xFE10, 16), (0xFF00, 240), (0x1F200, 256), (0x1F300, 768), (0x1F600, 80), (0x1F680, 128),
        ]
        for (start, count) in addedRanges {
            if let lo = Unicode.Scalar(start), let hi = Unicode.Scalar(start + count - 1) {
                set.insert(charactersIn: lo...hi)
            }
        }
        for (start, count) in [(UInt32(0x3008), UInt32(10)), (0x3014, 12)] {
            if let lo = Unicode.Scalar(start), let hi = Unicode.Scalar(start + count - 1) {
                set.remove(charactersIn: lo...hi)
            }
        }
        return set
    }()

    private static let verticalRotateMoveSet = CharacterSet(charactersIn: "，。、．")

    static func rect(_ rect: CGRect, fitting size: CGSize, contentMode mode: UIView.ContentMode) -> CGRect {
        var rect = rect.standardized
        var size = CGSize(width: abs(size.width), height: abs(size.height))
        let center = CGPoint(x: rect.midX, y: rect.midY)
        switch mode {
        case .scaleAspectFit, .scaleAspectFill:
            if rect.width < 0.01 || rect.height < 0.01 || size.width < 0.01 || size.height < 0.01 {
                return CGRect(origin: center, size: .zero)
            }
            let narrower = size.width / size.height < rect.width / rect.height
            let useHeight = mode == .scaleAspectFit ? narrower : !narrower
            let scale = useHeight ? rect.height / size.height : rect.width / size.width
            size = CGSize(width: size.width * scale, height: size.height * scale)
            return CGRect(
                x: center.x - size.width * 0.5,
                y: center.y - size.height * 0.5,
                width: size.width,
                height: size.height
            )
        case .center:
            return CGRect(
                x: center.x - size.width * 0.5,
                y: center.y - size.height * 0.5,
                width: size.width,
                height: size.height
            )
        case .top, .bottom, .left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight:
            if mode == .top || mode == .bottom {
                rect.origin.x = center.x - size.width * 0.5
            } else if mode == .right || mode == .topRight || mode == .bottomRight {
                rect.origin.x += rect.width - size.width
            }
            if mode == .left || mode == .right {
                rect.origin.y = center.y - size.height * 0.5
            } else if mode == .bottom || mode == .bottomLeft || mode == .bottomRight {
                rect.origin.y += rect.height - size.height
            }
            rect.size = size
            return rect
        default:
            return rect
        }
    }

    static func rotation(of transform: CGAffineTransform) -> CGFloat {
        atan2(transform.b, transform.a)
    }

    static func inverted(_ insets: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: -insets.top, left: -insets.left, bottom: -insets.bottom, right: -insets.right)
    }

    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let r = rect.standardized
        if r.contains(point) {
            return 0
        }
        let vertical: CGFloat = (r.minY <= point.y && point.y <= r.maxY) ? 0
            : (point.y < r.minY ? r.minY - point.y : point.y - r.maxY)
        let horizontal: CGFloat = (r.minX <= point.x && point.x <= r.maxX) ? 0
            : (point.x < r.minX ? r.minX - point.x : point.x - r.maxX)
        return max(vertical, horizontal)
    }

    static func pixelRounded(_ rect: CGRect) -> CGRect {
        let minX = rect.minX.roundedToPixel(), minY = rect.minY.roundedToPixel()
        return CGRect(
            x: minX,
            y: minY,
            width: rect.maxX.roundedToPixel() - minX,
            height: rect.maxY.roundedToPixel() - minY
        )
    }

    static func pixelHalf(_ rect: CGRect) -> CGRect {
        let minX = pixelHalf(rect.minX), minY = pixelHalf(rect.minY)
        return CGRect(x: minX, y: minY, width: pixelHalf(rect.maxX) - minX, height: pixelHalf(rect.maxY) - minY)
    }

    static func pixelHalf(_ value: CGFloat) -> CGFloat {
        let scale = ScreenScale.current
        return ((value * scale).rounded(.down) + 0.5) / scale
    }
}

extension NSRange {
    init(_ range: CFRange) {
        self.init(location: range.location, length: range.length)
    }
}

extension CFRange {
    init(_ range: NSRange) {
        self.init(location: range.location, length: range.length)
    }
}
