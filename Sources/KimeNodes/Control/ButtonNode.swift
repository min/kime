import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

/// A control node with a title, an image and a background image per control state. Never layer-backed.
open class ButtonNode: ControlNode {
    public enum ImageAlignment: Sendable, Hashable {
        case beginning
        case end
    }

    // MARK: - Stored state

    struct State: Sendable {
        var titles: [UInt: AttributedText] = [:]
        var images: [UInt: UIImage] = [:]
        var backgroundImages: [UInt: UIImage] = [:]
        var titleNode: TextNode?
        var imageNode: ImageNode?
        var backgroundImageNode: ImageNode?
        var contentSpacing: CGFloat = 8
        var contentEdgeInsets: UIEdgeInsets = .zero
        var laysOutHorizontally = true
        var contentHorizontalAlignment: StackHorizontalAlignment = .middle
        var contentVerticalAlignment: StackVerticalAlignment = .center
        var imageAlignment: ButtonNode.ImageAlignment = .beginning
    }

    nonisolated let buttonStorage = Mutex(State())

    nonisolated private func lazySubnode<N: Node>(
        _ keyPath: WritableKeyPath<State, N?>,
        make: () -> N
    ) -> N {
        if let existing = buttonStorage.withLock({ $0[keyPath: keyPath] }) {
            return existing
        }
        let created = make()
        return buttonStorage.withLock { state in
            if let existing = state[keyPath: keyPath] {
                return existing
            }
            state[keyPath: keyPath] = created
            return created
        }
    }

    nonisolated public var titleNode: TextNode {
        lazySubnode(\.titleNode) {
            let node = TextNode()
            #if os(tvOS)
                node.isLayerBacked = false
            #else
                node.isLayerBacked = true
            #endif
            node.style.flexShrink = 1
            node.textColorFollowsTintColor = true
            node.displaysAsynchronously = displaysAsynchronously
            return node
        }
    }

    nonisolated public var imageNode: ImageNode {
        lazySubnode(\.imageNode) {
            let node = ImageNode()
            node.isLayerBacked = true
            node.displaysAsynchronously = displaysAsynchronously
            return node
        }
    }

    nonisolated public var backgroundImageNode: ImageNode {
        lazySubnode(\.backgroundImageNode) {
            let node = ImageNode()
            node.isLayerBacked = true
            node.contentMode = .scaleToFill
            node.displaysAsynchronously = displaysAsynchronously
            return node
        }
    }

    // MARK: - Initialisation

    nonisolated public override init() {
        super.init()
        managesSubnodes = true
        accessibilityTraits = defaultAccessibilityTraits
    }

    // MARK: - Layout options

    nonisolated public var contentSpacing: CGFloat {
        get { buttonStorage.withLock { $0.contentSpacing } }
        set {
            if compareAssign(\.contentSpacing, newValue) {
                setNeedsLayout()
            }
        }
    }

    nonisolated public var laysOutHorizontally: Bool {
        get { buttonStorage.withLock { $0.laysOutHorizontally } }
        set {
            if compareAssign(\.laysOutHorizontally, newValue) {
                setNeedsLayout()
            }
        }
    }

    nonisolated public var contentHorizontalAlignment: StackHorizontalAlignment {
        get { buttonStorage.withLock { $0.contentHorizontalAlignment } }
        set { buttonStorage.withLock { $0.contentHorizontalAlignment = newValue } }
    }

    nonisolated public var contentVerticalAlignment: StackVerticalAlignment {
        get { buttonStorage.withLock { $0.contentVerticalAlignment } }
        set { buttonStorage.withLock { $0.contentVerticalAlignment = newValue } }
    }

    nonisolated public var contentEdgeInsets: UIEdgeInsets {
        get { buttonStorage.withLock { $0.contentEdgeInsets } }
        set { buttonStorage.withLock { $0.contentEdgeInsets = newValue } }
    }

    nonisolated public var imageAlignment: ButtonNode.ImageAlignment {
        get { buttonStorage.withLock { $0.imageAlignment } }
        set { buttonStorage.withLock { $0.imageAlignment = newValue } }
    }

