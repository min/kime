import CoreGraphics
import KimeLayout
import KimeSwiftUI
import SwiftUI
import Testing

@Suite("KimeSizingTests") struct KimeSizingTests {
    @Test func fitPolicyTranslatesProposals() {
        let sizing = KimeSizing.fit

        let finite = sizing.sizeRange(proposal: ProposedViewSize(width: 320, height: 480))
        #expect(finite.min == .zero)
        #expect(finite.max == CGSize(width: 320, height: 480))

        let unspecified = sizing.sizeRange(proposal: .unspecified)
        #expect(unspecified.min == .zero)
        #expect(unspecified.max == CGSize(width: CGFloat.infinity, height: CGFloat.infinity))

        let infinite = sizing.sizeRange(proposal: .infinity)
        #expect(infinite.min == .zero)
        #expect(infinite.max == CGSize(width: CGFloat.infinity, height: CGFloat.infinity))

        let zero = sizing.sizeRange(proposal: .zero)
        #expect(zero.min == .zero)
        #expect(zero.max == .zero)
    }

    @Test func fillPoliciesPinFiniteAxesOnly() {
        let fillWidth = KimeSizing.fillWidth.sizeRange(proposal: ProposedViewSize(width: 300, height: nil))
        #expect(fillWidth.min == CGSize(width: 300, height: 0))
        #expect(fillWidth.max == CGSize(width: 300, height: CGFloat.infinity))

        let fillHeight = KimeSizing.fillHeight.sizeRange(proposal: ProposedViewSize(width: nil, height: 200))
        #expect(fillHeight.min == CGSize(width: 0, height: 200))
        #expect(fillHeight.max == CGSize(width: CGFloat.infinity, height: 200))

        let fillBoth = KimeSizing.fill.sizeRange(proposal: ProposedViewSize(width: 300, height: 200))
        #expect(fillBoth.min == CGSize(width: 300, height: 200))
        #expect(fillBoth.max == CGSize(width: 300, height: 200))

        let fillInfinite = KimeSizing.fill.sizeRange(proposal: .infinity)
        #expect(fillInfinite.min == .zero)
        #expect(fillInfinite.max == CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
    }

    @Test func negativeProposalDimensionsClampToZero() {
        let range = KimeSizing.fill.sizeRange(proposal: ProposedViewSize(width: -10, height: -5))
        #expect(range.min == .zero)
        #expect(range.max == .zero)
    }
}
