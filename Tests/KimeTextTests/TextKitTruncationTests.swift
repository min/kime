import Foundation
@testable import KimeText
import Testing
import UIKit

private let sentence = "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers Odd Future master cleanse tattooed four dollar toast small batch kale chips leggings meh photo booth occupy irony."

private func makeContext(_ size: CGSize, lineBreakMode: NSLineBreakMode = .byWordWrapping) -> TextKitContext {
    TextKitContext(
        attributedString: AttributedText(attributedString: NSAttributedString(string: sentence, attributes: [:])),
        tintColor: nil,
        lineBreakMode: lineBreakMode,
        maximumNumberOfLines: 0,
        exclusionPaths: [],
        constrainedSize: size
    )
}

private let simpleTruncation = AttributedText(attributedString: NSAttributedString(string: "...", attributes: [:]))

private func drawnString(_ context: TextKitContext) -> String {
    context.withLockedComponents { _, textStorage, _ in textStorage.string }
}

@Suite struct TextKitTruncationTests {
    // upstream: ASTextKitTruncationTests.testEmptyTruncationStringSameAsStraightTextKitTailTruncation
    @Test func emptyTruncationStringSameAsStraightTextKitTailTruncation() {
        let context = makeContext(CGSize(width: 100, height: 50))
        let textKitVisibleRange = context.withLockedComponents { layoutManager, _, textContainer in
            layoutManager.characterRange(
                forGlyphRange: layoutManager.glyphRange(for: textContainer),
                actualGlyphRange: nil
            )
        }
        let truncater = TextKitTailTruncater(
            context: context,
            truncationAttributedString: nil,
            avoidTailTruncationSet: nil
        )
        truncater.truncate()
        #expect(truncater.visibleRanges.first == textKitVisibleRange)
        #expect(truncater.firstVisibleRange == textKitVisibleRange)
    }

    // upstream: ASTextKitTruncationTests.testSimpleTailTruncation
    @Test func simpleTailTruncation() {
        let context = makeContext(CGSize(width: 100, height: 60))
        let truncater = TextKitTailTruncater(
            context: context,
            truncationAttributedString: simpleTruncation,
            avoidTailTruncationSet: CharacterSet(charactersIn: "")
        )
        truncater.truncate()
        #expect(drawnString(context) == "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers...")
        #expect(truncater.visibleRanges.first == NSRange(location: 0, length: 62))
        #expect(truncater.firstVisibleRange == NSRange(location: 0, length: 62))
    }

    // upstream: ASTextKitTruncationTests.testAvoidedCharTailWordBoundaryTruncation
    @Test func avoidedCharTailWordBoundaryTruncation() {
        let context = makeContext(CGSize(width: 100, height: 50))
        let truncater = TextKitTailTruncater(
            context: context,
            truncationAttributedString: simpleTruncation,
            avoidTailTruncationSet: CharacterSet(charactersIn: ".")
        )
        truncater.truncate()
        // The "." right after "Carles" is removed.
        #expect(drawnString(context) == "90's cray photo booth tote bag bespoke Carles...")
    }

    // upstream: ASTextKitTruncationTests.testAvoidedCharTailCharBoundaryTruncation
    @Test func avoidedCharTailCharBoundaryTruncation() {
        let context = makeContext(CGSize(width: 50, height: 50), lineBreakMode: .byCharWrapping)
        let truncater = TextKitTailTruncater(
            context: context,
            truncationAttributedString: simpleTruncation,
            avoidTailTruncationSet: CharacterSet(charactersIn: ".")
        )
        truncater.truncate()
        #expect(drawnString(context) == "90's cray photo booth t...")
    }

    // upstream: ASTextKitTruncationTests.testHandleZeroSizeConstrainedSize
    @Test func handleZeroSizeConstrainedSize() {
        let context = makeContext(.zero)
        let truncater = TextKitTailTruncater(
            context: context,
            truncationAttributedString: simpleTruncation,
            avoidTailTruncationSet: nil
        )
        truncater.truncate()
        #expect(truncater.visibleRanges.isEmpty)
        // Upstream computed but never asserted this comparison.
        #expect(truncater.firstVisibleRange == NSRange(location: 0, length: 0))
    }

    // upstream: ASTextKitTruncationTests.testHandleZeroHeightConstrainedSize
    @Test func handleZeroHeightConstrainedSize() {
        let context = makeContext(CGSize(width: 50, height: 0), lineBreakMode: .byCharWrapping)
        let truncater = TextKitTailTruncater(
            context: context,
            truncationAttributedString: simpleTruncation,
            avoidTailTruncationSet: CharacterSet(charactersIn: ".")
        )
        // XCTAssertNoThrow: completing without trapping is the expectation.
        truncater.truncate()
        #expect(truncater.firstVisibleRange.location == 0)
    }

    // new: -[ASTextKitContext initWithAttributedString:tintColor:…] applies the tint color only when the
    // string has no foreground color, and configures the container (padding 0, line limit, break mode)
    @Test func contextConfiguresStack() {
        let tinted = TextKitContext(
            attributedString: AttributedText(string: "abc"), tintColor: .red, lineBreakMode: .byTruncatingTail,
            maximumNumberOfLines: 2, exclusionPaths: [TextPath(rect: CGRect(x: 0, y: 0, width: 5, height: 5))],
            constrainedSize: CGSize(width: 80, height: 90)
        )
        let (color, padding, lines, mode, size, exclusions, usesLeading) = tinted
            .withLockedComponents { layoutManager, storage, container in
                (
                    storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
                    container.lineFragmentPadding, container.maximumNumberOfLines, container.lineBreakMode,
                    container.size, container.exclusionPaths.count, layoutManager.usesFontLeading
                )
            }
        #expect(color == .red)
        #expect(padding == 0)
        #expect(lines == 2)
        #expect(mode == .byTruncatingTail)
        #expect(size == CGSize(width: 80, height: 90))
        #expect(exclusions == 1)
        #expect(!usesLeading)

        let colored = TextKitContext(
            attributedString: AttributedText(string: "abc", attributes: [.foregroundColor: UIColor.blue]),
            tintColor: .red,
            lineBreakMode: .byWordWrapping, maximumNumberOfLines: 0, exclusionPaths: [], constrainedSize: CGSize(
                width: 80,
                height: 90
            )
        )
        let kept = colored.withLockedComponents { _, storage, _ in storage.attribute(
            .foregroundColor,
            at: 0,
            effectiveRange: nil
        ) as? UIColor }
        #expect(kept == .blue)
    }

    // new: TextKitContext serialises concurrent access to one stack from many tasks
    @Test func concurrentLockedAccess() async {
        let context = makeContext(CGSize(width: 100, height: 1000))
        let lengths = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    context.withLockedComponents { layoutManager, storage, container in
                        _ = layoutManager.usedRect(for: container)
                        return storage.length
                    }
                }
            }
            var results: [Int] = []
            for await length in group {
                results.append(length)
            }
            return results
        }
        #expect(lengths == Array(repeating: (sentence as NSString).length, count: 16))
    }
}
