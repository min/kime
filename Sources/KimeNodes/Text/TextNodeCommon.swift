import KimeCore
import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

public extension TextNode {
    /// How a text node highlights a touched link.
    enum HighlightStyle: Sendable, Hashable {
        /// Highlight for text on a light background.
        case light
        /// Highlight for text on a dark background.
        case dark
    }
}

/// A link found at a point of a text node. Not `Sendable`: the value is whatever the attributed string holds.
public struct TextLinkHit {
    /// The link attribute's name (one of `linkAttributeNames`).
    public let attributeName: NSAttributedString.Key
    /// The attribute's value.
    public let value: Any
    /// The effective range of the attribute.
    public let range: NSRange

    public init(attributeName: NSAttributedString.Key, value: Any, range: NSRange) {
        self.attributeName = attributeName
        self.value = value
        self.range = range
    }
}

/// The interface both text nodes share. Everything here is callable from any task unless marked `@MainActor`.
public protocol TextDisplaying: ControlNode {
    /// The styled text. Nil shows nothing.
    nonisolated var attributedText: AttributedText? { get set }
    /// The text used when truncating. Default: a localized ellipsis.
    nonisolated var truncationAttributedText: AttributedText? { get set }
    /// A second string appended after the truncation text; highlighted on touch.
    nonisolated var additionalTruncationMessage: AttributedText? { get set }
    /// How the text is truncated. Default `.byWordWrapping`.
    nonisolated var truncationMode: NSLineBreakMode { get set }
    /// Whether the text was truncated by the last measurement.
    nonisolated var isTruncated: Bool { get }
    /// Maximum lines before truncation; 0 = no limit.
    nonisolated var lineLimit: Int { get set }
    /// The number of lines of the last measurement.
    nonisolated var lineCount: Int { get }
    /// Areas text flows around.
    nonisolated var exclusionPaths: [TextPath] { get set }
    /// Insets of the text inside the node.
    nonisolated var textContainerInset: UIEdgeInsets { get set }
    /// Descending scale factors tried to make the text fit (not containing 1).
    nonisolated var pointSizeScaleFactors: [CGFloat] { get set }
    /// The colour of the placeholder drawn while the text displays.
    nonisolated var placeholderColor: UIColor? { get set }
    /// Insets of each placeholder line.
    nonisolated var placeholderInsets: UIEdgeInsets { get set }
    /// Padding the composited shadow needs on each side (each inset ≤ 0).
    nonisolated var shadowPadding: UIEdgeInsets { get }
    /// Rects bounding the characters in `range`, in the node's coordinates.
    nonisolated func rects(range: NSRange) -> [CGRect]
    /// Rects used to highlight `range`.
    nonisolated func highlightRects(range: NSRange) -> [CGRect]
    /// A bounding rect of `range` (line height, no cap-height adjustment).
    nonisolated func frame(range: NSRange) -> CGRect
    /// The empty space after the last character.
    nonisolated func trailingRect() -> CGRect
    /// Attribute names treated as links. Default `[.link]`.
    nonisolated var linkAttributeNames: [NSAttributedString.Key] { get set }
    /// The link at `point` (node coordinates), if any.
    nonisolated func linkAttribute(point: CGPoint) -> TextLinkHit?
    /// The highlight style for touched links.
    nonisolated var highlightStyle: TextNode.HighlightStyle { get set }
    /// The highlighted range; changes are not animated.
    nonisolated var highlightRange: NSRange { get set }
    /// Sets the highlighted range, optionally fading.
    nonisolated func set(highlightRange: NSRange, animated: Bool)
    /// Called on main when a link is tapped.
    nonisolated var onLinkTap: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Void)? { get set }
    /// Called on main when a link is long-pressed.
    nonisolated var onLinkLongPress: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Void)? { get set }
    /// Called on main when the truncation token is tapped.
    nonisolated var onTruncationTap: (@MainActor @Sendable () -> Void)? { get set }
    /// Returns whether an attribute should be treated as a highlightable link. Default true.
    nonisolated var shouldHighlightLink: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Bool)? { get set }
    /// Returns whether an attribute is a long-press target. Default false.
    nonisolated var shouldLongPressLink: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Bool)? { get set }
    /// Whether a recognized long press cancels touches. Default false.
    nonisolated var longPressCancelsTouches: Bool { get set }
    /// Whether touches outside links pass through. Default false.
    nonisolated var passesThroughNonLinkTouches: Bool { get set }
    /// Whether truncation-token taps are handled even with `passesThroughNonLinkTouches`. Default false.
    nonisolated var alwaysHandleTruncationTokenTap: Bool { get set }
    /// Whether text without a foreground colour uses the tint colour. Default false.
    nonisolated var textColorFollowsTintColor: Bool { get set }
}

