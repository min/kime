import KimeCore
import KimeDisplay
import KimeNodes
import KimeText
import Synchronization
import UIKit

/// Text node for Markdown content with link activation, VoiceOver support, and streaming display caching.
final class MarkdownTextNode: TextNode, MarkdownBackedNode {
    struct Accessibility: Sendable, Equatable {
        var prefix: String?
        var label: String?
        var isHeader = false
        var isHidden = false
    }

    private struct MarkdownState: Sendable {
        var links: [MarkdownTextLink] = []
        var accessibility = Accessibility()
        var isRightToLeft = false
        var textGeneration = 0
        var measuredSizes: [(generation: Int, fitting: CGSize, size: CGSize)] = []
        var drawnSize: CGSize?
    }

    nonisolated static let synchronousDisplayLength = 800
    nonisolated static let synchronousDisplayMaxArea: CGFloat = 32000

    nonisolated let environment: MarkdownEnvironment
    nonisolated let isAlwaysLeftToRight: Bool
    nonisolated let measurements = Atomic<Int>(0)
    nonisolated private let markdownState = Mutex(MarkdownState())
    nonisolated private let synchronousDisplayPending = Atomic<Bool>(false)
    nonisolated private let streamedTextPending = Atomic<Bool>(false)

    nonisolated init(environment: MarkdownEnvironment, isAlwaysLeftToRight: Bool = false) {
        self.environment = environment
        self.isAlwaysLeftToRight = isAlwaysLeftToRight
        super.init()
        passesThroughNonLinkTouches = true
        placeholderEnabled = false
        let rightToLeft = !isAlwaysLeftToRight && environment.isRightToLeft
        markdownState.withLock { $0.isRightToLeft = rightToLeft }
        contentMode = rightToLeft ? .topRight : .topLeft
        onLinkTap = { [weak self] hit, _ in
            guard let self,
                  let url = (hit.value as? URL) ?? (hit.value as? String)
                  .flatMap({ self.environment.url(destination: $0) }) else { return }
            self.environment.activate(url: url)
        }
    }

    @discardableResult nonisolated func set(text: MarkdownText) -> Bool {
        let linksChanged = markdownState.withLock { state -> Bool in
            guard state.links != text.links else { return false }
            state.links = text.links
            return true
        }
        let changed = attributedText != text.attributedText
        if changed {
            let rightToLeft = !isAlwaysLeftToRight && environment.isRightToLeft
            let directionChanged = markdownState.withLock { state -> Bool in
                state.textGeneration += 1
                state.measuredSizes = []
                guard state.isRightToLeft != rightToLeft else { return false }
                state.isRightToLeft = rightToLeft
                return true
            }
            if directionChanged {
                contentMode = rightToLeft ? .topRight : .topLeft
            }
            attributedText = text.attributedText
            if MarkdownStreamingUpdate.isActive, text.attributedText.length <= Self.synchronousDisplayLength {
                if MainThread.isCurrent {
                    if isLoaded {
                        streamedTextPending.store(true, ordering: .releasing)
                    } else if !synchronousDisplayPending.exchange(true, ordering: .acquiringAndReleasing) {
                        displaysAsynchronously = false
                    }
                } else {
                    streamedTextPending.store(true, ordering: .releasing)
                    if !isLoaded {
                        synchronousDisplayPending.store(true, ordering: .releasing)
                    }
                }
            }
        }
        if linksChanged {
            let hasLinks = !text.links.isEmpty
            performOnMainIfLoaded { [weak self] in self?.isUserInteractionEnabled = hasLinks }
            if isLoaded {
                MainThread.perform { [weak self] in self?.applyLinkActions() }
            }
        }
        return changed
    }

    @MainActor override func layout() {
        super.layout()
        guard streamedTextPending.load(ordering: .acquiring) else { return }
        let size = bounds.size
        let previousDrawnSize = markdownState.withLock { $0.drawnSize }
        guard previousDrawnSize != size,
              streamedTextPending.exchange(false, ordering: .acquiringAndReleasing) else { return }
        guard previousDrawnSize == nil || size.width * size.height <= Self.synchronousDisplayMaxArea else { return }
        synchronousDisplayPending.store(true, ordering: .releasing)
        displaysAsynchronously = false
    }

