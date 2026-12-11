import CoreGraphics
import CoreText
import Foundation
import KimeCore

/// One laid-out line: a `CTLine` plus its baseline position in the container.
public struct TextLine: Sendable {
    private let box: CoreTextBox<CTLine>

    public var index: Int = 0
    public var row: Int = 0
    public var verticalRotateRange: [[TextRunGlyphRange]]?

    public let isVertical: Bool
    public let ascent: CGFloat
    public let descent: CGFloat
    public let leading: CGFloat
    public let lineWidth: CGFloat
    public let trailingWhitespaceWidth: CGFloat
    public let range: NSRange
    let firstGlyphPosition: CGFloat

    public var position: CGPoint

    public init(ctLine: CTLine, position: CGPoint, isVertical: Bool) {
        self.init(ctLine: ctLine, position: position, isVertical: isVertical, mayHaveAttachments: true)
    }

    init(ctLine: CTLine, position: CGPoint, isVertical: Bool, mayHaveAttachments: Bool, rangeOverride: NSRange? = nil) {
        box = CoreTextBox(ctLine)
        self.position = position
        self.isVertical = isVertical
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
        self.ascent = ascent
        self.descent = descent
        self.leading = leading
        range = rangeOverride ?? NSRange(CTLineGetStringRange(ctLine))
        trailingWhitespaceWidth = CGFloat(CTLineGetTrailingWhitespaceWidth(ctLine))

        let runs = CTLineGetGlyphRuns(ctLine)
        let runCount = CFArrayGetCount(runs)
        if CTLineGetGlyphCount(ctLine) > 0, runCount > 0 {
            let first = Self.run(runs, 0)
            if CTRunGetGlyphCount(first) > 0, let positions = CTRunGetPositionsPtr(first) {
                firstGlyphPosition = positions[0].x
            } else {
                var firstPosition = CGPoint.zero
                CTRunGetPositions(first, CFRange(location: 0, length: 1), &firstPosition)
                firstGlyphPosition = firstPosition.x
            }
        } else {
            firstGlyphPosition = 0
        }

        guard mayHaveAttachments else {
            lineAttachments = []
            return
        }
        var attachments: [LineAttachment] = []
        for index in 0..<runCount {
            let run = Self.run(runs, index)
            guard CTRunGetGlyphCount(run) > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let attachment = attributes.object(forKey: Self.attachmentKey.value) as? TextAttachment else { continue }
            var runPosition = CGPoint.zero
            CTRunGetPositions(run, CFRange(location: 0, length: 1), &runPosition)
            var runAscent: CGFloat = 0, runDescent: CGFloat = 0, runLeading: CGFloat = 0
            let runWidth = CGFloat(CTRunGetTypographicBounds(
                run,
                CFRange(location: 0, length: 0),
                &runAscent,
                &runDescent,
                &runLeading
            ))
            let relativeRect = isVertical
                ? CGRect(
                    x: runPosition.y - runDescent,
                    y: runPosition.x,
                    width: runAscent + runDescent,
                    height: runWidth
                )
                : CGRect(
                    x: runPosition.x,
                    y: -runPosition.y - runAscent,
                    width: runWidth,
                    height: runAscent + runDescent
                )
            attachments.append(LineAttachment(
                attachment: attachment,
                range: NSRange(CTRunGetStringRange(run)),
                relativeRect: relativeRect
            ))
        }
        lineAttachments = attachments
    }

    static func run(_ runs: CFArray, _ index: CFIndex) -> CTRun {
        Unmanaged<CTRun>.fromOpaque(CFArrayGetValueAtIndex(runs, index)!).takeUnretainedValue()
    }

    private static let attachmentKey = CoreTextBox<CFString>.attributeKey(.textAttachment)

    private struct LineAttachment: Sendable {
        var attachment: TextAttachment
        var range: NSRange
        var relativeRect: CGRect
    }

    private let lineAttachments: [LineAttachment]

    public var ctLine: CTLine {
        box.value
    }

    public var bounds: CGRect {
        isVertical
            ? CGRect(
                x: position.x - descent,
                y: position.y + firstGlyphPosition,
                width: ascent + descent,
                height: lineWidth
            )
            : CGRect(
                x: position.x + firstGlyphPosition,
                y: position.y - ascent,
                width: lineWidth,
                height: ascent + descent
            )
    }

    public var size: CGSize {
        bounds.size
    }

    public var width: CGFloat {
        bounds.width
    }

    public var height: CGFloat {
        bounds.height
    }

    public var top: CGFloat {
        bounds.minY
    }

    public var bottom: CGFloat {
        bounds.maxY
    }

    public var left: CGFloat {
        bounds.minX
    }

    public var right: CGFloat {
        bounds.maxX
    }

    var hasAttachments: Bool {
        !lineAttachments.isEmpty
    }

    public var attachments: [TextAttachment] {
        lineAttachments.map(\.attachment)
    }

    public var attachmentRanges: [NSRange] {
        lineAttachments.map(\.range)
    }

    public var attachmentRects: [CGRect] {
        lineAttachments.map { $0.relativeRect.offsetBy(dx: position.x, dy: position.y) }
    }
}

public enum TextRunGlyphDrawMode: Int, Sendable, Hashable {
    case horizontal = 0, verticalRotate = 1, verticalRotateMove = 2
}

public struct TextRunGlyphRange: Sendable, Hashable {
    public var glyphRangeInRun: NSRange
    public var drawMode: TextRunGlyphDrawMode

    public init(glyphRangeInRun: NSRange, drawMode: TextRunGlyphDrawMode) {
        self.glyphRangeInRun = glyphRangeInRun
        self.drawMode = drawMode
    }
}