/// Lets a text node place a highlight overlay in its backing layer.
extension NodeLayer: HighlightOverlayHost {}

/// Values shared by both text nodes.
enum TextNodeConstants {
    static let highlightFadeOutDuration: TimeInterval = 0.15
    static let highlightFadeInDuration: TimeInterval = 0.1
    static let highlightLightOpacity: CGFloat = 0.11
    static let highlightDarkOpacity: CGFloat = 0.22
    static let truncationTokenAttributeName = NSAttributedString.Key("ASTextNodeTruncationAttribute")
    static let defaultTruncationText = AttributedText(string: NSLocalizedString(
        "\u{2026}",
        comment: "Default truncation string"
    ))

    static func highlightColor(for style: TextNode.HighlightStyle) -> CGColor {
        CGColor(gray: style == .light ? 0 : 1, alpha: 1)
    }

    static func highlightOpacity(for style: TextNode.HighlightStyle) -> CGFloat {
        style == .light ? highlightLightOpacity : highlightDarkOpacity
    }

    /// Search offsets around a touch for the CoreText node: centre, sides, top/bottom, corners of a 44×44 square.
    static let linkSearchOffsets: [CGSize] = [
        CGSize(width: 0, height: 0),
        CGSize(width: -22, height: 0), CGSize(width: 22, height: 0),
        CGSize(width: 0, height: -22), CGSize(width: 0, height: 22),
        CGSize(width: -22, height: -22), CGSize(width: -22, height: 22),
        CGSize(width: 22, height: -22), CGSize(width: 22, height: 22),
    ]
}

// MARK: - Shared text node state and interaction

/// The accessibility update a text change still owes the node.
struct DeferredTextAccessibility: Sendable {
    var element = false
    var isPending: Bool {
        element
    }
}

/// Lock-guarded state shared by `TextNode` and `TextKitNode`.
struct TextCommonState: Sendable {
    var attributedText: AttributedText?
    var truncationAttributedText: AttributedText?
    var additionalTruncationMessage: AttributedText?
    var truncationMode: NSLineBreakMode = .byWordWrapping
    var pointSizeScaleFactors: [CGFloat] = []
    var linkAttributeNames: [NSAttributedString.Key] = [.link]
    var highlightStyle: TextNode.HighlightStyle = .light
    var highlightRange = NSRange(location: 0, length: 0)
    var onLinkTap: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Void)?
    var onLinkLongPress: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Void)?
    var onTruncationTap: (@MainActor @Sendable () -> Void)?
    var shouldHighlightLink: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Bool)?
    var shouldLongPressLink: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Bool)?
    var longPressCancelsTouches = false
    var passesThroughNonLinkTouches = false
    var alwaysHandleTruncationTokenTap = false
    var textColorFollowsTintColor = false
    var placeholderColor: UIColor? = defaultPlaceholderColor
    var placeholderInsets: UIEdgeInsets = .init(top: 1, left: 0, bottom: 1, right: 0)
    var shadowColor: CGColor?
    var shadowOffset: CGSize = .zero
    var shadowOpacity: CGFloat = 0
    var shadowRadius: CGFloat = 0
    var deferredAccessibility = DeferredTextAccessibility()
}

/// Main-actor highlight and long-press state shared by `TextNode` and `TextKitNode`.
@MainActor struct TextInteractionState {
    var activeHighlightLayer: HighlightOverlayLayer?
    var longPressRecognizer: UILongPressGestureRecognizer?
    var longPressTarget: TextNodeLongPressTarget?
    var pendingLinkTap: TextLinkHit?
    var pendingTruncationTap = false

    nonisolated init() {}
}

