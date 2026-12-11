import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New tests: link hit testing, highlight ranges, link and truncation taps and
// `passthroughNonlinkTouches`, for both engines (`TextNode` and `TextKitNode`). Expected
// behaviour is upstream's (ASTextNode.mm / ASTextNode2.mm `_linkAttributeValueAtPoint:…`,
// `pointInside:withEvent:`, `touchesBegan/Ended:`):
// - the public hit test ignores the delegate; touch handling asks `shouldHighlightLinkAttribute`;
// - the hit test searches 22 pt around the point, so "outside" points here are far from the link;
// - a link tap is reported on touch end with the highlighted range, then the highlight is cleared;
// - a tap in the additional truncation message is reported as a truncation-token tap;
// - with `passthroughNonlinkTouches`, only links are inside, unless `alwaysHandleTruncationTokenTap`.
//
// Touches are delivered by calling the node's touch methods with `TextTestTouch` (a UITouch whose
// location is fixed), on a loaded node.

private let linkURL = URL(string: "https://texturegroup.org")!
private let linkPrefix = "Plain words that come well before the "
private let linkWord = "Texture"

/// A single-line text whose link is far from its start.
private func linkText(
    attribute: NSAttributedString.Key = .link,
    value: Any = linkURL
) -> (AttributedText, link: NSRange, plain: NSRange) {
    let text = NSMutableAttributedString(
        string: linkPrefix + linkWord,
        attributes: [.font: UIFont.systemFont(ofSize: 17)]
    )
    let link = (text.string as NSString).range(of: linkWord)
    text.addAttribute(attribute, value: value, range: link)
    return (AttributedText(attributedString: text), link, (text.string as NSString).range(of: "Plain"))
}

/// Measures `node` on one line and gives it that frame.
private func layOut(_ node: any TextDisplaying) {
    let size = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 1000, height: CGFloat.infinity))).size
    node.frame = CGRect(origin: .zero, size: size)
}

private func center(_ rect: CGRect) -> CGPoint {
    CGPoint(x: rect.midX, y: rect.midY)
}

@Suite @MainActor struct TextNodeLinkTests {
    // new: linkAttribute(at:) finds the link (name, value, range) at points inside the link text
    @Test(arguments: TextTestEngine.allCases) func linkAttributeInsideLink(engine: TextTestEngine) throws {
        let node = engine.makeNode()
        let (text, linkRange, _) = linkText()
        node.attributedText = text
        layOut(node)

        let rects = node.rects(range: linkRange)
        #expect(!rects.isEmpty)
        for rect in rects {
            let hit = try #require(node.linkAttribute(point: center(rect)))
            #expect(hit.attributeName == .link)
            #expect(hit.value as? URL == linkURL)
            #expect(hit.range == linkRange)
        }
    }

    // new: linkAttribute(at:) returns nil at points far from the link
    @Test(arguments: TextTestEngine.allCases) func noLinkAttributeOutsideLink(engine: TextTestEngine) {
        let node = engine.makeNode()
        let (text, _, plainRange) = linkText()
        node.attributedText = text
        layOut(node)

        let plainRects = node.rects(range: plainRange)
        #expect(!plainRects.isEmpty)
        for rect in plainRects {
            #expect(node.linkAttribute(point: center(rect)) == nil)
        }
    }

