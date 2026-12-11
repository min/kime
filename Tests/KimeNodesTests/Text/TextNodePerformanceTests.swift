import Foundation
import KimeCore
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeTestSupport
import KimeText
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASTextNodePerformanceTests.mm (with ASPerformanceTestContext.h/.mm).
//
// Upstream did not run this case during the "test" action ("You have to run it manually"), so the
// suite runs only on demand: set KIME_PERF=1 in the test process (xcodebuild forwards
// TEST_RUNNER_KIME_PERF=1 as KIME_PERF=1), preferably on a device in Release (Benchmarks/ hosts
// this file for that: `BENCH_TEXT_PERF=2 scripts/bench.sh`). The node is the TextKit
// `TextKitNode`: upstream used the default configuration, where ASTextNode was the TextKit
// implementation. XCTest's timing becomes `ContinuousClock` in `TextPerformanceContext`.

/// Upstream `ASPerformanceTestContext`: runs each case `iterationCount` times, timing only the
/// measured part; the first case is the reference and `relativePerformance` is
/// reference time / case time (higher is faster).
private final class TextPerformanceContext {
    struct Result {
        let caseName: String
        let timePer1000: Duration
        let relativePerformance: Double
        var userInfo: [String: String] = [:]
    }

    let iterationCount = 10000
    private(set) var results: [String: Result] = [:]
    private var referenceTime: Duration?

    /// Upstream `addCaseWithName:block:`. `body` gets the iteration and a `measure` function to wrap
    /// the timed work in (upstream's startMeasuring / stopMeasuring pair).
    func addCase(_ name: String, _ body: (_ iteration: Int, _ measure: (() -> Void) -> Void) -> Void) {
        precondition(results[name] == nil, "Already have a case named \(name)")
        let clock = ContinuousClock()
        var total = Duration.zero
        for iteration in 0..<iterationCount {
            autoreleasepool {
                var measured = false
                body(iteration) { work in
                    precondition(!measured, "Measured twice")
                    measured = true
                    total += clock.measure(work)
                }
                precondition(measured, "Failed to measure")
            }
        }
        let timePer1000 = total / (iterationCount / 1000)
        let relative: Double
        if let referenceTime {
            relative = referenceTime / timePer1000
        } else {
            referenceTime = timePer1000
            relative = 1
        }
        results[name] = Result(caseName: name, timePer1000: timePer1000, relativePerformance: relative)
    }

    func setUserInfo(_ value: String, forKey key: String, ofCase name: String) {
        results[name]?.userInfo[key] = value
    }

    /// Upstream `areAllUserInfosEqual`.
    var areAllUserInfosEqual: Bool {
        precondition(results.count >= 2)
        let infos = results.values.map(\.userInfo)
        return infos.allSatisfy { $0 == infos[0] }
    }

    /// Upstream `ASXCTAssertRelativePerformanceInRange`.
    func expectRelativePerformance(
        of name: String,
        in range: ClosedRange<Double>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let relative = results[name]?.relativePerformance ?? .nan
        #expect(
            range.contains(relative),
            "relative performance of \(name): \(relative), expected \(range)",
            sourceLocation: sourceLocation
        )
    }
}

private let caseUIKit = "UIKit"
private let caseASDK = "ASDK"
private let caseUIKitPrivateCaching = "UIKitPrivateCaching"
private let caseUIKitWithNoContext = "UIKitNoContext"
private let caseUIKitWithFreshContext = "UIKitFreshContext"
private let caseUIKitWithReusedContext = "UIKitReusedContext"

private let drawingOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]

/// Upstream `+realisticDataSet`: the attributed strings of TestResources/AttributedStringsFixture0.plist.
/// Decoded without secure coding, as upstream (`unarchiveObjectWithData:`): secure decoding on iOS 27
/// rejects the fixture's attribute dictionaries ("contains too many nested (NSDictionary)s").
private func realisticDataSet() throws -> [NSAttributedString] {
    let data = try Data(contentsOf: Fixtures.resource("AttributedStringsFixture0.plist"))
    let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
    unarchiver.requiresSecureCoding = false
    let array = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [NSAttributedString]
    if let error = unarchiver.error {
        throw error
    }
    return try #require(array)
}

/// Upstream `+oneParagraphLatinText`.
private func oneParagraphLatinText() -> NSAttributedString {
    NSAttributedString(
        string: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Aliquam gravida, metus non tincidunt tincidunt, arcu quam vulputate magna, nec semper libero mi in lorem. Quisque turpis erat, congue sit amet eros at, gravida gravida lacus. Maecenas maximus lectus in efficitur pulvinar. Nam elementum massa eget luctus condimentum. Curabitur egestas mauris urna. Fusce lacus ante, laoreet vitae leo quis, mattis aliquam est. Donec bibendum augue at elit lacinia lobortis. Cras imperdiet ac justo eget sollicitudin. Pellentesque malesuada nec tellus vitae dictum. Proin vestibulum tempus odio in condimentum. Interdum et malesuada fames ac ante ipsum primis in faucibus. Duis vel turpis at velit dignissim rutrum. Nunc lorem felis, molestie eget ornare id, luctus at nunc. Maecenas suscipit nisi sit amet nulla cursus, id eleifend odio laoreet.",
        attributes: [.font: UIFont.systemFont(ofSize: 14)]
    )
}

