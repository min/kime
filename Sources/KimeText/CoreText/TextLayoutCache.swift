import CoreGraphics
import KimeCore
import Synchronization

/// Process-wide LRU cache of recent `TextLayout`s per `AttributedText`.
package final class TextLayoutCache: Sendable {
    package static let shared = TextLayoutCache()
    package static let layoutsPerText = 3

    final class Entry: Sendable {
        let layouts = Mutex<[(constrainedSize: CGSize, layout: TextLayout)]>([])
    }

    private let entries: Mutex<Entries>

    private struct Entries {
        struct Slot {
            var text: AttributedText
            var entry: Entry
            var newer: Int
            var older: Int
        }

        var slotByText: [AttributedText: Int] = [:]
        var slots: [Slot] = []
        var newest = -1
        var oldest = -1

        init(capacity: Int) {
            slotByText.reserveCapacity(capacity + 1)
            slots.reserveCapacity(capacity)
        }

        mutating func entry(for text: AttributedText, limit: Int) -> (entry: Entry, evicted: Slot?) {
            if let index = slotByText[text] {
                if index != newest {
                    unlink(index)
                    pushNewest(index)
                }
                return (slots[index].entry, nil)
            }
            let entry = Entry()
            let index: Int
            var evicted: Slot?
            if slots.count < limit {
                index = slots.count
                slots.append(Slot(text: text, entry: entry, newer: -1, older: -1))
            } else {
                index = oldest
                unlink(index)
                evicted = slots[index]
                slotByText[slots[index].text] = nil
                slots[index].text = text
                slots[index].entry = entry
            }
            slotByText[text] = index
            pushNewest(index)
            return (entry, evicted)
        }

        private mutating func unlink(_ index: Int) {
            let (newer, older) = (slots[index].newer, slots[index].older)
            if newer >= 0 {
                slots[newer].older = older
            } else {
                newest = older
            }
            if older >= 0 {
                slots[older].newer = newer
            } else {
                oldest = newer
            }
        }

        private mutating func pushNewest(_ index: Int) {
            slots[index].newer = -1
            slots[index].older = newest
            if newest >= 0 {
                slots[newest].newer = index
            }
            newest = index
            if oldest < 0 {
                oldest = index
            }
        }

        var textsByRecency: [AttributedText] {
            var result: [AttributedText] = []
            var index = newest
            while index >= 0 {
                result.append(slots[index].text)
                index = slots[index].older
            }
            return result
        }
    }

    package let entryLimit: Int

    package init(entryLimit: Int = 1000) {
        self.entryLimit = entryLimit
        entries = Mutex(Entries(capacity: max(entryLimit, 1)))
    }

    package var textsByRecency: [AttributedText] {
        entries.withLock { $0.textsByRecency }
    }

    /// A cached layout for `container` and `text`, or a new one (built from `previous`, the layout of an earlier
    /// version of the text, when it can be: see `TextLayout(container:text:previous:)`).
    package func layout(container: TextContainer, text: AttributedText, previous: TextLayout? = nil) -> TextLayout? {
        let limit = max(entryLimit, 1)
        let (entry, evicted) = entries.withLock { $0.entry(for: text, limit: limit) }
        withExtendedLifetime(evicted) {}

        return entry.layouts.withLock { layouts in
            let containerBounds = CGRect(origin: .zero, size: container.size)
            for (constrainedSize, layout) in layouts {
                let layoutSize = layout.textBoundingSize
                let minRect = CGRect(
                    x: 0, y: 0,
                    width: min(layoutSize.width, constrainedSize.width),
                    height: min(layoutSize.height, constrainedSize.height)
                )
                guard containerBounds.contains(minRect) else { continue }
                let maxRect = CGRect(
                    x: 0, y: 0,
                    width: max(layoutSize.width, constrainedSize.width),
                    height: max(layoutSize.height, constrainedSize.height)
                )
                guard maxRect.contains(containerBounds),
                      container.size == constrainedSize,
                      container.hasSameLayoutParameters(as: layout.container) else { continue }
                return layout
            }
            for (_, layout) in layouts {
                if let reused = layout.reused(in: container) {
                    return reused
                }
            }
            guard let layout = TextLayout(container: container, text: text, previous: previous) else { return nil }
            layouts.insert((container.size, layout), at: 0)
            if layouts.count > Self.layoutsPerText {
                layouts.removeLast()
            }
            return layout
        }
    }

    package func removeAll() {
        let limit = max(entryLimit, 1)
        let old = entries.withLock { entries in
            let old = entries
            entries = Entries(capacity: limit)
            return old
        }
        withExtendedLifetime(old) {}
    }
}