    // MARK: - Per-state content

    nonisolated public func attributedTitle(state: UIControl.State) -> AttributedText? {
        buttonStorage.withLock { $0.titles[Self.storageKey(for: state) ?? 0] }
    }

    nonisolated public func set(attributedTitle: AttributedText?, state: UIControl.State) {
        if let key = Self.storageKey(for: state) {
            buttonStorage.withLock { $0.titles[key] = attributedTitle }
        }
        updateTitle()
    }

    nonisolated public func set(
        title: String,
        font: UIFont? = nil,
        color: UIColor? = nil,
        state: UIControl.State
    ) {
        var attributes: [NSAttributedString.Key: Any] = [.font: font ?? UIFont.systemFont(ofSize: Self.buttonFontSize)]
        if let color {
            attributes[.foregroundColor] = color
        }
        set(attributedTitle: AttributedText(string: title, attributes: attributes), state: state)
    }

    nonisolated public func image(state: UIControl.State) -> UIImage? {
        buttonStorage.withLock { $0.images[Self.storageKey(for: state) ?? 0] }
    }

    nonisolated public func set(image: UIImage?, state: UIControl.State) {
        if let key = Self.storageKey(for: state) {
            buttonStorage.withLock { $0.images[key] = image }
        }
        updateImageNode(\.images, node: \.imageNode) { imageNode }
    }

    nonisolated public func backgroundImage(state: UIControl.State) -> UIImage? {
        buttonStorage.withLock { $0.backgroundImages[Self.storageKey(for: state) ?? 0] }
    }

    nonisolated public func set(backgroundImage: UIImage?, state: UIControl.State) {
        if let key = Self.storageKey(for: state) {
            buttonStorage.withLock { $0.backgroundImages[key] = backgroundImage }
        }
        updateImageNode(\.backgroundImages, node: \.backgroundImageNode) { backgroundImageNode }
    }

    // MARK: - Overrides

    nonisolated open override var isEnabled: Bool {
        get { super.isEnabled }
        set {
            guard super.isEnabled != newValue else { return }
            super.isEnabled = newValue
            accessibilityTraits = defaultAccessibilityTraits
            updateButtonContent()
        }
    }

    nonisolated open override var isHighlighted: Bool {
        get { super.isHighlighted }
        set {
            guard super.isHighlighted != newValue else { return }
            super.isHighlighted = newValue
            updateButtonContent()
        }
    }

    nonisolated open override var isSelected: Bool {
        get { super.isSelected }
        set {
            guard super.isSelected != newValue else { return }
            super.isSelected = newValue
            updateButtonContent()
        }
    }

    nonisolated open override var isLayerBacked: Bool {
        get { super.isLayerBacked }
        set {
            assert(!newValue, "ButtonNode must not be layer backed!")
            super.isLayerBacked = newValue
        }
    }

    nonisolated open override var displaysAsynchronously: Bool {
        get { super.displaysAsynchronously }
        set {
            super.displaysAsynchronously = newValue
            let (bg, img, title) = buttonStorage.withLock { ($0.backgroundImageNode, $0.imageNode, $0.titleNode) }
            bg?.displaysAsynchronously = newValue
            img?.displaysAsynchronously = newValue
            title?.displaysAsynchronously = newValue
        }
    }

    @MainActor open override func tintColorDidChange() {
        super.tintColorDidChange()
        let tintColor = tintColor
        let (img, title) = buttonStorage.withLock { ($0.imageNode, $0.titleNode) }
        if let img, img.tintColor != tintColor {
            img.tintColor = tintColor
        }
        if let title, title.tintColor != tintColor {
            title.tintColor = tintColor
        }
        if implementsDisplay {
            setNeedsDisplay()
        }
    }

    nonisolated open override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let options = buttonStorage.withLock { $0 }
        let stack = StackLayout(
            direction: options.laysOutHorizontally ? .horizontal : .vertical,
            spacing: options.contentSpacing
        )
        stack.horizontalAlignment = options.contentHorizontalAlignment
        stack.verticalAlignment = options.contentVerticalAlignment

