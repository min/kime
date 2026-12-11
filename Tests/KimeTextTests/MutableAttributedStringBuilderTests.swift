import Foundation
@testable import KimeText
import Testing

private let string = "Normcore PBR hella, viral slow-carb mustache chillwave church-key cornhole messenger bag swag vinyl biodiesel ethnic. Fashion axe messenger bag raw denim street art. Flannel Wes Anderson normcore church-key 8-bit. Master cleanse four loko try-hard Carles stumptown ennui, twee literally wayfarers kitsch tofu PBR. Cliche organic post-ironic Wes Anderson kale chips fashion axe. Narwhal Blue Bottle sustainable, Odd Future Godard sriracha banjo disrupt Marfa irony pug Wes Anderson YOLO yr church-key. Mlkshk Intelligentsia semiotics quinoa, butcher meggings wolf Bushwick keffiyeh ethnic pour-over Pinterest letterpress."

private func makeBuilder() -> MutableAttributedStringBuilder {
    MutableAttributedStringBuilder(string: string)
}

/// A random non-empty range inside the builder (upstream used arc4random the same way).
private func randomRange(
    _ builder: MutableAttributedStringBuilder,
    using generator: inout some RandomNumberGenerator
) -> NSRange {
    let location = Int.random(in: 0..<(builder.length - 1), using: &generator)
    let length = Int.random(in: 0..<(builder.length - location), using: &generator)
    return NSRange(location: location, length: max(length, 1))
}

/// Deterministic generator so failures reproduce (upstream used unseeded arc4random).
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct MutableAttributedStringBuilderTests {
    // upstream: ASMutableAttributedStringBuilderTests.testSimpleAttributions
    @Test func simpleAttributions() {
        var generator = SplitMix64(state: 0x5EED)
        for i in 0..<100 {
            let builder = makeBuilder()
            let range = randomRange(builder, using: &generator)
            let key = NSAttributedString.Key("\(i)")
            builder.add(attribute: key, value: "\(i)", range: range)
            let result = builder.composedAttributedString()
            #expect(builder.length == result.length, "out string should have same length as builder")
            var found = false
            result.enumerateAttributes(in: NSRange(
                location: 0,
                length: result.length
            )) { attributes, effectiveRange, _ in
                if attributes[key] as? String == "\(i)" {
                    #expect(effectiveRange == range, "enumerated range should equal the set range")
                    found = true
                }
            }
            #expect(found, "enumeration should have found the attribute we set")
        }
    }

    // upstream: ASMutableAttributedStringBuilderTests.testSetOverAdd
    @Test func setOverAdd() {
        let builder = makeBuilder()
        let key = NSAttributedString.Key("attr")
        let setRange = NSRange(location: 0, length: 1)
        builder.add(attribute: key, value: "val1", range: NSRange(location: 0, length: builder.length))
        builder.set(attributes: [key: "val2"], range: setRange)
        let result = builder.composedAttributedString()

        var setRangeOut = NSRange()
        let setValue = result.attribute(key, at: 0, effectiveRange: &setRangeOut) as? String
        #expect(setRangeOut == setRange, "The out set range should equal the range we used originally")
        #expect(setValue == "val2")

        var addRangeOut = NSRange()
        let addValue = result.attribute(key, at: 2, effectiveRange: &addRangeOut) as? String
        #expect(
            addRangeOut == NSRange(location: 1, length: builder.length - 1),
            "the add range should only cover beyond the set range"
        )
        #expect(addValue == "val1")
    }

    // new: -[ASMutableAttributedStringBuilder replaceCharactersInRange:withString:] flushes pending
    // attribute edits first and keeps length in sync
    @Test func editsInterleaveWithAttributes() {
        let builder = MutableAttributedStringBuilder(string: "hello world")
        let key = NSAttributedString.Key("k")
        builder.add(attribute: key, value: "v", range: NSRange(location: 0, length: 5))
        builder.replaceCharacters(range: NSRange(location: 5, length: 1), string: ", ")
        #expect(builder.length == 12)
        builder.append(attributedString: NSAttributedString(string: "!"))
        builder.deleteCharacters(range: NSRange(location: 0, length: 1))
        let result = builder.composedAttributedString()
        #expect(result.string == "ello, world!")
        var range = NSRange()
        #expect(result.attribute(key, at: 0, effectiveRange: &range) as? String == "v")
        #expect(range == NSRange(location: 0, length: 4))
    }

    // new: -[ASMutableAttributedStringBuilder removeAttribute:range:] applies after pending adds
    @Test func removeAfterAdd() {
        let builder = MutableAttributedStringBuilder(string: "abcdef")
        let key = NSAttributedString.Key("k")
        builder.add(attribute: key, value: "v", range: NSRange(location: 0, length: 6))
        builder.remove(attribute: key, range: NSRange(location: 2, length: 2))
        let result = builder.composedAttributedString()
        #expect(result.attribute(key, at: 1, effectiveRange: nil) != nil)
        #expect(result.attribute(key, at: 2, effectiveRange: nil) == nil)
        #expect(result.attribute(key, at: 4, effectiveRange: nil) != nil)
    }
}