    @MainActor override func displayWillStart(asynchronously: Bool) {
        super.displayWillStart(asynchronously: asynchronously)
        streamedTextPending.store(false, ordering: .releasing)
        let size = bounds.size
        markdownState.withLock { $0.drawnSize = size }
        guard synchronousDisplayPending.exchange(false, ordering: .acquiringAndReleasing),
              !asynchronously else { return }
        displaysAsynchronously = true
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        let (generation, cached) = markdownState.withLock { state in
            (
                state.textGeneration,
                state.measuredSizes.first { $0.generation == state.textGeneration && $0.fitting == fitting }
            )
        }
        if let cached {
            return cached.size
        }
        measurements.add(1, ordering: .relaxed)
        let size = super.size(fitting: fitting)
        markdownState.withLock { state in
            guard state.textGeneration == generation else { return }
            state.measuredSizes.append((generation, fitting, size))
            if state.measuredSizes.count > 2 {
                state.measuredSizes.removeFirst()
            }
        }
        return size
    }

    nonisolated var links: [MarkdownTextLink] {
        markdownState.withLock { $0.links }
    }

    nonisolated var needsOwnView: Bool {
        markdownState.withLock { !$0.links.isEmpty }
    }

    nonisolated func updateAccessibility(_ change: (inout Accessibility) -> Void) {
        let changed = markdownState.withLock { state -> Bool in
            var accessibility = state.accessibility
            change(&accessibility)
            guard state.accessibility != accessibility else { return false }
            state.accessibility = accessibility
            return true
        }
        guard changed else { return }
        performOnMainIfLoaded { [weak self] in
            guard let self else { return }
            accessibilityTraits = defaultAccessibilityTraits
            useDefaultAccessibilityLabel()
        }
    }

    nonisolated override var defaultAccessibilityLabel: String? {
        let accessibility = markdownState.withLock { $0.accessibility }
        if let label = accessibility.label {
            return label
        }
        let plain = attributedText.map(Self.readableText) ?? ""
        return accessibility.prefix.flatMap { $0.isEmpty ? nil : "\($0), \(plain)" } ?? plain
    }

    nonisolated override var isAccessibilityElement: Bool {
        get { markdownState.withLock { $0.accessibility.isHidden } ? false : super.isAccessibilityElement }
        set { super.isAccessibilityElement = newValue }
    }

    nonisolated override var defaultAccessibilityTraits: UIAccessibilityTraits {
        let (isHeader, hasLinks) = markdownState.withLock { ($0.accessibility.isHeader, !$0.links.isEmpty) }
        return super.defaultAccessibilityTraits
            .union(isHeader ? .header : [])
            .union(hasLinks ? .link : [])
    }

    @MainActor override func didLoad() {
        super.didLoad()
        if synchronousDisplayPending.load(ordering: .acquiring) {
            displaysAsynchronously = false
        }
        let (isHeader, hasLinks) = markdownState.withLock { ($0.accessibility.isHeader, !$0.links.isEmpty) }
        if hasLinks {
            applyLinkActions()
        } else if isHeader {
            accessibilityTraits = defaultAccessibilityTraits
        }
    }

    @MainActor private func applyLinkActions() {
        let links = links
        guard !links.isEmpty || accessibilityCustomActions != nil else { return }
        accessibilityCustomActions = links.isEmpty ? nil : links.map { link in
            let (environment, url) = (environment, link.url)
            return UIAccessibilityCustomAction(name: link.label) { _ in environment.activate(url: url); return true }
        }
        accessibilityTraits = defaultAccessibilityTraits
    }

    nonisolated static func readableText(_ text: AttributedText) -> String {
        cleanPlainText(text, range: nil, lineSeparator: " ")
    }

    nonisolated static func cleanPlainText(
        _ text: AttributedText,
        range: NSRange?,
        lineSeparator: UnicodeScalar
    ) -> String {
        let string = text.attributedString
        let range = range ?? NSRange(location: 0, length: string.length)
        guard range.length > 0 else { return "" }
        let plain = string.plainText(range: range) ?? (string.string as NSString).substring(with: range)
        guard plain.unicodeScalars.contains(where: { $0 == "\u{2028}" || $0 == "\u{200A}" || $0 == "\u{FFFC}" }) else {
            return plain
        }
        var cleaned = String.UnicodeScalarView()
        cleaned.reserveCapacity(plain.unicodeScalars.count)
        for scalar in plain.unicodeScalars {
            switch scalar {
            case "\u{2028}": cleaned.append(lineSeparator)
            case "\u{200A}", "\u{FFFC}": continue
            default: cleaned.append(scalar)
            }
        }
        return String(cleaned)
    }
}
