import KimeCore
import KimeDisplay
import KimeNodes
import Synchronization
import UIKit

final class MarkdownSelectionStorage: Sendable {
    struct Settings: Sendable {
        #if os(tvOS)
            var isSelectable = false
        #else
            var isSelectable = true
        #endif
        var onSelectionChange: (@MainActor @Sendable (MarkdownNode) -> Void)?
        var onCopy: (@MainActor @Sendable (String) -> Void)?
        var isConfigured = false
    }

    let settings = Mutex(Settings())
    let controller = MarkdownSelectionController()

    #if !os(tvOS)
        let inputView = Mutex<MarkdownTextInputView?>(nil)
    #endif

    init() {}
}

extension MarkdownNode: MarkdownSelectionHost {
    var selectionController: MarkdownSelectionController {
        let controller = selectionStorage.controller
        let configure = selectionStorage.settings.withLock { settings -> Bool in
            guard !settings.isConfigured else { return false }
            settings.isConfigured = true
            return true
        }
        if configure {
            controller.host = self
            controller.onSelectionChange = { [weak self] isUserInitiated in
                self?.selectionDidChange(isUserInitiated: isUserInitiated)
            }
            controller.onGeometryChange = { [weak self] in
                self?.selectionGeometryDidChange()
            }
        }
        return controller
    }

    func selectionBlocks() -> [MarkdownSelectionBlock] {
        blockNodes.map { MarkdownSelectionBlock(node: $0) }
    }

    func selectionGeometry(of node: Node) -> MarkdownSelectionGeometry? {
        MarkdownSelectionGeometry.of(node, in: self)
    }

    nonisolated func selectionContentDidChange() {
        guard selectionStorage.controller.isActive else { return }
        MainThread.perform { [weak self] in self?.selectionController.contentDidChange() }
    }

    @MainActor func selectionDidLoad() {
        #if !os(tvOS)
            updateSelectionInstallation()
        #endif
    }

    @MainActor func selectionDidLayout() {
        #if !os(tvOS)
            selectionStorage.inputView.withLock { $0 }?.hostDidLayout()
        #endif
        if selectionStorage.controller.isActive {
            selectionController.contentDidChange()
        }
    }

    @MainActor private func selectionDidChange(isUserInitiated: Bool) {
        if !isUserInitiated {
            selectionGeometryDidChange()
        }
        selectionStorage.settings.withLock { $0.onSelectionChange }?(self)
    }

    @MainActor private func selectionGeometryDidChange() {
        #if !os(tvOS)
            selectionStorage.inputView.withLock { $0 }?.refreshSelectionDisplay()
        #endif
    }
}

#if !os(tvOS)
    public extension MarkdownNode {
        /// Whether the reader can select and copy text across the document. Default `true`.
        nonisolated var isSelectable: Bool {
            get { selectionStorage.settings.withLock { $0.isSelectable } }
            set {
                let changed = selectionStorage.settings.withLock { settings -> Bool in
                    guard settings.isSelectable != newValue else { return false }
                    settings.isSelectable = newValue
                    return true
                }
                if changed {
                    MainThread.perform { [weak self] in self?.updateSelectionInstallation() }
                }
            }
        }

        /// Called on the main actor whenever the selection changes.
        nonisolated var onSelectionChange: (@MainActor @Sendable (MarkdownNode) -> Void)? {
            get { selectionStorage.settings.withLock { $0.onSelectionChange } }
            set { selectionStorage.settings.withLock { $0.onSelectionChange = newValue } }
        }

        /// The document's selectable text in reading order (UTF-16 offsets for `selectedRange`).
        @MainActor var selectableText: String {
            selectionController.index.string
        }

        /// The selected range of `selectableText` (UTF-16 offsets), or `nil` when empty.
        @MainActor var selectedRange: Range<Int>? {
            get {
                guard let range = selectionController.selectedRange, range.length > 0 else { return nil }
                return range.location..<NSMaxRange(range)
            }
            set {
                let range = newValue.map { NSRange(location: $0.lowerBound, length: $0.count) }
                if let inputView = selectionStorage.inputView.withLock({ $0 }) {
                    inputView.select(range)
                } else {
                    selectionController.select(range)
                }
            }
        }

        /// The selected text as copied.
        @MainActor var selectedText: String? {
            selectionController.selectedText
        }

        /// The selection as Markdown, using `source` or the node's own parsed source.
        @MainActor func selectedMarkdown(source: String? = nil) -> String? {
            let source = source ?? state.withLock { $0.stream.document == $0.document ? $0.stream.source : nil }
            return selectionController.selectedMarkdown(source: source)
        }

        /// Selects the whole document.
        @MainActor func selectAll() {
            selectedRange = 0..<selectionController.index.length
        }

        /// Clears the selection.
        @MainActor func clearSelection() {
            selectedRange = nil
        }
    }

    extension MarkdownNode {
        @MainActor func updateSelectionInstallation() {
            guard isLoaded else { return }
            let existing = selectionStorage.inputView.withLock { $0 }
            if selectionStorage.settings.withLock({ $0.isSelectable }) {
                let inputView = existing ?? makeSelectionInputView()
                selectionStorage.inputView.withLock { $0 = inputView }
                inputView.install(in: view)
            } else {
                existing?.uninstall()
                selectionStorage.inputView.withLock { $0 = nil }
                selectionController.select(nil)
            }
        }

        @MainActor private func makeSelectionInputView() -> MarkdownTextInputView {
            let inputView = MarkdownTextInputView(controller: selectionController)
            let environment = environment
            let storage = selectionStorage
            inputView.onCopy = { [weak environment, weak storage] text in
                if environment?.copiesToPasteboard.load(ordering: .relaxed) ?? false {
                    UIPasteboard.general.string = text
                }
                storage?.settings.withLock { $0.onCopy }?(text)
            }
            inputView.shouldBeginInteraction = { [weak self] point in
                self?.selectionAllowsGesture(at: point) ?? false
            }
            return inputView
        }

        @MainActor func selectionAllowsGesture(at point: CGPoint) -> Bool {
            let hostView = view
            var current = hostView.hitTest(point, with: nil)
            while let hit = current, hit !== hostView {
                guard !(hit is UIControl) else { return false }
                if let textNode = hit.node as? TextNode {
                    guard !Self.isLink(at: hostView.convert(point, to: hit), in: textNode) else { return false }
                } else if let node = hit.node, node is ControlNode, node.isUserInteractionEnabled {
                    return false
                }
                current = hit.superview
            }
            return true
        }

        @MainActor static func isLink(at point: CGPoint, in textNode: TextNode) -> Bool {
            guard let layout = textNode.displayedTextLayout(),
                  let line = layout.lines.first(where: { $0.bounds.insetBy(dx: -2, dy: -2).contains(point) }),
                  let position = layout.closestPosition(point: point) else { return false }
            let string = layout.text.attributedString
            let names = textNode.linkAttributeNames
            return [position.offset, position.offset - 1].contains { offset in
                offset >= line.range.location && offset < NSMaxRange(line.range) && offset < string.length
                    && names.contains { string.attribute($0, at: offset, effectiveRange: nil) != nil }
            }
        }
    }
#endif