/// Shared implementation backend for `TextNode` and `TextKitNode`.
protocol TextNodeBacking: TextDisplaying {
    @MainActor var interaction: TextInteractionState { get set }
    nonisolated func withCommonState<R: Sendable>(_ body: (inout TextCommonState) -> R) -> R
    nonisolated func invalidateTruncationText()
    nonisolated func currentVisibleRange() -> NSRange
    @MainActor func highlightableLink(at point: CGPoint) -> (inAdditionalTruncationMessage: Bool, link: TextLinkHit?)
    @MainActor func highlightOverlayRects(for range: NSRange) -> [CGRect]
}

extension TextNodeBacking {
    nonisolated func readCommon<V: Sendable>(_ keyPath: KeyPath<TextCommonState, V>) -> V {
        withCommonState { $0[keyPath: keyPath] }
    }

    nonisolated func writeCommon<V: Sendable>(_ keyPath: WritableKeyPath<TextCommonState, V>, _ value: V) {
        withCommonState { $0[keyPath: keyPath] = value }
    }

    nonisolated func setCommon<V: Equatable & Sendable>(
        _ keyPath: WritableKeyPath<TextCommonState, V>,
        _ value: V
    ) -> Bool {
        withCommonState { state in
            guard state[keyPath: keyPath] != value else { return false }
            state[keyPath: keyPath] = value
            return true
        }
    }

    nonisolated func setCommonAndRedisplay<V: Equatable & Sendable>(
        _ keyPath: WritableKeyPath<TextCommonState, V>,
        _ value: V
    ) {
        if setCommon(keyPath, value) {
            setNeedsDisplay()
        }
    }

    nonisolated func setCommonTruncation(
        _ keyPath: WritableKeyPath<TextCommonState, AttributedText?>,
        _ value: AttributedText?
    ) {
        if setCommon(keyPath, value) {
            invalidateTruncationText()
        }
    }

    nonisolated func setCommonPlaceholderColor(_ newValue: UIColor?) {
        if setCommon(\.placeholderColor, newValue) {
            placeholderEnabled = (newValue?.cgColor.alpha ?? 0) > 0
        }
    }

    nonisolated func configureTextNodeDefaults(disableUserInteraction: Bool = false) {
        withLock {
            if disableUserInteraction {
                isUserInteractionEnabled = false
            }
            needsDisplayOnBoundsChange = true
            isOpaque = false
            backgroundColor = .clear
            isAccessibilityElement = true
            accessibilityTraits = defaultAccessibilityTraits
        }
    }

    nonisolated func finishAttributedTextChange(oldLength: Int, newText: AttributedText) {
        let length = newText.length
        if length > 0 {
            let metrics = TextNodeSupport.baselineMetrics(of: newText)
            style.ascender = metrics.ascender
            style.descender = metrics.descender
        }
        // `setNeedsLayout()` defers invalidation for a loaded node set off main, so invalidate here.
        invalidateLayout()
        setNeedsLayout()
        setNeedsDisplay()
        updateAccessibilityAfterTextChange(oldLength: oldLength, newLength: length)
    }

    nonisolated var commonSupportsLayerBacking: Bool {
        let (text, names) = withCommonState { ($0.attributedText, $0.linkAttributeNames) }
        return !TextNodeSupport.containsLink(text, linkAttributeNames: names)
    }

    nonisolated func scheduleHighlightRange(_ highlightRange: NSRange, animated: Bool) {
        if MainThread.isCurrent {
            MainActor.assumeIsolated {
                applyHighlight(range: highlightRange, attributeName: nil, value: nil, animated: animated)
            }
        } else {
            MainThread.perform {
                self.applyHighlight(range: highlightRange, attributeName: nil, value: nil, animated: animated)
            }
        }
    }

    // MARK: Deferred accessibility

    nonisolated func updateAccessibilityAfterTextChange(oldLength: Int, newLength: Int) {
        let updatesElement = oldLength == 0 || newLength == 0
        let needsMainFlush = withLock { () -> Bool in
            useDefaultAccessibilityLabel()
            guard updatesElement else { return false }
            let wasPending = withCommonState { state -> Bool in
                let wasPending = state.deferredAccessibility.isPending
                state.deferredAccessibility.element = true
                return wasPending
            }
            if MainThread.isCurrent {
                flushDeferredTextAccessibility()
                return false
            }
            return isLoaded && !wasPending
        }
        if needsMainFlush {
            MainThread.perform { self.flushDeferredTextAccessibility() }
        }
    }

