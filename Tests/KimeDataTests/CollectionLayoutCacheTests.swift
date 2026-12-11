import CoreGraphics
import Foundation
@testable import KimeData
import Testing

/// Upstream has no tests for ASCollectionLayoutCache; expected values follow ASCollectionLayoutCache.mm.
@Suite struct CollectionLayoutCacheTests {
    private let fixture = LayoutStateFixture()

    // new: -setLayout:forContext: / -layoutForContext: look up by context equality
    @Test func storeAndLookUp() {
        let cache = CollectionLayoutCache<String>()
        let map = fixture.map
        let context = fixture.context(map)
        #expect(cache.layout(for: context) == nil)
        let state = CollectionLayoutState(context: context)
        cache.setLayout(state, for: context)
        #expect(cache.layout(for: context) === state)
        // An equal context (different initial offset) finds the same layout.
        let equal = CollectionLayoutContext(
            viewportSize: fixture.viewport,
            initialContentOffset: CGPoint(x: 0, y: 40),
            scrollableDirections: .vertical,
            elements: map
        )
        #expect(cache.layout(for: equal) === state)
        // A different element map version does not.
        #expect(cache.layout(for: fixture.context(fixture.map)) == nil)
    }

    // new: -setLayout:forContext: replaces an existing entry
    @Test func replace() {
        let cache = CollectionLayoutCache<String>()
        let context = fixture.context(fixture.map)
        let first = CollectionLayoutState(context: context)
        let second = CollectionLayoutState(context: context)
        cache.setLayout(first, for: context)
        cache.setLayout(second, for: context)
        #expect(cache.layout(for: context) === second)
    }

    // new: -removeLayoutForContext: / -removeAllLayouts
    @Test func remove() {
        let cache = CollectionLayoutCache<String>()
        let map = fixture.map
        let narrow = fixture.context(map)
        let wide = CollectionLayoutContext(
            viewportSize: CGSize(width: 300, height: 100),
            initialContentOffset: .zero,
            scrollableDirections: .vertical,
            elements: map
        )
        cache.setLayout(CollectionLayoutState(context: narrow), for: narrow)
        cache.setLayout(CollectionLayoutState(context: wide), for: wide)
        cache.removeLayout(for: narrow)
        #expect(cache.layout(for: narrow) == nil)
        #expect(cache.layout(for: wide) != nil)
        cache.removeAllLayouts()
        #expect(cache.layout(for: wide) == nil)
    }

    // new: entries for an element map are evicted together (upstream: weak element map keys)
    @Test func removeByElementsVersion() {
        let cache = CollectionLayoutCache<String>()
        let oldMap = fixture.map
        let newMap = fixture.map
        let oldContext = fixture.context(oldMap)
        let newContext = fixture.context(newMap)
        cache.setLayout(CollectionLayoutState(context: oldContext), for: oldContext)
        cache.setLayout(CollectionLayoutState(context: newContext), for: newContext)
        cache.removeLayouts(forElementsVersion: oldMap.version)
        #expect(cache.layout(for: oldContext) == nil)
        #expect(cache.layout(for: newContext) != nil)
    }

    // new: the cache is safe to use from many tasks (instance lock upstream)
    @Test func concurrentUse() async {
        let cache = CollectionLayoutCache<String>()
        let map = fixture.map
        let contexts = (1...20).map {
            CollectionLayoutContext(
                viewportSize: CGSize(width: CGFloat($0), height: 100),
                initialContentOffset: .zero,
                scrollableDirections: .vertical,
                elements: map
            )
        }
        await withTaskGroup(of: Void.self) { group in
            for context in contexts {
                group.addTask {
                    cache.setLayout(CollectionLayoutState(context: context), for: context)
                    _ = cache.layout(for: context)
                }
            }
        }
        for context in contexts {
            #expect(cache.layout(for: context) != nil)
        }
    }
}