        var children: [any LayoutElement] = []
        if let img = options.imageNode, img.image != nil {
            children.append(img)
        }
        if let title = options.titleNode, (title.attributedText?.length ?? 0) > 0 {
            if options.imageAlignment == .beginning {
                children.append(title)
            } else {
                children.insert(title, at: 0)
            }
        }
        stack.children = children

        var spec: any LayoutContainer = stack
        let insets = options.contentEdgeInsets
        if insets != .zero {
            spec = InsetLayout(
                insets: LayoutInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right),
                child: spec
            )
        }
        if let bg = options.backgroundImageNode, bg.image != nil {
            spec = BackgroundLayout(child: spec, background: bg)
        }
        return spec
    }

    @MainActor open override func layout() {
        super.layout()
        let (bg, img, title) = buttonStorage.withLock { ($0.backgroundImageNode, $0.imageNode, $0.titleNode) }
        bg?.isHidden = bg?.image == nil
        img?.isHidden = img?.image == nil
        title?.isHidden = (title?.attributedText?.length ?? 0) == 0
    }

    nonisolated open override var defaultAccessibilityLabel: String? {
        buttonStorage.withLock { $0.titleNode }?.defaultAccessibilityLabel
    }

    nonisolated open override var defaultAccessibilityTraits: UIAccessibilityTraits {
        isEnabled ? .button : [.button, .notEnabled]
    }

    // MARK: - Internal

    nonisolated func updateButtonContent() {
        updateImageNode(\.backgroundImages, node: \.backgroundImageNode) { backgroundImageNode }
        updateImageNode(\.images, node: \.imageNode) { imageNode }
        updateTitle()
    }

    nonisolated private func updateImageNode(
        _ imagesPath: KeyPath<State, [UInt: UIImage]>,
        node nodePath: KeyPath<State, ImageNode?>,
        create: () -> ImageNode
    ) {
        let (images, existing) = buttonStorage.withLock { ($0[keyPath: imagesPath], $0[keyPath: nodePath]) }
        let newImage = currentContent(images)
        if newImage == nil, existing == nil {
            return
        }
        let node = existing ?? create()
        guard newImage !== node.image else { return }
        node.image = newImage
        setNeedsLayout()
    }

    nonisolated private func updateTitle() {
        let (titles, existing) = buttonStorage.withLock { ($0.titles, $0.titleNode) }
        let newTitle = currentContent(titles)
        if (newTitle?.length ?? 0) == 0, existing == nil {
            return
        }
        let node = existing ?? titleNode
        let currentTitle = node.attributedText
        guard (currentTitle?.length ?? 0) > 0 || (newTitle?.length ?? 0) > 0, currentTitle != newTitle else { return }
        node.attributedText = newTitle
        accessibilityLabel = defaultAccessibilityLabel
        setNeedsLayout()
    }

    nonisolated private func currentContent<Value>(_ values: [UInt: Value]) -> Value? {
        let (enabled, highlighted, selected) = (isEnabled, isHighlighted, isSelected)
        if !enabled, let value = values[UIControl.State.disabled.rawValue] {
            return value
        }
        if highlighted, selected,
           let value = values[UIControl.State([.selected, .highlighted]).rawValue] {
            return value
        }
        if highlighted, let value = values[UIControl.State.highlighted.rawValue] {
            return value
        }
        if selected, let value = values[UIControl.State.selected.rawValue] {
            return value
        }
        return values[UIControl.State.normal.rawValue]
    }

    nonisolated private static func storageKey(for state: UIControl.State) -> UInt? {
        switch state {
        case .normal, .highlighted, .selected, [.selected, .highlighted], .disabled: state.rawValue
        default: nil
        }
    }

    nonisolated private func compareAssign<Value: Equatable>(
        _ keyPath: WritableKeyPath<State, Value>,
        _ value: Value
    ) -> Bool {
        buttonStorage.withLock { state in
            guard state[keyPath: keyPath] != value else { return false }
            state[keyPath: keyPath] = value
            return true
        }
    }

    nonisolated private static var buttonFontSize: CGFloat {
        #if os(iOS)
            UIFont.buttonFontSize
        #else
            18
        #endif
    }
}
