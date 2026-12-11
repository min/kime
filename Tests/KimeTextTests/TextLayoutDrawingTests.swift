import CoreText
import Foundation
@testable import KimeText
import Testing
import UIKit

// Drawing of the CoreText engine (upstream -[ASTextLayout drawInContext:size:point:view:layer:debug:cancel:]).
// Rendered into a transparent bitmap with UIKit orientation; checks where ink lands.

private func makeLayout(
    _ string: NSAttributedString,
    size: CGSize,
    configure: (inout TextContainer) -> Void = { _ in }
) throws -> TextLayout {
    var container = TextContainer(size: size)
    configure(&container)
    return try #require(TextLayout(container: container, text: AttributedText(attributedString: string)))
}

/// A solid image of `size`.
private func solidImage(_ size: CGSize, color: UIColor = .red) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
        color.setFill()
        context.fill(CGRect(origin: .zero, size: size))
    }
}

@Suite struct TextLayoutDrawingTests {
    // new: -drawInContext:size:debug: draws ink inside textBoundingRect and nothing outside it
    @Test func drawsInsideBoundingRectOnly() throws {
        let size = CGSize(width: 300, height: 100)
        let layout = try makeLayout(attributed("Hello", font: Fonts.system(30)), size: size)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        let ink = try #require(bitmap.inkBounds)
        let allowed = layout.textBoundingRect.insetBy(dx: -2, dy: -2)
        #expect(allowed.contains(ink), "ink \(ink) outside \(allowed)")
        #expect(bitmap.hasInk(in: layout.textBoundingRect))
        #expect(ink.width > layout.textBoundingRect.width / 2)
    }

    // new: -drawInContext:size:point:… offsets the drawing by `point`
    @Test func drawsAtPoint() throws {
        let size = CGSize(width: 300, height: 150)
        let layout = try makeLayout(attributed("Hello", font: Fonts.system(30)), size: CGSize(width: 200, height: 60))
        let atOrigin = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        let shifted = Bitmap.render(size: size) { layout.draw(context: $0, size: size, point: CGPoint(x: 50, y: 40)) }
        let a = try #require(atOrigin.inkBounds)
        let b = try #require(shifted.inkBounds)
        #expect(b.minX == a.minX + 50)
        #expect(b.minY == a.minY + 40)
        #expect(b.size == a.size)
    }