    nonisolated func flushDeferredTextAccessibility() {
        withLock {
            guard MainThread.isCurrent || !isLoaded else { return }
            let deferred = withCommonState { state -> DeferredTextAccessibility in
                let taken = state.deferredAccessibility
                state.deferredAccessibility = DeferredTextAccessibility()
                return taken
            }
            if deferred.element {
                isAccessibilityElement = (attributedText?.length ?? 0) != 0
            }
        }
    }

    nonisolated func applyDeferredAccessibilityBeforeLoad() {
        guard withCommonState({ $0.deferredAccessibility.isPending }) else { return }
        withLock {
            guard !isLoaded else { return }
            flushDeferredTextAccessibility()
        }
    }

    nonisolated func dropDeferredAccessibilityElement() {
        withCommonState { $0.deferredAccessibility.element = false }
    }

    // MARK: Interaction & highlighting (main actor)

    @MainActor var hasLinkHandlers: Bool {
        withCommonState {
            $0.onLinkTap != nil || $0.onLinkLongPress != nil || $0.shouldLongPressLink != nil
        }
    }

    @MainActor var hasPendingLinkTap: Bool {
        interaction.pendingLinkTap != nil && !interaction.pendingTruncationTap && hasLinkHandlers
    }

    @MainActor func installLongPressRecognizerIfNeeded() {
        guard !isLayerBacked, interaction.longPressRecognizer == nil,
              withCommonState({ $0.onLinkLongPress != nil || $0.shouldLongPressLink != nil }) else { return }
        let target = TextNodeLongPressTarget(
            handler: { [weak self] recognizer in self?.handleLongPress(recognizer) },
            shouldBegin: { [weak self] recognizer in
                self?.gestureRecognizerShouldBegin(gestureRecognizer: recognizer) ?? false
            }
        )
        let recognizer = UILongPressGestureRecognizer(
            target: target,
            action: #selector(TextNodeLongPressTarget.handleLongPress(_:))
        )
        recognizer.cancelsTouchesInView = longPressCancelsTouches
        recognizer.delegate = target
        interaction.longPressTarget = target
        interaction.longPressRecognizer = recognizer
        view.addGestureRecognizer(recognizer)
    }

    nonisolated func scheduleLongPressRecognizerInstallIfLoaded() {
        guard isLoaded else { return }
        if MainThread.isCurrent {
            MainActor.assumeIsolated { installLongPressRecognizerIfNeeded() }
        } else {
            MainThread.perform { self.installLongPressRecognizerIfNeeded() }
        }
    }

    @MainActor func commonPoint(inside point: CGPoint) -> Bool? {
        let (passthrough, alwaysHandleTruncation) = withCommonState {
            ($0.passesThroughNonLinkTouches, $0.alwaysHandleTruncationTokenTap)
        }
        guard passthrough else { return nil }
        if alwaysHandleTruncation {
            return true
        }
        guard let link = highlightableLink(at: point).link else { return false }
        return link.range.length > 0
    }

    @MainActor func commonTouchesBegan(_ touches: Set<UITouch>) {
        guard let touch = touches.first else { return }
        let (inAdditionalTruncationMessage, link) = highlightableLink(at: touch.location(in: view))
        if inAdditionalTruncationMessage {
            let (truncation, message) = withCommonState { ($0.truncationAttributedText, $0.additionalTruncationMessage)
            }
            let range = TextNodeSupport.additionalTruncationMessageRange(
                visibleRange: currentVisibleRange(),
                truncation: truncation,
                additionalMessage: message
            ) ?? NSRange(location: NSNotFound, length: 0)
            applyHighlight(
                range: range,
                attributeName: TextNodeConstants.truncationTokenAttributeName,
                value: nil,
                animated: true
            )
        } else if let link, link.range.length > 0 {
            applyHighlight(range: link.range, attributeName: link.attributeName, value: link.value, animated: true)
        }
    }