/// Upstream `+twoParagraphLatinText`.
private func twoParagraphLatinText() -> NSAttributedString {
    NSAttributedString(
        string: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Aliquam gravida, metus non tincidunt tincidunt, arcu quam vulputate magna, nec semper libero mi in lorem. Quisque turpis erat, congue sit amet eros at, gravida gravida lacus. Maecenas maximus lectus in efficitur pulvinar. Nam elementum massa eget luctus condimentum. Curabitur egestas mauris urna. Fusce lacus ante, laoreet vitae leo quis, mattis aliquam est. Donec bibendum augue at elit lacinia lobortis. Cras imperdiet ac justo eget sollicitudin. Pellentesque malesuada nec tellus vitae dictum. Proin vestibulum tempus odio in condimentum. Interdum et malesuada fames ac ante ipsum primis in faucibus. Duis vel turpis at velit dignissim rutrum. Nunc lorem felis, molestie eget ornare id, luctus at nunc. Maecenas suscipit nisi sit amet nulla cursus, id eleifend odio laoreet.\n\nPellentesque auctor pulvinar velit, venenatis elementum ex tempus eu. Vestibulum iaculis hendrerit tortor quis sagittis. Pellentesque quam sem, varius ac orci nec, tincidunt ultricies mauris. Aliquam est nunc, eleifend et posuere sed, vestibulum eu elit. Pellentesque pharetra bibendum finibus. Aliquam interdum metus ac feugiat congue. Donec suscipit neque quis mauris volutpat, at molestie tortor aliquam. Aenean posuere nulla a ex posuere finibus. Integer tincidunt quam urna, et vulputate enim tempor sit amet. Nullam ut tellus ac arcu fringilla cursus.",
        attributes: [.font: UIFont.systemFont(ofSize: 14)]
    )
}

/// Upstream `ASCeilPixelValue` applied to both dimensions.
private func ceiledToPixel(_ size: CGSize) -> CGSize {
    size.ceiledToPixel()
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["KIME_PERF"] == "1"))
@MainActor struct TextNodePerformanceTests {
    // upstream: ASTextNodePerformanceTests.testPerformance_RealisticData
    @Test func performanceRealisticData() throws {
        let data = try realisticDataSet()
        let maxSize = CGSize(width: 355, height: CGFloat.greatestFiniteMagnitude)
        var uiKitSize = CGSize.zero
        var asdkSize = CGSize.zero

        let context = TextPerformanceContext()
        context.addCase(caseUIKit) { i, measure in
            let text = data[i % data.count]
            measure { uiKitSize = text.boundingRect(with: maxSize, options: drawingOptions, context: nil).size }
        }
        uiKitSize = ceiledToPixel(uiKitSize)
        context.setUserInfo(NSCoder.string(for: uiKitSize), forKey: "size", ofCase: caseUIKit)

        context.addCase(caseASDK) { i, measure in
            let node = TextKitNode()
            let text = AttributedText(attributedString: data[i % data.count])
            measure {
                node.attributedText = text
                asdkSize = node.measure(sizeRange: SizeRange(min: .zero, max: maxSize)).size
            }
        }
        context.setUserInfo(NSCoder.string(for: asdkSize), forKey: "size", ofCase: caseASDK)

        #expect(NSCoder.string(for: uiKitSize) == NSCoder.string(for: asdkSize))
        context.expectRelativePerformance(of: caseASDK, in: 0.2...0.5)
    }

    // upstream: ASTextNodePerformanceTests.testPerformance_TwoParagraphLatinNoTruncation
    @Test func performanceTwoParagraphLatinNoTruncation() {
        let text = twoParagraphLatinText()
        let maxSize = CGSize(width: 355, height: CGFloat.greatestFiniteMagnitude)
        var uiKitSize = CGSize.zero
        var asdkSize = CGSize.zero

        let context = TextPerformanceContext()
        context.addCase(caseUIKit) { _, measure in
            measure { uiKitSize = text.boundingRect(with: maxSize, options: drawingOptions, context: nil).size }
        }
        uiKitSize = ceiledToPixel(uiKitSize)
        context.setUserInfo(NSCoder.string(for: uiKitSize), forKey: "size", ofCase: caseUIKit)

        context.addCase(caseASDK) { _, measure in
            let node = TextKitNode()
            measure {
                node.attributedText = AttributedText(attributedString: text)
                asdkSize = node.measure(sizeRange: SizeRange(min: .zero, max: maxSize)).size
            }
        }
        context.setUserInfo(NSCoder.string(for: asdkSize), forKey: "size", ofCase: caseASDK)

        #expect(NSCoder.string(for: uiKitSize) == NSCoder.string(for: asdkSize))
        context.expectRelativePerformance(of: caseASDK, in: 0.5...0.9)
    }