    // new: -drawInContext:…cancel: stops before drawing once the cancel block returns YES
    @Test func cancelledDrawingDrawsNothing() throws {
        let size = CGSize(width: 300, height: 100)
        let layout = try makeLayout(attributed("Hello", font: Fonts.system(30)), size: size)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size, isCancelled: { true }) }
        #expect(bitmap.inkBounds == nil)
    }

    // new: -drawInContext:… with an empty layout draws nothing
    @Test func emptyLayoutDrawsNothing() throws {
        let size = CGSize(width: 100, height: 100)
        let layout = try makeLayout(attributed(""), size: size)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        #expect(bitmap.inkBounds == nil)
    }

    // new: -drawInContext:… draws the truncated line in place of the last visible line and nothing below it
    @Test func drawsTruncatedLine() throws {
        let size = CGSize(width: 150, height: 200)
        let text = "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers Odd Future master cleanse."
        let layout = try makeLayout(attributed(text, font: Fonts.system(20)), size: size) {
            $0.maximumNumberOfRows = 1
            $0.truncationType = .end
        }
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        let ink = try #require(bitmap.inkBounds)
        let line = layout.lines[0]
        #expect(ink.maxY <= line.bottom + 2)
        #expect(ink.maxX <= 150)
        #expect(layout.truncatedLine != nil)
    }

    // new: ASTextDrawRun applies ASTextGlyphTransformAttributeName to each glyph, in the text and in
    // a custom truncation token (perf2-text: runs are drawn directly when neither has one)
    @Test func drawsGlyphTransforms() throws {
        let size = CGSize(width: 300, height: 120)
        let tall: [NSAttributedString.Key: Any] = [.textGlyphTransform: CGAffineTransform(scaleX: 1, y: 3)]
        func inkHeight(_ string: NSAttributedString, token: NSAttributedString? = nil) throws -> CGFloat {
            let layout = try makeLayout(string, size: size) {
                if let token {
                    $0.truncationToken = AttributedText(attributedString: token)
                    $0.maximumNumberOfRows = 1
                    $0.truncationType = .end
                }
            }
            return try #require(Bitmap.render(size: size) { layout.draw(context: $0, size: size) }.inkBounds).height
        }
        let plain = try inkHeight(attributed("xxxx", font: Fonts.system(20)))
        let tallHeight = try inkHeight(attributed("xxxx", font: Fonts.system(20), tall))
        #expect(tallHeight > plain * 1.5, "\(tallHeight) vs \(plain)")

        let long = attributed(String(repeating: "xxxx ", count: 30), font: Fonts.system(20))
        let plainToken = try inkHeight(long, token: attributed("xxx", font: Fonts.system(20)))
        #expect(abs(plainToken - plain) <= 1)
        #expect(try inkHeight(long, token: attributed("xxx", font: Fonts.system(20), tall)) > plain * 1.5)
    }

    // new: -drawInContext:… draws TextBorder backgrounds (ASTextDrawBorder, background type)
    @Test func drawsBackgroundBorder() throws {
        let size = CGSize(width: 200, height: 60)
        let spaces = attributed("        ")
        #expect(Bitmap.render(size: size) { try! makeLayout(spaces, size: size).draw(context: $0, size: size) }
            .inkBounds == nil)

        let filled = NSMutableAttributedString(attributedString: spaces)
        filled.set(
            textAttribute: .backgroundBorder,
            value: TextBorder(fillColor: .red, cornerRadius: 0),
            range: NSRange(location: 0, length: filled.length)
        )
        let layout = try makeLayout(filled, size: size)
        #expect(layout.drawingNeeds.contains(.backgroundBorder))
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        #expect(bitmap.hasInk(in: layout.lines[0].bounds.insetBy(dx: 4, dy: 4)))
    }

    // new: -drawInContext:… draws TextDecoration underlines below the baseline (ASTextDrawDecoration)
    @Test func drawsUnderline() throws {
        let size = CGSize(width: 200, height: 60)
        let string = NSMutableAttributedString(attributedString: attributed("        "))
        string.set(
            textAttribute: .underline,
            value: TextDecoration(style: .single, width: 2, color: .blue),
            range: NSRange(location: 0, length: string.length)
        )
        let layout = try makeLayout(string, size: size)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        let ink = try #require(bitmap.inkBounds)
        let line = layout.lines[0]
        #expect(ink.minY >= line.position.y - 1)
        #expect(ink.maxY <= line.bottom + 2)
        #expect(ink.width > line.lineWidth / 2)
    }

    // new: -drawInContext:… draws image attachments into their attachment rect (ASTextDrawAttachment)
    @Test func drawsImageAttachment() throws {
        let size = CGSize(width: 200, height: 80)
        let image = solidImage(CGSize(width: 30, height: 40))
        let string = NSMutableAttributedString(attributedString: attributed("  "))
        string.append(NSAttributedString.attachmentString(
            content: .image(image: image),
            contentMode: .scaleToFill,
            width: 30,
            ascent: 32,
            descent: 8
        ))
        string.append(attributed("  "))
        let layout = try makeLayout(string, size: size)
        let rect = try #require(layout.attachmentRects.first)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        let ink = try #require(bitmap.inkBounds)
        #expect(abs(ink.minX - rect.minX) <= 1)
        #expect(abs(ink.minY - rect.minY) <= 1)
        #expect(abs(ink.width - rect.width) <= 1)
        #expect(abs(ink.height - rect.height) <= 1)
    }

    // new: -drawInContext:…view: places view attachments into the view (main thread only)
    @MainActor
    @Test func placesViewAttachmentsInView() throws {
        let attachmentView = UIView(frame: CGRect(x: 0, y: 0, width: 30, height: 40))
        let string = NSMutableAttributedString(attributedString: attributed("ab"))
        string.append(NSAttributedString.attachmentString(
            content: .view(view: attachmentView),
            contentMode: .scaleToFill,
            width: 30,
            ascent: 32,
            descent: 8
        ))
        let layout = try makeLayout(string, size: CGSize(width: 200, height: 80))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 80))
        layout.draw(context: nil, size: host.bounds.size, point: .zero, view: host, debug: nil)
        #expect(attachmentView.superview === host)
        let rect = try #require(layout.attachmentRects.first)
        #expect(abs(attachmentView.frame.minX - rect.minX) <= 1)
        #expect(abs(attachmentView.frame.minY - rect.minY) <= 1)
    }

    // new: -drawInContext:… without a view skips view attachments but still draws text
    @Test func backgroundDrawingSkipsViewAttachments() async throws {
        let attachmentView = await MainActor.run { UIView(frame: CGRect(x: 0, y: 0, width: 30, height: 40)) }
        let string = NSMutableAttributedString(attributedString: attributed("Hello", font: Fonts.system(30)))
        string.append(NSAttributedString.attachmentString(
            content: .view(view: attachmentView),
            contentMode: .scaleToFill,
            width: 30,
            ascent: 32,
            descent: 8
        ))
        let layout = try makeLayout(string, size: CGSize(width: 300, height: 80))
        let size = CGSize(width: 300, height: 80)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size) }
        #expect(bitmap.hasInk(in: layout.lines[0].bounds))
        let superview = await MainActor.run { attachmentView.superview }
        #expect(superview == nil)
    }

    // new: TextDebugOption.needsDrawDebug and debug drawing of line fills (ASTextDrawDebug)
    @Test func debugDrawing() throws {
        var option = TextDebugOption()
        #expect(!option.needsDrawDebug)
        option.ctLineFillColor = .clear
        #expect(!option.needsDrawDebug)
        option.ctLineFillColor = UIColor.green.withAlphaComponent(0.5)
        #expect(option.needsDrawDebug)

        let size = CGSize(width: 200, height: 60)
        let layout = try makeLayout(attributed("        "), size: size)
        let bitmap = Bitmap.render(size: size) { layout.draw(context: $0, size: size, debug: option) }
        #expect(bitmap.hasInk(in: layout.lines[0].bounds.insetBy(dx: 2, dy: 2)))

        option.clear()
        #expect(option == TextDebugOption())
    }
}

/// The shared debug option is process-wide state, so these run one at a time.
@Suite(.serialized) struct TextDebugOptionSharedTests {
    // new: +[ASTextDebugOption sharedDebugOption] is readable off the main thread after setSharedDebugOption:
    @MainActor
    @Test func sharedDebugOption() async {
        var option = TextDebugOption()
        option.baselineColor = .red
        TextDebugOption.set(shared: option)
        let read = await Task.detached { TextDebugOption.shared }.value
        #expect(read == option)
        TextDebugOption.set(shared: nil)
        #expect(TextDebugOption.shared == nil)
    }

    // new: +[ASTextDebugOption addDebugTarget:] targets are told about shared option changes
    @MainActor
    @Test func debugTargetsAreNotified() {
        final class Target: TextDebugTarget {
            var received: [TextDebugOption?] = []
            func set(debugOption: TextDebugOption?) {
                received.append(debugOption)
            }
        }
        let target = Target()
        TextDebugOption.add(debugTarget: target)
        var option = TextDebugOption()
        option.ctRunBorderColor = .blue
        TextDebugOption.set(shared: option)
        TextDebugOption.remove(debugTarget: target)
        TextDebugOption.set(shared: nil)
        #expect(target.received == [option])
    }
}
