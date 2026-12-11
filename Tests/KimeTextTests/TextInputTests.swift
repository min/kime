import Foundation
@testable import KimeText
import Testing

@Suite struct TextInputTests {
    // new: -[ASTextPosition compare:] orders by offset, then backward before forward
    @Test func positionOrdering() {
        #expect(TextPosition(offset: 1) < TextPosition(offset: 2))
        #expect(TextPosition(offset: 2, affinity: .backward) < TextPosition(offset: 2, affinity: .forward))
        #expect(!(TextPosition(offset: 2, affinity: .forward) < TextPosition(offset: 2, affinity: .backward)))
        #expect(!(TextPosition(offset: 2) < TextPosition(offset: 2)))
        #expect(TextPosition(offset: 2) == TextPosition(offset: 2, affinity: .forward))
        #expect(TextPosition(offset: 2) != TextPosition(offset: 2, affinity: .backward))
    }

    // new: +[ASTextRange rangeWithStart:end:] swaps reversed positions
    @Test func rangeOrdersItsEnds() {
        let range = TextRange(start: TextPosition(offset: 5), end: TextPosition(offset: 2))
        #expect(range.start.offset == 2)
        #expect(range.end.offset == 5)
        #expect(range.nsRange == NSRange(location: 2, length: 3))
        #expect(!range.isEmpty)
    }

    // new: +[ASTextRange rangeWithRange:affinity:] / +defaultRange / -isEmpty
    @Test func rangeFromNSRange() {
        let range = TextRange(range: NSRange(location: 3, length: 4), affinity: .backward)
        #expect(range.start == TextPosition(offset: 3, affinity: .backward))
        #expect(range.end == TextPosition(offset: 7, affinity: .backward))
        #expect(TextRange.default == TextRange(range: NSRange(location: 0, length: 0)))
        #expect(TextRange.default.isEmpty)
        #expect(TextRange.default.start.affinity == .forward)
    }
}