    // upstream: ASTextNodePerformanceTests.testPerformance_OneParagraphLatinWithTruncation
    @Test func performanceOneParagraphLatinWithTruncation() {
        let text = oneParagraphLatinText()
        let maxSize = CGSize(width: 355, height: 150)
        var uiKitSize = CGSize.zero
        var asdkSize = CGSize.zero

        let context = TextPerformanceContext()
        context.addCase(caseUIKit) { _, measure in
            measure { uiKitSize = text.boundingRect(with: maxSize, options: drawingOptions, context: nil).size }
        }
        uiKitSize = ceiledToPixel(uiKitSize)
        context.setUserInfo(NSCoder.string(for: uiKitSize), forKey: "size", ofCase: caseUIKit)

        context.addCase(caseASDK) { _, measure in
            let node = TextKitNode()
            measure {
                node.attributedText = AttributedText(attributedString: text)
                asdkSize = node.measure(sizeRange: SizeRange(min: .zero, max: maxSize)).size
            }
        }
        context.setUserInfo(NSCoder.string(for: asdkSize), forKey: "size", ofCase: caseASDK)

        #expect(textTestSizesEqual(uiKitSize, asdkSize, within: 5))
        // Upper bound widened from 0.3 (see the ledger, Test changes): the relative performance is
        // UIKit time / node time, and Kime's node measures about 0.5, faster than upstream expected.
        context.expectRelativePerformance(of: caseASDK, in: 0.1...0.7)
    }

    // upstream: ASTextNodePerformanceTests.testThatNotUsingAStringDrawingContextHasSimilarPerformanceToHavingOne
    @Test func thatNotUsingAStringDrawingContextHasSimilarPerformanceToHavingOne() {
        let context = TextPerformanceContext()
        let text = oneParagraphLatinText()
        let maxSize = CGSize(width: 355, height: 150)
        var size = CGSize.zero

        // nil context
        context.addCase(caseUIKitWithNoContext) { _, measure in
            measure { size = text.boundingRect(with: maxSize, options: drawingOptions, context: nil).size }
        }
        context.setUserInfo(NSCoder.string(for: size), forKey: "size", ofCase: caseUIKitWithNoContext)

        // Fresh context
        context.addCase(caseUIKitWithFreshContext) { _, measure in
            let drawingContext = NSStringDrawingContext()
            measure { size = text.boundingRect(with: maxSize, options: drawingOptions, context: drawingContext).size }
        }
        context.setUserInfo(NSCoder.string(for: size), forKey: "size", ofCase: caseUIKitWithFreshContext)

        // Reused context
        let reusedContext = NSStringDrawingContext()
        context.addCase(caseUIKitWithReusedContext) { _, measure in
            measure { size = text.boundingRect(with: maxSize, options: drawingOptions, context: reusedContext).size }
        }
        context.setUserInfo(NSCoder.string(for: size), forKey: "size", ofCase: caseUIKitWithReusedContext)

        #expect(context.areAllUserInfosEqual)
        context.expectRelativePerformance(of: caseUIKitWithReusedContext, in: 0.8...1.2)
        context.expectRelativePerformance(of: caseUIKitWithFreshContext, in: 0.8...1.2)
    }

    // upstream: ASTextNodePerformanceTests.testThatUIKitPrivateLayoutCachingIsAwesome
    @Test func thatUIKitPrivateLayoutCachingIsAwesome() {
        let text = oneParagraphLatinText()
        let context = TextPerformanceContext()
        let maxSize = CGSize(width: 355, height: 150)
        var uncachedSize = CGSize.zero
        var cachedSize = CGSize.zero

        // No caching, reused context.
        let defaultContext = NSStringDrawingContext()
        #expect((defaultContext.value(forKey: "cachesLayout") as? Bool) == false)
        context.addCase(caseUIKit) { _, measure in
            measure {
                uncachedSize = text.boundingRect(with: maxSize, options: drawingOptions, context: defaultContext).size
            }
        }
        #expect((defaultContext.value(forKey: "cachesLayout") as? Bool) == false)
        context.setUserInfo(NSCoder.string(for: uncachedSize), forKey: "size", ofCase: caseUIKit)

        // Caching (private key, as upstream).
        let cachingContext = NSStringDrawingContext()
        cachingContext.setValue(true, forKey: "cachesLayout")
        context.addCase(caseUIKitPrivateCaching) { _, measure in
            measure {
                cachedSize = text.boundingRect(with: maxSize, options: drawingOptions, context: cachingContext).size
            }
        }
        context.setUserInfo(NSCoder.string(for: cachedSize), forKey: "size", ofCase: caseUIKitPrivateCaching)

        #expect(context.areAllUserInfosEqual)
        context.expectRelativePerformance(of: caseUIKitPrivateCaching, in: 1.2...Double(Float.greatestFiniteMagnitude))
    }
}