    @MainActor func commonTouchesMoved(_ touches: Set<UITouch>) {
        guard let touch = touches.first else { return }
        let location = touch.location(in: view)
        // On 3D Touch devices this fires for force changes too.
        guard touch.previousLocation(in: view) != location else { return }
        let currentRange = highlightRange
        if currentRange.length > 0 {
            let range = highlightableLink(at: location).link?.range ?? NSRange(location: 0, length: 0)
            if range != currentRange {
                clearHighlightIfNecessary()
            }
        }
    }

    @MainActor func commonTouchesEnded(_ touches: Set<UITouch>) {
        let (onLinkTap, onTruncationTap) = withCommonState { ($0.onLinkTap, $0.onTruncationTap) }
        if hasPendingLinkTap, let link = interaction.pendingLinkTap, let onLinkTap, let touch = touches.first {
            onLinkTap(
                TextLinkHit(attributeName: link.attributeName, value: link.value, range: highlightRange),
                touch.location(in: view)
            )
        }
        if interaction.pendingTruncationTap {
            onTruncationTap?()
        }
        clearHighlightIfNecessary()
    }

    @MainActor func commonGestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool? {
        if let longPressRecognizer = interaction.longPressRecognizer, gestureRecognizer === longPressRecognizer {
            if interaction.pendingTruncationTap {
                return false
            }
            if let link = interaction.pendingLinkTap, let shouldLongPressLink {
                return shouldLongPressLink(link, gestureRecognizer.location(in: view))
            }
            return interaction.pendingLinkTap != nil && onLinkLongPress != nil
        }
        if hasPendingLinkTap || interaction.pendingTruncationTap,
           gestureRecognizer is UITapGestureRecognizer,
           threadSafeBounds.contains(gestureRecognizer.location(in: view)) {
            return false
        }
        return nil
    }

    @MainActor func applyHighlight(
        range: NSRange,
        attributeName: NSAttributedString.Key?,
        value: Any?,
        animated: Bool
    ) {
        interaction.pendingTruncationTap = attributeName == TextNodeConstants.truncationTokenAttributeName
        interaction.pendingLinkTap = if let attributeName, let value {
            TextLinkHit(attributeName: attributeName, value: value, range: range)
        } else {
            nil
        }

        let (changed, style) = withCommonState { state -> (Bool, TextNode.HighlightStyle) in
            let old = state.highlightRange
            guard range != old, range.length != 0 || old.length != 0 else { return (false, state.highlightStyle) }
            state.highlightRange = range
            return (true, state.highlightStyle)
        }
        guard changed else { return }

        if let activeHighlightLayer = interaction.activeHighlightLayer {
            interaction.activeHighlightLayer = nil
            TextNodeHighlighting.remove(activeHighlightLayer, animated: animated)
        }
        guard range.length != 0, isLoaded,
              let target = TextNodeHighlighting.hostLayer(startingAt: layer) else { return }
        interaction.activeHighlightLayer = TextNodeHighlighting.addOverlay(
            rects: highlightOverlayRects(for: range),
            from: layer,
            to: target,
            style: style,
            animated: animated
        )
    }

    @MainActor func clearHighlightIfNecessary() {
        if hasPendingLinkTap || interaction.pendingTruncationTap {
            applyHighlight(range: NSRange(location: 0, length: 0), attributeName: nil, value: nil, animated: true)
        }
    }

    @MainActor func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, hasPendingLinkTap, let link = interaction.pendingLinkTap,
              let onLinkLongPress else { return }
        onLinkLongPress(
            TextLinkHit(attributeName: link.attributeName, value: link.value, range: highlightRange),
            recognizer.location(in: view)
        )
    }

    @MainActor func setNeedsDisplayOnTintedTextColor() {
        if textColorFollowsTintColor {
            setNeedsDisplay()
        }
    }
}

// MARK: - Shared text helpers

/// Text computations both nodes share.
enum TextNodeSupport {
    private static let fontKey = CoreTextBox<CFString>.attributeKey(.font)
    private static let paragraphStyleKey = CoreTextBox<CFString>.attributeKey(.paragraphStyle)

    private static func lineAscender(font: UIFont?, paragraphStyle: NSParagraphStyle?) -> CGFloat {
        guard let paragraphStyle else { return font?.ascender ?? 0 }
        var lineHeight = max(font?.lineHeight ?? 0, paragraphStyle.minimumLineHeight)
        if paragraphStyle.maximumLineHeight > 0 {
            lineHeight = min(lineHeight, paragraphStyle.maximumLineHeight)
        }
        return lineHeight + (font?.descender ?? 0)
    }