    // new: custom linkAttributeNames replace the default [.link]
    @Test(arguments: TextTestEngine.allCases) func customLinkAttributeNames(engine: TextTestEngine) throws {
        let custom = NSAttributedString.Key("KimeTextTestLinkAttribute")
        let node = engine.makeNode()
        #expect(node.linkAttributeNames == [.link])

        let (text, linkRange, _) = linkText(attribute: custom, value: "custom value")
        node.attributedText = text
        layOut(node)
        let point = try center(#require(node.rects(range: linkRange).first))

        #expect(node.linkAttribute(point: point) == nil, "not a link attribute by default")

        node.linkAttributeNames = [custom]
        #expect(node.linkAttributeNames == [custom])
        let hit = try #require(node.linkAttribute(point: point))
        #expect(hit.attributeName == custom)
        #expect(hit.value as? String == "custom value")
        #expect(hit.range == linkRange)
    }

    // new: highlightRange set/get (animated or not) and highlightRects(for:) within the bounds
    @Test(arguments: TextTestEngine.allCases) func highlightRangeAndRects(engine: TextTestEngine) {
        let node = engine.makeNode()
        let (text, linkRange, plainRange) = linkText()
        node.attributedText = text
        layOut(node)
        _ = node.view

        #expect(node.highlightRange.length == 0)
        node.highlightRange = linkRange
        #expect(node.highlightRange == linkRange)

        node.set(highlightRange: plainRange, animated: true)
        #expect(node.highlightRange == plainRange)

        node.highlightRange = NSRange(location: 0, length: 0)
        #expect(node.highlightRange.length == 0)

        let rects = node.highlightRects(range: linkRange)
        #expect(!rects.isEmpty)
        // TextKit's block rects pad the cap height by 1.3 × descent above and below (upstream
        // ASTextKitRendererTextCapHeightPadding), which goes past the line of a 17 pt system font.
        let verticalSlack = engine == .textKit ? max(1, 1.3 * abs(UIFont.systemFont(ofSize: 17).descender)) : 1
        let bounds = node.bounds.insetBy(dx: -1, dy: -verticalSlack)
        for rect in rects {
            #expect(bounds.contains(rect), "\(rect) outside \(node.bounds)")
        }
    }

    // new: a tap on a link highlights it on touch begin and tells the delegate on touch end
    @Test(arguments: TextTestEngine.allCases) func tappingLinkCallsDelegate(engine: TextTestEngine) throws {
        let node = engine.makeNode()
        let (text, linkRange, _) = linkText()
        node.attributedText = text
        let delegate = TextTestLinkDelegate()
        delegate.attach(to: node)
        layOut(node)
        _ = node.view

        let point = try center(#require(node.rects(range: linkRange).first))
        let touch = TextTestTouch(at: point)
        node.touchesBegan(touches: [touch], event: nil)
        #expect(node.highlightRange == linkRange)
        #expect(delegate.highlightQueries > 0)

        node.touchesEnded(touches: [touch], event: nil)
        #expect(delegate.taps.count == 1)
        let tap = try #require(delegate.taps.first)
        #expect(tap.attribute == .link)
        #expect(tap.value as? URL == linkURL)
        #expect(tap.textRange == linkRange)
        #expect(tap.point == point)
        #expect(node.highlightRange.length == 0, "the highlight is cleared after the tap")
        #expect(delegate.truncationTokenTaps == 0)
    }

    // new: a delegate returning false from shouldHighlightLinkAttribute suppresses highlight and tap
    @Test(arguments: TextTestEngine.allCases) func delegateCanSuppressLinkHighlight(engine: TextTestEngine) throws {
        let node = engine.makeNode()
        let (text, linkRange, _) = linkText()
        node.attributedText = text
        let delegate = TextTestLinkDelegate()
        delegate.shouldHighlight = false
        delegate.attach(to: node)
        node.passesThroughNonLinkTouches = true
        layOut(node)
        _ = node.view

        let point = try center(#require(node.rects(range: linkRange).first))
        // The public hit test does not consult the delegate (upstream `forHighlighting:NO`).
        #expect(node.linkAttribute(point: point) != nil)
        // Touch handling does.
        #expect(!node.pointInside(point: point, event: nil))

        let touch = TextTestTouch(at: point)
        node.touchesBegan(touches: [touch], event: nil)
        #expect(node.highlightRange.length == 0)
        node.touchesEnded(touches: [touch], event: nil)
        #expect(delegate.taps.isEmpty)
        #expect(delegate.highlightQueries > 0)
    }

    // new: a cancelled touch clears the highlight without telling the delegate
    @Test(arguments: TextTestEngine.allCases) func cancelledTouchDoesNotTap(engine: TextTestEngine) throws {
        let node = engine.makeNode()
        let (text, linkRange, _) = linkText()
        node.attributedText = text
        let delegate = TextTestLinkDelegate()
        delegate.attach(to: node)
        layOut(node)
        _ = node.view

        let touch = try TextTestTouch(at: center(#require(node.rects(range: linkRange).first)))
        node.touchesBegan(touches: [touch], event: nil)
        #expect(node.highlightRange == linkRange)
        node.touchesCancelled(touches: [touch], event: nil)
        #expect(node.highlightRange.length == 0)
        #expect(delegate.taps.isEmpty)
    }

    // new: tapping the additional truncation message calls textNodeTappedTruncationToken
    @Test(arguments: TextTestEngine.allCases) func truncationTokenTap(engine: TextTestEngine) {
        let node = engine.makeNode()
        node.attributedText = AttributedText(
            string: "This sentence is much too long to fit on one line of a narrow text node, so it is truncated.",
            attributes: [.font: UIFont.systemFont(ofSize: 17)]
        )
        node.lineLimit = 1
        node.truncationAttributedText = AttributedText(
            string: "\u{2026}",
            attributes: [.font: UIFont.systemFont(ofSize: 17)]
        )
        node.additionalTruncationMessage = AttributedText(
            string: " more",
            attributes: [.font: UIFont.systemFont(ofSize: 17)]
        )
        let delegate = TextTestLinkDelegate()
        delegate.attach(to: node)
        let size = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 200, height: CGFloat.infinity)))
            .size
        node.frame = CGRect(origin: .zero, size: size)
        _ = node.view
        #expect(node.isTruncated)

        // The truncated line ends with "… more": its last glyph is at the trailing edge.
        let touch = TextTestTouch(at: CGPoint(x: size.width - 3, y: size.height / 2))
        node.touchesBegan(touches: [touch], event: nil)
        node.touchesEnded(touches: [touch], event: nil)
        #expect(delegate.truncationTokenTaps == 1)
        #expect(delegate.taps.isEmpty)
    }

    // new: passthroughNonlinkTouches makes only links (or everything with alwaysHandleTruncationTokenTap) inside
    @Test(arguments: TextTestEngine.allCases) func passthroughNonlinkTouches(engine: TextTestEngine) throws {
        let node = engine.makeNode()
        let (text, linkRange, plainRange) = linkText()
        node.attributedText = text
        layOut(node)
        _ = node.view

        let linkPoint = try center(#require(node.rects(range: linkRange).first))
        let plainPoint = try center(#require(node.rects(range: plainRange).first))

        #expect(!node.passesThroughNonLinkTouches)
        #expect(node.pointInside(point: linkPoint, event: nil))
        #expect(node.pointInside(point: plainPoint, event: nil))

        node.passesThroughNonLinkTouches = true
        #expect(node.pointInside(point: linkPoint, event: nil))
        #expect(!node.pointInside(point: plainPoint, event: nil))

        #expect(!node.alwaysHandleTruncationTokenTap)
        node.alwaysHandleTruncationTokenTap = true
        #expect(node.alwaysHandleTruncationTokenTap)
        #expect(node.pointInside(point: plainPoint, event: nil))
    }
}
