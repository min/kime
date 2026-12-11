import Foundation
@testable import KimeText
import Testing
import UIKit

// The ASTextNode2 layout cache (upstream ASTextNodeCompatibleLayoutWithContainerAndText in
// ASTextNode2.mm), moved into KimeText as TextLayoutCache.

private let text =
    AttributedText(
        attributedString: attributed(
            "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers Odd Future master cleanse."
        )
    )

private func container(width: CGFloat, height: CGFloat = 1000) -> TextContainer {
    TextContainer(size: CGSize(width: width, height: height))
}

@Suite struct TextLayoutCacheTests {
    // new: ASTextNodeCompatibleLayoutWithContainerAndText returns the cached layout for an identical request
    @Test func identicalRequestHitsCache() throws {
        let cache = TextLayoutCache()
        let first = try #require(cache.layout(container: container(width: 150), text: text))
        let second = try #require(cache.layout(container: container(width: 150), text: text))
        #expect(first === second)
    }

    // new: the cache keys on text equality, not identity
    @Test func equalTextHitsCache() throws {
        let cache = TextLayoutCache()
        let first = try #require(cache.layout(container: container(width: 150), text: text))
        let copy = AttributedText(attributedString: text.attributedString.mutableCopy() as! NSAttributedString)
        #expect(cache.layout(container: container(width: 150), text: copy) === first)
    }

    // new: a different container size gives a fresh layout with the requested size
    @Test func differentSizeMisses() throws {
        let cache = TextLayoutCache()
        let narrow = try #require(cache.layout(container: container(width: 100), text: text))
        let wide = try #require(cache.layout(container: container(width: 300), text: text))
        #expect(narrow !== wide)
        #expect(narrow.container.size.width == 100)
        #expect(wide.container.size.width == 300)
    }

    // new: insets, exclusion paths, row limit, truncation type and token all invalidate a cached layout
    @Test func layoutParametersMiss() throws {
        let cache = TextLayoutCache()
        let base = container(width: 150)
        let cached = try #require(cache.layout(container: base, text: text))
        var variants: [TextContainer] = []
        var c = base; c.insets = UIEdgeInsets(top: 1, left: 1, bottom: 1, right: 1); variants.append(c)
        c = base; c.exclusionPaths = [TextPath(rect: CGRect(x: 0, y: 0, width: 20, height: 20))]; variants.append(c)
        c = base; c.maximumNumberOfRows = 1; variants.append(c)
        c = base; c.truncationType = .end; variants.append(c)
        c = base; c.truncationToken = AttributedText(string: "+"); variants.append(c)
        for variant in variants {
            let layout = try #require(cache.layout(container: variant, text: text))
            #expect(layout !== cached)
            #expect(layout.container.hasSameLayoutParameters(as: variant))
        }
    }

    // new: the cache keeps at most three layouts per text, evicting the oldest
    @Test func keepsThreeLayoutsPerText() throws {
        let cache = TextLayoutCache()
        #expect(TextLayoutCache.layoutsPerText == 3)
        let first = try #require(cache.layout(container: container(width: 100), text: text))
        for width in [110.0, 120.0, 130.0] {
            _ = cache.layout(container: container(width: width), text: text)
        }
        #expect(cache.layout(container: container(width: 100), text: text) !== first)
        let recent = try #require(cache.layout(container: container(width: 130), text: text))
        #expect(cache.layout(container: container(width: 130), text: text) === recent)
    }

    // new: at most `entryLimit` texts are kept; the least recently used text is evicted first
    @Test func evictsLeastRecentlyUsedText() throws {
        let cache = TextLayoutCache(entryLimit: 3)
        let texts = (0..<5).map { AttributedText(string: "text \($0)") }
        let first = try #require(cache.layout(container: container(width: 150), text: texts[0]))
        _ = cache.layout(container: container(width: 150), text: texts[1])
        _ = cache.layout(container: container(width: 150), text: texts[2])
        #expect(cache.textsByRecency == [texts[2], texts[1], texts[0]])
        // Using text 0 makes text 1 the least recently used: adding text 3 evicts text 1.
        #expect(cache.layout(container: container(width: 150), text: texts[0]) === first)
        _ = cache.layout(container: container(width: 150), text: texts[3])
        #expect(cache.textsByRecency == [texts[3], texts[0], texts[2]])
        _ = cache.layout(container: container(width: 150), text: texts[4])
        #expect(cache.textsByRecency == [texts[4], texts[3], texts[0]])
        #expect(cache.layout(container: container(width: 150), text: texts[0]) === first)
        #expect(cache.textsByRecency == [texts[0], texts[4], texts[3]])
    }

    // new: a cache limited to one text replaces it on every new text
    @Test func entryLimitOfOne() throws {
        let cache = TextLayoutCache(entryLimit: 1)
        let a = AttributedText(string: "a"), b = AttributedText(string: "b")
        let first = try #require(cache.layout(container: container(width: 150), text: a))
        #expect(cache.layout(container: container(width: 150), text: a) === first)
        _ = cache.layout(container: container(width: 150), text: b)
        #expect(cache.textsByRecency == [b])
        #expect(cache.layout(container: container(width: 150), text: a) !== first)
        #expect(cache.textsByRecency == [a])
    }

    // new: removeAll() drops every cached layout
    @Test func removeAll() throws {
        let cache = TextLayoutCache()
        let first = try #require(cache.layout(container: container(width: 150), text: text))
        cache.removeAll()
        #expect(cache.layout(container: container(width: 150), text: text) !== first)
    }

    // new: the cache returns nil when layout fails (zero-sized container)
    @Test func failedLayoutIsNil() {
        #expect(TextLayoutCache().layout(container: TextContainer(size: .zero), text: text) == nil)
    }

    // new: cached layouts equal fresh ones and the cache is safe to use from many tasks at once
    @Test func concurrentUse() async throws {
        let cache = TextLayoutCache()
        let fresh = try #require(TextLayout(container: container(width: 150), text: text))
        let ranges = await withTaskGroup(of: [NSRange]?.self) { group in
            for _ in 0..<32 {
                group.addTask { cache.layout(container: container(width: 150), text: text)?.lines.map(\.range) }
            }
            var all: [[NSRange]?] = []
            for await result in group {
                all.append(result)
            }
            return all
        }
        for result in ranges {
            #expect(result == fresh.lines.map(\.range))
        }
    }
}