    /// The ascender of the first character, including the line height of its paragraph style.
    static func ascender(of text: AttributedText) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let string = text.attributedString as CFAttributedString
        let font = CFAttributedStringGetAttribute(string, 0, fontKey.value, nil) as? UIFont
        let paragraphStyle = CFAttributedStringGetAttribute(
            string,
            0,
            paragraphStyleKey.value,
            nil
        ) as? NSParagraphStyle
        return lineAscender(font: font, paragraphStyle: paragraphStyle)
    }

    /// `ascender(of:)` and `descender(of:)` together, looking up the font once when one run covers the string.
    static func baselineMetrics(of text: AttributedText) -> (ascender: CGFloat, descender: CGFloat) {
        let length = text.length
        guard length > 0 else { return (0, 0) }
        let string = text.attributedString as CFAttributedString
        var fontRange = CFRange()
        let font = CFAttributedStringGetAttribute(string, 0, fontKey.value, &fontRange) as? UIFont
        let lastFont = fontRange.location + fontRange.length >= length
            ? font
            : CFAttributedStringGetAttribute(string, length - 1, fontKey.value, nil) as? UIFont
        let paragraphStyle = CFAttributedStringGetAttribute(
            string,
            0,
            paragraphStyleKey.value,
            nil
        ) as? NSParagraphStyle
        return (lineAscender(font: font, paragraphStyle: paragraphStyle), lastFont?.descender ?? 0)
    }

    /// The descender of the last character's font (0 without a font).
    static func descender(of text: AttributedText) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let font = CFAttributedStringGetAttribute(
            text.attributedString as CFAttributedString,
            text.length - 1,
            fontKey.value,
            nil
        ) as? UIFont
        return font?.descender ?? 0
    }

    /// Whether `text` contains a right-to-left script character or RTL mark.
    static func containsRightToLeftCharacters(_ text: AttributedText) -> Bool {
        let string = CFAttributedStringGetString(text.attributedString as CFAttributedString)
        let length = CFStringGetLength(string)
        let chunk = 256
        return withUnsafeTemporaryAllocation(of: UniChar.self, capacity: chunk) { buffer in
            var location = 0
            while location < length {
                let count = min(chunk, length - location)
                CFStringGetCharacters(string, CFRange(location: location, length: count), buffer.baseAddress!)
                for i in 0..<count {
                    let c = buffer[i]
                    guard c >= 0x0590 else { continue }
                    switch c {
                    case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x200F, 0x202B, 0x202E, 0x2067,
                         0xD802...0xD803, 0xD83A...0xD83B:
                        return true
                    default:
                        continue
                    }
                }
                location += count
            }
            return false
        }
    }

    private struct ComposedTruncationKey: Hashable, Sendable {
        var truncation: AttributedText?
        var additionalMessage: AttributedText?
        var cleansingCoreText: Bool
        var endAttributes: CoreTextBox<CFDictionary>?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.cleansingCoreText == rhs.cleansingCoreText && lhs.truncation == rhs.truncation
                && lhs.additionalMessage == rhs.additionalMessage
                && sameAttributes(lhs.endAttributes?.value, rhs.endAttributes?.value)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(cleansingCoreText)
            hasher.combine(truncation)
            hasher.combine(additionalMessage)
            guard let attributes = endAttributes?.value else { return }
            let count = CFDictionaryGetCount(attributes)
            var combined = UInt(bitPattern: count)
            withUnsafeTemporaryAllocation(of: UnsafeRawPointer?.self, capacity: max(count, 1)) { values in
                CFDictionaryGetKeysAndValues(attributes, nil, values.baseAddress!)
                for value in values.prefix(count) {
                    combined &+= CFHash(Unmanaged<AnyObject>.fromOpaque(value!).takeUnretainedValue())
                }
            }
            hasher.combine(combined)
        }
    }

    private static let composedTruncationMemo = Mutex<[ComposedTruncationKey: AttributedText]>([:])
    private static let composedTruncationMemoLimit = 64

    /// Composes `truncation` and `additionalMessage` (or default "…"), styled like the end of `text`.
    static func composedTruncationText(
        truncation: AttributedText?,
        additionalMessage: AttributedText?,
        text: AttributedText?,
        cleansingCoreText: Bool
    ) -> AttributedText {
        let endAttributes: CFDictionary? = if let text, text.length > 0 {
            CFAttributedStringGetAttributes(text.attributedString as CFAttributedString, text.length - 1, nil)
        } else {
            nil
        }
        let key = ComposedTruncationKey(
            truncation: truncation,
            additionalMessage: additionalMessage,
            cleansingCoreText: cleansingCoreText,
            endAttributes: endAttributes.map { CoreTextBox($0) }
        )
        if let memo = composedTruncationMemo.withLock({ $0[key] }) {
            return memo
        }
        let result = composeTruncationText(
            truncation: truncation,
            additionalMessage: additionalMessage,
            endAttributes: endAttributes,
            cleansingCoreText: cleansingCoreText
        )
        let old = composedTruncationMemo.withLock { memo -> [ComposedTruncationKey: AttributedText]? in
            var old: [ComposedTruncationKey: AttributedText]?
            if memo.count >= composedTruncationMemoLimit {
                old = memo
                memo = [:]
            }
            memo[key] = result
            return old
        }
        withExtendedLifetime(old) {}
        return result
    }

    private static func sameAttributes(_ lhs: CFDictionary?, _ rhs: CFDictionary?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case (let lhs?, let rhs?): lhs === rhs || CFEqual(lhs, rhs)
        default: false
        }
    }

    private static func composeTruncationText(
        truncation: AttributedText?,
        additionalMessage: AttributedText?,
        endAttributes: CFDictionary?,
        cleansingCoreText: Bool
    ) -> AttributedText {
        var composed: NSAttributedString
        if let truncation, let additionalMessage {
            let string = NSMutableAttributedString(attributedString: truncation.attributedString)
            string.mutableString.append(" ")
            string.append(additionalMessage.attributedString)
            composed = string
        } else {
            composed = (truncation ?? additionalMessage ?? TextNodeConstants.defaultTruncationText).attributedString
        }
        if cleansingCoreText {
            composed = TextKitCoreTextAdditions.cleansingCoreTextAttributes(from: composed)
        }
        let result = NSMutableAttributedString(attributedString: composed)
        if let endAttributes {
            let originalAttributes = endAttributes as NSDictionary
            let source = composed as CFAttributedString
            let length = CFAttributedStringGetLength(source)
            var index = 0
            while index < length {
                var runRange = CFRange()
                let merged = originalAttributes.mutableCopy() as! NSMutableDictionary
                if let attributes = CFAttributedStringGetAttributes(source, index, &runRange) as NSDictionary? {
                    attributes.enumerateKeysAndObjects { key, value, _ in
                        merged.setObject(value, forKey: key as! NSCopying)
                    }
                }
                CFAttributedStringSetAttributes(
                    result as CFMutableAttributedString,
                    runRange,
                    merged as CFDictionary,
                    true
                )
                index = runRange.location + max(runRange.length, 1)
            }
        }
        return AttributedText(attributedString: result)
    }

    /// Whether `text` contains a value for any of `linkAttributeNames` (text with links needs a view).
    static func containsLink(_ text: AttributedText?, linkAttributeNames: [NSAttributedString.Key]) -> Bool {
        guard let text, text.length > 0 else { return false }
        for name in linkAttributeNames {
            var hasLink = false
            text.attributedString.enumerateAttribute(
                name,
                in: text.fullRange,
                options: .longestEffectiveRangeNotRequired
            ) { value, _, stop in
                if value != nil {
                    hasLink = true
                    stop.pointee = true
                }
            }
            if hasLink {
                return true
            }
        }
        return false
    }

    /// The range of the additional truncation message in the rendered text.
    static func additionalTruncationMessageRange(
        visibleRange: NSRange,
        truncation: AttributedText?,
        additionalMessage: AttributedText?
    ) -> NSRange? {
        guard let additionalMessage else { return nil }
        return NSRange(
            location: NSMaxRange(visibleRange) + (truncation?.length ?? 0) + 1,
            length: additionalMessage.length
        )
    }

    /// Moves a renderer rect by the shadow padding.
    static func adjust(_ rect: CGRect, forShadowPadding shadowPadding: UIEdgeInsets) -> CGRect {
        CGRect(
            x: rect.origin.x - shadowPadding.left,
            y: rect.origin.y - shadowPadding.top,
            width: rect.width,
            height: rect.height
        )
    }

    /// Renders placeholder line rectangles for either text node.
    static func placeholderImage(
        size: CGSize,
        color: UIColor?,
        insets: UIEdgeInsets,
        lineRects: [CGRect]
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.setFillColor((color ?? .clear).cgColor)
            for lineRect in lineRects {
                let fillBounds = lineRect.inset(by: insets).integral
                if fillBounds.width > 0, fillBounds.height > 0 {
                    context.cgContext.fill(fillBounds)
                }
            }
        }
    }
}

