import Foundation
@testable import KimeText
import Testing
import UIKit

@Suite struct TextContainerTests {
    // new: ASTextContainer defaults (pathFillEvenOdd YES, no row limit, no truncation, no token)
    @Test func defaults() {
        let container = TextContainer()
        #expect(container.size == .zero)
        #expect(container.insets == .zero)
        #expect(container.path == nil)
        #expect(container.exclusionPaths.isEmpty)
        #expect(container.pathLineWidth == 0)
        #expect(container.isPathFillEvenOdd)
        #expect(!container.isVerticalForm)
        #expect(container.maximumNumberOfRows == 0)
        #expect(container.truncationType == .none)
        #expect(container.truncationToken == nil)
        #expect(container.linePositionModifier == nil)
    }

    // new: ASTextContainer size is clipped to ASTextContainerMaxSize (0x100000)
    @Test func sizeIsClipped() {
        #expect(TextContainer.maxSize == CGSize(width: 0x100000, height: 0x100000))
        var container = TextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 50))
        #expect(container.size == CGSize(width: 0x100000, height: 50))
        container.size = CGSize(width: 10, height: CGFloat.infinity)
        #expect(container.size == CGSize(width: 10, height: 0x100000))
    }

    // new: ASTextContainer setInsets: clamps negative insets to 0
    @Test func negativeInsetsBecomeZero() {
        var container = TextContainer(size: CGSize(width: 100, height: 100))
        container.insets = UIEdgeInsets(top: -1, left: 2, bottom: -3, right: 4)
        #expect(container.insets == UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 4))
    }

    // new: ASTextContainer setPath: derives size and insets from the path bounds; size/insets are then ignored
    @Test func pathOverridesSizeAndInsets() {
        var container = TextContainer(path: TextPath(rect: CGRect(x: 10, y: 20, width: 100, height: 50)))
        #expect(container.size == CGSize(width: 100, height: 50))
        #expect(container.insets == UIEdgeInsets(top: 20, left: 10, bottom: 0, right: 0))
        container.size = CGSize(width: 1, height: 1)
        container.insets = UIEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)
        #expect(container.size == CGSize(width: 100, height: 50))
        #expect(container.insets == UIEdgeInsets(top: 20, left: 10, bottom: 0, right: 0))
    }

    // new: ASTextContainer setPath: with a negative origin shrinks the size instead of adding insets
    @Test func pathWithNegativeOrigin() {
        let container = TextContainer(path: TextPath(rect: CGRect(x: -10, y: -20, width: 100, height: 50)))
        #expect(container.size == CGSize(width: 90, height: 30))
        #expect(container.insets == .zero)
    }

    // new: ASTextContainer copy semantics — copies are independent (value type)
    @Test func valueSemantics() {
        var a = TextContainer(size: CGSize(width: 100, height: 100))
        let b = a
        a.maximumNumberOfRows = 3
        a.truncationType = .end
        #expect(b.maximumNumberOfRows == 0)
        #expect(b.truncationType == .none)
    }

    // new: layout-parameter comparison used by the ASTextNode2 layout cache (insets, exclusion paths,
    // row limit, truncation type and token)
    @Test func sameLayoutParameters() {
        let base = TextContainer(size: CGSize(width: 100, height: 100))
        var other = base
        other.size = CGSize(width: 50, height: 50)
        #expect(base.hasSameLayoutParameters(as: other))

        var changed = base
        changed.insets = UIEdgeInsets(top: 1, left: 0, bottom: 0, right: 0)
        #expect(!base.hasSameLayoutParameters(as: changed))
        changed = base
        changed.exclusionPaths = [TextPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10))]
        #expect(!base.hasSameLayoutParameters(as: changed))
        changed = base
        changed.maximumNumberOfRows = 2
        #expect(!base.hasSameLayoutParameters(as: changed))
        changed = base
        changed.truncationType = .middle
        #expect(!base.hasSameLayoutParameters(as: changed))
        changed = base
        changed.truncationToken = AttributedText(string: "…more")
        #expect(!base.hasSameLayoutParameters(as: changed))
    }

    // new: TextPath round-trips CGPath elements and reports UIBezierPath-style bounds
    @Test func textPath() {
        let bezier = UIBezierPath(ovalIn: CGRect(x: 5, y: 6, width: 40, height: 30))
        let path = TextPath(bezierPath: bezier)
        #expect(!path.isEmpty)
        #expect(TextPath(cgPath: path.cgPath) == path)
        #expect(path.bounds == bezier.cgPath.boundingBox)
        #expect(TextPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1)) != TextPath(rect: CGRect(
            x: 0,
            y: 0,
            width: 2,
            height: 1
        )))
    }
}
