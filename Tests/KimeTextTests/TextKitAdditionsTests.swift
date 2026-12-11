import Foundation
@testable import KimeText
import Testing
import UIKit

@Suite struct TextKitAdditionsTests {
    // new: -attributeTextInRange:withTextKitMinimumLineHeight: sets a fresh paragraph style
    @Test func minimumLineHeight() throws {
        let string = NSMutableAttributedString(string: "abcdef")
        string.set(range: NSRange(location: 1, length: 2), minimumLineHeight: 20)
        let style = try #require(string.attribute(.paragraphStyle, at: 1, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.minimumLineHeight == 20)
        #expect(style.maximumLineHeight == 0)
        #expect(string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) == nil)
    }

    // new: -attributeTextInRange:withTextKitLineHeight: sets minimum and maximum
    @Test func fixedLineHeight() throws {
        let string = NSMutableAttributedString(string: "abcdef")
        string.set(range: NSRange(location: 0, length: 6), lineHeight: 18)
        let style = try #require(string.attribute(.paragraphStyle, at: 3, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.minimumLineHeight == 18)
        #expect(style.maximumLineHeight == 18)
    }

    // new: TextKitAdditions methods ignore empty ranges
    @Test func emptyRangeIsIgnored() {
        let string = NSMutableAttributedString(string: "abc")
        string.set(range: NSRange(location: 1, length: 0), minimumLineHeight: 10, maximumLineHeight: 12)
        string.set(range: NSRange(location: 1, length: 0), paragraphStyle: NSParagraphStyle())
        #expect(string.attribute(.paragraphStyle, at: 1, effectiveRange: nil) == nil)
    }
}