// MARK: - Highlight overlays

/// Adds and removes highlight overlays.
@MainActor enum TextNodeHighlighting {
    static func hostLayer(startingAt layer: CALayer) -> CALayer? {
        var candidate: CALayer? = layer
        while let current = candidate {
            if let host = current as? any HighlightOverlayHost, host.allowsHighlightDrawing {
                return current
            }
            candidate = current.superlayer
        }
        return nil
    }

    static func remove(_ overlay: HighlightOverlayLayer, animated: Bool) {
        guard animated else {
            overlay.removeFromSuperlayer()
            return
        }
        overlay.opacity = 0

        var beginTime = CACurrentMediaTime()
        let possibleFadeIn = overlay.animation(forKey: "opacity") as? CABasicAnimation
        if let possibleFadeIn {
            beginTime = max(beginTime, possibleFadeIn.beginTime + possibleFadeIn.duration)
        }

        let fadeOut = CABasicAnimation(keyPath: "opacity")
        fadeOut.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fadeOut.fromValue = possibleFadeIn?.toValue ?? overlay.presentation()?.opacity ?? 0
        fadeOut.toValue = 0
        fadeOut.fillMode = .both
        fadeOut.duration = TextNodeConstants.highlightFadeOutDuration
        fadeOut.beginTime = beginTime

        let previousCompletion = CATransaction.completionBlock()
        CATransaction.setCompletionBlock { [weak overlay] in
            overlay?.removeFromSuperlayer()
        }
        overlay.add(fadeOut, forKey: "opacity")
        CATransaction.setCompletionBlock(previousCompletion)
    }

    static func addOverlay(
        rects: [CGRect],
        from layer: CALayer,
        to target: CALayer,
        style: TextNode.HighlightStyle,
        animated: Bool
    ) -> HighlightOverlayLayer {
        let converted = rects.map { rect -> CGRect in
            var highlightedRect = layer.convert(rect, to: target)
            highlightedRect.origin.x -= target.bounds.origin.x
            highlightedRect.origin.y -= target.bounds.origin.y
            return highlightedRect
        }
        let overlay = HighlightOverlayLayer(rects: converted)
        overlay.highlightColor = TextNodeConstants.highlightColor(for: style)
        overlay.frame = target.bounds
        overlay.masksToBounds = false
        overlay.opacity = Float(TextNodeConstants.highlightOpacity(for: style))
        target.addSublayer(overlay)

        if animated {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0
            fadeIn.toValue = overlay.opacity
            fadeIn.duration = TextNodeConstants.highlightFadeInDuration
            fadeIn.beginTime = CACurrentMediaTime()
            overlay.add(fadeIn, forKey: "opacity")
        }
        overlay.setNeedsDisplay()
        return overlay
    }
}

/// Forwards long presses and gesture delegate callbacks to the text node.
@MainActor final class TextNodeLongPressTarget: NSObject, UIGestureRecognizerDelegate {
    private let handler: (UILongPressGestureRecognizer) -> Void
    private let shouldBegin: (UIGestureRecognizer) -> Bool

    init(
        handler: @escaping (UILongPressGestureRecognizer) -> Void,
        shouldBegin: @escaping (UIGestureRecognizer) -> Bool
    ) {
        self.handler = handler
        self.shouldBegin = shouldBegin
    }

    @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        handler(recognizer)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer)
        -> Bool {
        shouldBegin(gestureRecognizer)
    }
}
