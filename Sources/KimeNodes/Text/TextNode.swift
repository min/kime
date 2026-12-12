import KimeCore
import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

// Treat textStorage as a leaf lock. Copy the text and container before measuring and release the lock
// before calling into DisplayNode.

/// Draws interactive rich text with the CoreText engine.
open class TextNode: ControlNode, TextDisplaying, TextNodeBacking {
    // MARK: - Stored state

    struct PlainStyle: Sendable {
        var font: UIFont?
        var style: UIFont.TextStyle?
        var color: UIColor?
    }

    struct State: Sendable {
        var plainStyle: PlainStyle?
        var common = TextCommonState()
        var textContainer = TextContainer()
        var lastLayout: TextLayout?
        var lastPrepared: PreparedCache?
        var preservesAlignmentForBoundedWidth = false
    }

    struct PreparedCache: Sendable {
        var raw: AttributedText
        var truncationMode: NSLineBreakMode
        var shadow: Shadow
        var isForIntrinsicSize: Bool
        var prepared: AttributedText
    }

    nonisolated let textStorage = Mutex(State())
    @MainActor var interaction = TextInteractionState()

    // MARK: - Initialisation

    /// Creates a text node: transparent, not user-interactive until links or a delegate need it, placeholder enabled.
    nonisolated public override init() {
        super.init()
        let shadow = Self.inheritedShadow
        textStorage.withLock {
            $0.common.shadowColor = shadow.color
            $0.common.shadowOffset = shadow.offset
            $0.common.shadowOpacity = shadow.opacity
            $0.common.shadowRadius = shadow.radius
            $0.textContainer.truncationType = .end
        }
        configureTextNodeDefaults()
    }

    // MARK: - TextDisplaying

    /// Setting it updates baseline metrics, the accessibility label, and invalidates layout. Nil stores empty string.
    nonisolated open var attributedText: AttributedText? {
        get { readCommon(\.attributedText) }
        set {
            let text = newValue ?? .empty
            let oldText: AttributedText?? = textStorage.withLock { state in
                state.plainStyle = nil
                guard state.common.attributedText != text else { return .none }
                let old = state.common.attributedText
                state.common.attributedText = text
                state.textContainer.truncationToken = nil
                state.lastPrepared = nil
                return .some(old)
            }
            guard case .some(let oldAttributedText) = oldText else { return }
            finishAttributedTextChange(oldLength: oldAttributedText?.length ?? 0, newText: text)
        }
    }

    /// Keep the style of empty labels too. Commit the text and its style together before invalidating layout.
    nonisolated func editPlainText(
        matching expectedStyle: UIFont.TextStyle? = nil,
        _ edit: (inout String, inout PlainStyle) -> Void
    ) {
        let change = textStorage.withLock { state -> (Int, AttributedText)? in
            if let expectedStyle, state.plainStyle?.style != expectedStyle { return nil }
            let old = state.common.attributedText ?? .empty
            var style = state.plainStyle ?? PlainStyle()
            var string = old.string
            edit(&string, &style)
            let copy = old.mutableCopy()
            if string != old.string {
                let first = old.isEmpty ? [:] : copy.attributes(at: 0, effectiveRange: nil)
                copy.setAttributedString(NSAttributedString(string: string, attributes: first))
            }
            let range = NSRange(location: 0, length: copy.length)
            if let font = style.font { copy.addAttribute(.font, value: font, range: range) }
            if let color = style.color { copy.addAttribute(.foregroundColor, value: color, range: range) }
            state.plainStyle = style
            let updated = AttributedText(attributedString: copy)
            guard updated != old else { return nil }
            state.common.attributedText = updated
            state.textContainer.truncationToken = nil
            state.lastPrepared = nil
            return (old.length, updated)
        }
        if let change { finishAttributedTextChange(oldLength: change.0, newText: change.1) }
    }

    nonisolated open override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        let traits = traitCollection
        guard traits.preferredContentSizeCategory != previous.preferredContentSizeCategory,
              let style = textStorage.withLock({ $0.plainStyle?.style }) else { return }
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits.uiTraitCollection)
        editPlainText(matching: style) { _, attributes in attributes.font = font }
    }

    nonisolated open var truncationAttributedText: AttributedText? {
        get { readCommon(\.truncationAttributedText) }
        set { setCommonTruncation(\.truncationAttributedText, newValue) }
    }

    nonisolated open var additionalTruncationMessage: AttributedText? {
        get { readCommon(\.additionalTruncationMessage) }
        set { setCommonTruncation(\.additionalTruncationMessage, newValue) }
    }

    nonisolated open var truncationMode: NSLineBreakMode {
        get { readCommon(\.truncationMode) }
        set {
            let changed = textStorage.withLock { state in
                guard state.common.truncationMode != newValue else { return false }
                state.common.truncationMode = newValue
                state.textContainer.truncationType = switch newValue {
                case .byTruncatingHead: .start
                case .byTruncatingTail: .end
                case .byTruncatingMiddle: .middle
                default: .none
                }
                return true
            }
            if changed {
                setNeedsDisplay()
            }
        }
    }

    /// Whether the text is truncated at the node's bounds.
    nonisolated public var isTruncated: Bool {
        textLayout(for: threadSafeBounds.size)?.truncatedLine != nil
    }

    /// Whether the text would be truncated for `sizeRange`.
    nonisolated public func shouldTruncate(sizeRange: SizeRange) -> Bool {
        textLayout(for: sizeRange.max)?.truncatedLine != nil
    }

    nonisolated open var lineLimit: Int {
        get { textStorage.withLock { $0.textContainer.maximumNumberOfRows } }
        set {
            let changed = textStorage.withLock { state in
                guard state.textContainer.maximumNumberOfRows != newValue else { return false }
                state.textContainer.maximumNumberOfRows = newValue
                return true
            }
            if changed {
                setNeedsDisplay()
            }
        }
    }

    /// The number of rows of the layout at the measured size.
    nonisolated public var lineCount: Int {
        textLayout(for: measuredSize)?.rowCount ?? 0
    }

    nonisolated open var exclusionPaths: [TextPath] {
        get { textStorage.withLock { $0.textContainer.exclusionPaths } }
        set {
            textStorage.withLock { $0.textContainer.exclusionPaths = newValue }
            setNeedsLayout()
            setNeedsDisplay()
        }
    }

    nonisolated open var textContainerInset: UIEdgeInsets {
        get { textStorage.withLock { $0.textContainer.insets } }
        set {
            let changed = textStorage.withLock { state in
                guard state.textContainer.insets != newValue else { return false }
                state.textContainer.insets = newValue
                return true
            }
            if changed {
                setNeedsLayout()
            }
        }
    }

    /// Stored for API parity; the CoreText engine does not scale fonts.
    nonisolated open var pointSizeScaleFactors: [CGFloat] {
        get { readCommon(\.pointSizeScaleFactors) }
        set {
            if setCommon(\.pointSizeScaleFactors, newValue) {
                setNeedsLayout()
            }
        }
    }

    /// Setting it enables the placeholder when the colour is not transparent.
    nonisolated open var placeholderColor: UIColor? {
        get { readCommon(\.placeholderColor) }
        set { setCommonPlaceholderColor(newValue) }
    }

    nonisolated open var placeholderInsets: UIEdgeInsets {
        get { readCommon(\.placeholderInsets) }
        set { writeCommon(\.placeholderInsets, newValue) }
    }

    /// Always zero: the CoreText node draws the shadow as an `NSShadow` attribute inside its bounds.
    nonisolated public var shadowPadding: UIEdgeInsets {
        .zero
    }

    /// One rect per line of `range`, from the layout at the measured size.
    nonisolated public func rects(range: NSRange) -> [CGRect] {
        selectionRects(for: range)
    }

    nonisolated public func highlightRects(range: NSRange) -> [CGRect] {
        selectionRects(for: range)
    }

    nonisolated public func frame(range: NSRange) -> CGRect {
        guard let layout = textLayout(for: measuredSize),
              range.location >= 0, NSMaxRange(range) <= layout.text.length,
              let rect = layout.rect(range: TextRange(range: range)) else { return .zero }
        return rect
    }

    nonisolated public func trailingRect() -> CGRect {
        let size = measuredSize
        guard let layout = textLayout(for: size), let lastLine = layout.lines.last else {
            return CGRect(origin: .zero, size: size)
        }
        let lineBounds = lastLine.bounds
        return CGRect(
            x: lineBounds.maxX,
            y: lineBounds.minY,
            width: max(size.width - lineBounds.maxX, 0),
            height: lineBounds.height
        )
    }

    nonisolated open var linkAttributeNames: [NSAttributedString.Key] {
        get { readCommon(\.linkAttributeNames) }
        set { writeCommon(\.linkAttributeNames, newValue) }
    }

    /// Hit-tests the layout at the measured size for a link attribute; does not consult handlers.
    nonisolated public func linkAttribute(point: CGPoint) -> TextLinkHit? {
        linkSearch(at: point).candidates.first
    }

    nonisolated open var highlightStyle: TextNode.HighlightStyle {
        get { readCommon(\.highlightStyle) }
        set { writeCommon(\.highlightStyle, newValue) }
    }

    nonisolated open var highlightRange: NSRange {
        get { readCommon(\.highlightRange) }
        set { set(highlightRange: newValue, animated: false) }
    }

    /// Updates the highlight overlay on main (scheduled on main when called off main).
    nonisolated public func set(highlightRange: NSRange, animated: Bool) {
        scheduleHighlightRange(highlightRange, animated: animated)
    }

    nonisolated public var onLinkTap: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Void)? {
        get { readCommon(\.onLinkTap) }
        set { writeCommon(\.onLinkTap, newValue) }
    }

    nonisolated public var onLinkLongPress: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Void)? {
        get { readCommon(\.onLinkLongPress) }
        set {
            writeCommon(\.onLinkLongPress, newValue)
            if newValue != nil {
                scheduleLongPressRecognizerInstallIfLoaded()
            }
        }
    }

    nonisolated public var onTruncationTap: (@MainActor @Sendable () -> Void)? {
        get { readCommon(\.onTruncationTap) }
        set { writeCommon(\.onTruncationTap, newValue) }
    }

    nonisolated public var shouldHighlightLink: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Bool)? {
        get { readCommon(\.shouldHighlightLink) }
        set { writeCommon(\.shouldHighlightLink, newValue) }
    }

    nonisolated public var shouldLongPressLink: (@MainActor @Sendable (TextLinkHit, CGPoint) -> Bool)? {
        get { readCommon(\.shouldLongPressLink) }
        set {
            writeCommon(\.shouldLongPressLink, newValue)
            if newValue != nil {
                scheduleLongPressRecognizerInstallIfLoaded()
            }
        }
    }

    nonisolated public var longPressCancelsTouches: Bool {
        get { readCommon(\.longPressCancelsTouches) }
        set { writeCommon(\.longPressCancelsTouches, newValue) }
    }

    nonisolated public var passesThroughNonLinkTouches: Bool {
        get { readCommon(\.passesThroughNonLinkTouches) }
        set { writeCommon(\.passesThroughNonLinkTouches, newValue) }
    }

    nonisolated public var alwaysHandleTruncationTokenTap: Bool {
        get { readCommon(\.alwaysHandleTruncationTokenTap) }
        set { writeCommon(\.alwaysHandleTruncationTokenTap, newValue) }
    }

    nonisolated public var textColorFollowsTintColor: Bool {
        get { readCommon(\.textColorFollowsTintColor) }
        set { setCommonAndRedisplay(\.textColorFollowsTintColor, newValue) }
    }

    // MARK: - CoreText-only API

    /// Modifies line positions of every layout.
    nonisolated public var textContainerLinePositionModifier: (any TextLinePositionModifier)? {
        get { textStorage.withLock { $0.textContainer.linePositionModifier } }
        set { textStorage.withLock { $0.textContainer.linePositionModifier = newValue } }
    }

    /// Turns on KimeText's debug drawing for all text nodes.
    nonisolated public static func enableDebugging() {
        if MainThread.isCurrent {
            MainActor.assumeIsolated { setDebugOption() }
        } else {
            MainThread.perform { setDebugOption() }
        }
    }

    @MainActor private static func setDebugOption() {
        var debugOption = TextDebugOption()
        debugOption.ctLineFillColor = UIColor(red: 0, green: 0.3, blue: 1, alpha: 0.1)
        TextDebugOption.set(shared: debugOption)
    }

    // MARK: - Baseline support

    nonisolated package static func ascender(of text: AttributedText) -> CGFloat {
        TextNodeSupport.ascender(of: text)
    }

    nonisolated package static func descender(of text: AttributedText) -> CGFloat {
        TextNodeSupport.descender(of: text)
    }

    // MARK: - Overrides: layout and drawing

    nonisolated open override func size(fitting: CGSize) -> CGSize {
        assert(fitting.width >= 0, "Constrained width for text (\(fitting.width)) is too narrow")
        assert(fitting.height >= 0, "Constrained height for text (\(fitting.height)) is too short")
        applyDeferredAccessibilityBeforeLoad()

        let snapshot = preparedSnapshot { $0.size = fitting }
        let container = snapshot.container
        // The last measured layout lets text that grew (streamed text) typeset only its new lines.
        let (previous, cachedPrepared, preservesAlignment) = textStorage.withLock {
            ($0.lastLayout, $0.lastPrepared, $0.preservesAlignmentForBoundedWidth)
        }
        let isCalculatingIntrinsicSize = container.size.width >= TextContainer.maxSize.width
            || (!preservesAlignment && container.size.height >= TextContainer.maxSize.height)
        let rawText = snapshot.text ?? .empty
        let text = Self.resolvePrepared(
            raw: rawText,
            truncationMode: snapshot.truncationMode,
            shadow: snapshot.shadow,
            isForIntrinsicSize: isCalculatingIntrinsicSize,
            cached: cachedPrepared
        )
        guard let layout = TextLayoutCache.shared.layout(container: container, text: text, previous: previous) else { return .zero }
        textStorage.withLock { state in
            if !isCalculatingIntrinsicSize || state.lastPrepared == nil {
                state.lastPrepared = PreparedCache(
                    raw: rawText,
                    truncationMode: snapshot.truncationMode,
                    shadow: snapshot.shadow,
                    isForIntrinsicSize: isCalculatingIntrinsicSize,
                    prepared: text
                )
            }
            // Only unbounded-height layouts retain resumable `PlainTypesetter.Lines`; keep an existing
            // unbounded layout when a follow-up finite-height measurement runs for the same text and width.
            if let existing = state.lastLayout,
               existing.container.size.height >= TextContainer.maxSize.height,
               existing.container.maximumNumberOfRows == 0,
               layout.container.size.height < TextContainer.maxSize.height,
               existing.container.size.width == layout.container.size.width,
               existing.text == layout.text,
               existing.container.hasSameLayoutParameters(as: layout.container) {
                return
            }
            state.lastLayout = layout
        }
        if let truncatedLine = layout.truncatedLine, truncatedLine.size.width > layout.textBoundingSize.width {
            return CGSize(
                width: min(fitting.width, truncatedLine.size.width),
                height: layout.textBoundingSize.height
            )
        }
        return layout.textBoundingSize
    }

    /// The last `TextLayout` computed by `size(fitting:)`, if any.
    nonisolated package func lastMeasuredLayout() -> TextLayout? {
        textStorage.withLock { $0.lastLayout }
    }

    /// Preserves paragraph alignment when measuring at a finite width and unbounded height so wrapped
    /// centered/right-aligned cells reuse the measured `TextLayout` directly in `drawnLayout`.
    nonisolated package var preservesAlignmentForBoundedWidth: Bool {
        get { textStorage.withLock { $0.preservesAlignmentForBoundedWidth } }
        set { textStorage.withLock { $0.preservesAlignmentForBoundedWidth = newValue } }
    }

    nonisolated open override class var displayFunction: DisplayFunction? {
        .draw { TextNode.draw($0) }
    }

    nonisolated open override func drawParameters() -> (any Sendable)? {
        let bounds = threadSafeBounds
        let snapshot = preparedSnapshot { $0.size = bounds.size }
        let (lastLayout, cachedPrepared) = textStorage.withLock { ($0.lastLayout, $0.lastPrepared) }
        let resolvedTintColor = snapshot.textColorFollowsTintColor ? tintColor : nil
        return DrawParameters(
            rawText: snapshot.text ?? .empty,
            truncationMode: snapshot.truncationMode,
            shadow: snapshot.shadow,
            tintColor: resolvedTintColor,
            container: snapshot.container,
            backgroundColor: backgroundColor,
            measuredLayout: lastLayout,
            cachedPrepared: cachedPrepared
        )
    }

    nonisolated open override func placeholderImage() -> UIImage? {
        let size = measuredSize
        guard size.width * size.height >= .ulpOfOne else { return nil }
        let (color, insets) = withCommonState { ($0.placeholderColor, $0.placeholderInsets) }
        guard let layout = textLayout(for: size) else { return nil }
        let lineRects = layout.lines
            .filter { NSIntersectionRange($0.range, layout.visibleRange).length > 0 }
            .map(\.bounds)
        return TextNodeSupport.placeholderImage(size: size, color: color, insets: insets, lineRects: lineRects)
    }

    nonisolated open override var shadowColor: CGColor? {
        get { readCommon(\.shadowColor) }
        set { setCommonAndRedisplay(\.shadowColor, newValue) }
    }

    nonisolated open override var shadowOffset: CGSize {
        get { readCommon(\.shadowOffset) }
        set { setCommonAndRedisplay(\.shadowOffset, newValue) }
    }

    nonisolated open override var shadowOpacity: CGFloat {
        get { readCommon(\.shadowOpacity) }
        set { setCommonAndRedisplay(\.shadowOpacity, newValue) }
    }

    nonisolated open override var shadowRadius: CGFloat {
        get { readCommon(\.shadowRadius) }
        set { setCommonAndRedisplay(\.shadowRadius, newValue) }
    }

    nonisolated open override var supportsLayerBacking: Bool {
        super.supportsLayerBacking && commonSupportsLayerBacking
    }

    nonisolated open override var defaultAccessibilityLabel: String? {
        readCommon(\.attributedText)?.string
    }

    nonisolated open override var defaultAccessibilityTraits: UIAccessibilityTraits {
        .staticText
    }

    nonisolated open override var isAccessibilityElement: Bool {
        get {
            flushDeferredTextAccessibility()
            return super.isAccessibilityElement
        }
        set {
            dropDeferredAccessibilityElement()
            super.isAccessibilityElement = newValue
        }
    }

    // MARK: - Overrides: lifecycle and interaction

    @MainActor open override func didLoad() {
        flushDeferredTextAccessibility()
        super.didLoad()
        installLongPressRecognizerIfNeeded()
    }

    @MainActor open override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplayOnTintedTextColor()
    }

    @MainActor open override func didEnterHierarchy() {
        super.didEnterHierarchy()
        setNeedsDisplayOnTintedTextColor()
    }

    @MainActor open override func pointInside(point: CGPoint, event: UIEvent?) -> Bool {
        commonPoint(inside: point) ?? super.pointInside(point: point, event: event)
    }

    @MainActor open override func touchesBegan(touches: Set<UITouch>, event: UIEvent?) {
        super.touchesBegan(touches: touches, event: event)
        commonTouchesBegan(touches)
    }

    @MainActor open override func touchesMoved(touches: Set<UITouch>, event: UIEvent?) {
        super.touchesMoved(touches: touches, event: event)
        commonTouchesMoved(touches)
    }

    @MainActor open override func touchesEnded(touches: Set<UITouch>, event: UIEvent?) {
        super.touchesEnded(touches: touches, event: event)
        commonTouchesEnded(touches)
    }

    @MainActor open override func touchesCancelled(touches: Set<UITouch>, event: UIEvent?) {
        super.touchesCancelled(touches: touches, event: event)
        clearHighlightIfNecessary()
    }

    @MainActor open override func gestureRecognizerShouldBegin(gestureRecognizer: UIGestureRecognizer) -> Bool {
        commonGestureRecognizerShouldBegin(gestureRecognizer) ?? super
            .gestureRecognizerShouldBegin(gestureRecognizer: gestureRecognizer)
    }

    // MARK: - TextNodeBacking

    nonisolated func withCommonState<R: Sendable>(_ body: (inout TextCommonState) -> R) -> R {
        textStorage.withLock { body(&$0.common) }
    }

    nonisolated func invalidateTruncationText() {
        textStorage.withLock { $0.textContainer.truncationToken = nil }
        setNeedsDisplay()
    }

    nonisolated func currentVisibleRange() -> NSRange {
        textLayout(for: measuredSize)?.visibleRange ?? NSRange(location: 0, length: 0)
    }

    @MainActor func highlightOverlayRects(for range: NSRange) -> [CGRect] {
        let padding = shadowPadding
        return selectionRects(for: range).map { TextNodeSupport.adjust($0, forShadowPadding: padding) }
    }

    @MainActor func highlightableLink(at point: CGPoint) -> (inAdditionalTruncationMessage: Bool, link: TextLinkHit?) {
        let search = linkSearch(at: point)
        if search.inAdditionalTruncationMessage {
            return (true, nil)
        }
        let shouldHighlightLink = shouldHighlightLink
        let link = search.candidates.first { candidate in
            shouldHighlightLink?(candidate, point) ?? true
        }
        return (false, link)
    }

    // MARK: - Internal

    struct DrawParameters: Sendable {
        var rawText: AttributedText
        var truncationMode: NSLineBreakMode
        var shadow: Shadow
        var tintColor: UIColor?
        var container: TextContainer
        var backgroundColor: UIColor?
        var measuredLayout: TextLayout?
        var cachedPrepared: PreparedCache?
    }

    nonisolated static func resolvePrepared(
        raw: AttributedText,
        truncationMode: NSLineBreakMode,
        shadow: Shadow,
        isForIntrinsicSize: Bool,
        cached: PreparedCache?
    ) -> AttributedText {
        if let cached,
           cached.isForIntrinsicSize == isForIntrinsicSize,
           cached.truncationMode == truncationMode,
           cached.shadow == shadow,
           cached.raw.attributedString === raw.attributedString || cached.raw == raw {
            return cached.prepared
        }
        return Self.prepared(
            raw,
            truncationMode: truncationMode,
            shadow: shadow,
            isForIntrinsicSize: isForIntrinsicSize
        )
    }

    nonisolated static func drawnLayout(_ parameters: DrawParameters) -> TextLayout? {
        // When a single-line LTR text node was just measured at unbounded width (where `prepared` only
        // normalized paragraph alignment to `.left`) and is now drawn at its exact measured natural width,
        // alignment has zero horizontal slack and the measured layout can be reused directly without
        // re-preparing or falling back to `CTFramesetter`.
        if parameters.tintColor == nil,
           let measured = parameters.measuredLayout,
           measured.lines.count == 1,
           measured.container.size.width >= TextContainer.maxSize.width,
           let cached = parameters.cachedPrepared,
           cached.isForIntrinsicSize,
           cached.truncationMode == parameters.truncationMode,
           cached.shadow == parameters.shadow,
           cached.raw.attributedString === parameters.rawText.attributedString || cached.raw == parameters.rawText,
           cached.prepared.attributedString === measured.text.attributedString,
           parameters.container.size.width >= measured.textBoundingSize.width,
           parameters.container.size.width <= measured.textBoundingSize.width + 0.5,
           parameters.container.size.height >= measured.textBoundingSize.height,
           !TextNodeSupport.containsRightToLeftCharacters(parameters.rawText),
           let reused = measured.reused(in: parameters.container) {
            return reused
        }
        let prepared = Self.resolvePrepared(
            raw: parameters.rawText,
            truncationMode: parameters.truncationMode,
            shadow: parameters.shadow,
            isForIntrinsicSize: false,
            cached: parameters.cachedPrepared
        )
        var text = prepared
        if let tintColor = parameters.tintColor, prepared.length > 0,
           prepared.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil {
            let mutableText = prepared.mutableCopy()
            mutableText.addAttributes([.foregroundColor: tintColor], range: prepared.fullRange)
            text = AttributedText(attributedString: mutableText)
        }
        if let measured = parameters.measuredLayout,
           measured.text.attributedString === text.attributedString || measured.text == text {
            let container = parameters.container
            if measured.container.size == container.size, container.hasSameLayoutParameters(as: measured.container) {
                return measured
            }
            if let reused = measured.reused(in: container) {
                return reused
            }
        }
        return TextLayoutCache.shared.layout(container: parameters.container, text: text)
    }

    struct Shadow: Sendable, Equatable {
        var color: CGColor?
        var offset: CGSize
        var opacity: CGFloat
        var radius: CGFloat
    }

    /// Pending-state shadow defaults read once instead of per node.
    nonisolated static let inheritedShadow = Shadow(
        color: BridgedKey<CGColor?>.shadowColor.defaultValue,
        offset: BridgedKey<CGSize>.shadowOffset.defaultValue,
        opacity: BridgedKey<CGFloat>.shadowOpacity.defaultValue,
        radius: BridgedKey<CGFloat>.shadowRadius.defaultValue
    )

    struct Snapshot: Sendable {
        var text: AttributedText?
        var container: TextContainer
        var truncationMode: NSLineBreakMode
        var shadow: Shadow
        var textColorFollowsTintColor: Bool
    }

    nonisolated static func draw(_ context: DrawingContext) {
        guard let parameters = context.parameters as? DrawParameters else { return }
        let layout = drawnLayout(parameters)
        if context.isCancelled() {
            return
        }

        let bounds = context.bounds
        if let backgroundColor = parameters.backgroundColor?.cgColor, backgroundColor.alpha > 0 {
            context.cgContext.setFillColor(backgroundColor)
            context.cgContext.fill(bounds)
        }
        layout?.draw(
            context: context.cgContext,
            size: bounds.size,
            point: bounds.origin,
            debug: TextDebugOption.shared,
            isCancelled: context.isCancelled
        )
    }

    /// Prepares text for layout: applies truncation mode (and left alignment for intrinsic sizing) and shadow.
    nonisolated static func prepared(
        _ text: AttributedText,
        truncationMode: NSLineBreakMode,
        shadow: Shadow,
        isForIntrinsicSize: Bool
    ) -> AttributedText {
        let innerMode: NSLineBreakMode = switch truncationMode {
        case .byWordWrapping, .byCharWrapping, .byClipping: truncationMode
        default: .byWordWrapping
        }
        var mutableText: NSMutableAttributedString?
        func edit(_ body: (NSMutableAttributedString) -> Void) {
            let target = mutableText ?? text.mutableCopy()
            mutableText = target
            body(target)
        }

        var isLeftToRight: Bool?
        func naturalIsLeft(_ style: NSParagraphStyle) -> Bool {
            guard style.alignment == .natural, style.baseWritingDirection != .rightToLeft else { return false }
            if let cached = isLeftToRight {
                return cached
            }
            let ltr = !TextNodeSupport.containsRightToLeftCharacters(text)
            isLeftToRight = ltr
            return ltr
        }

        text.attributedString.enumerateAttribute(.paragraphStyle, in: text.fullRange, options: []) { value, range, _ in
            let style = value as? NSParagraphStyle
            let forceLeftAlignment = isForIntrinsicSize && style.map {
                $0.alignment != .left && $0.alignment != .justified && !naturalIsLeft($0)
            } ?? false
            let applyTruncationMode = innerMode != (style?.lineBreakMode ?? .byWordWrapping)
            guard applyTruncationMode || forceLeftAlignment else { return }
            let paragraphStyle = (style?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = applyTruncationMode ? truncationMode : innerMode
            if forceLeftAlignment {
                paragraphStyle.alignment = .left
            }
            edit { $0.addAttribute(.paragraphStyle, value: paragraphStyle, range: range) }
        }

        if shadow.opacity > 0, shadow.radius != 0 || shadow.offset != .zero, let shadowColor = shadow.color,
           shadowColor.alpha > 0 {
            let nsShadow = NSShadow()
            let effectiveColor = shadow.opacity != 1
                ? (shadowColor.copy(alpha: shadow.opacity * shadowColor.alpha) ?? shadowColor)
                : shadowColor
            nsShadow.shadowColor = UIColor(cgColor: effectiveColor)
            nsShadow.shadowOffset = shadow.offset
            nsShadow.shadowBlurRadius = shadow.radius
            edit { $0.addAttribute(.shadow, value: nsShadow, range: NSRange(location: 0, length: $0.length)) }
        }
        return mutableText.map { AttributedText(attributedString: $0) } ?? text
    }

    nonisolated func textLayout(for size: CGSize) -> TextLayout? {
        let (text, container) = textStorage.withLock { ($0.common.attributedText, $0.textContainer) }
        guard let text else { return nil }
        var sized = container
        sized.size = size
        return TextLayoutCache.shared.layout(container: sized, text: text)
    }

    nonisolated func preparedSnapshot(_ configure: (inout TextContainer) -> Void) -> Snapshot {
        var snapshot = textStorage.withLock { state -> Snapshot in
            if state.textContainer.truncationToken == nil {
                state.textContainer.truncationToken = TextNodeSupport.composedTruncationText(
                    truncation: state.common.truncationAttributedText,
                    additionalMessage: state.common.additionalTruncationMessage,
                    text: state.common.attributedText,
                    cleansingCoreText: false
                )
            }
            return Snapshot(
                text: state.common.attributedText,
                container: state.textContainer,
                truncationMode: state.common.truncationMode,
                shadow: Shadow(
                    color: state.common.shadowColor,
                    offset: state.common.shadowOffset,
                    opacity: state.common.shadowOpacity,
                    radius: state.common.shadowRadius
                ),
                textColorFollowsTintColor: state.common.textColorFollowsTintColor
            )
        }
        configure(&snapshot.container)
        return snapshot
    }

    nonisolated func selectionRects(for textRange: NSRange) -> [CGRect] {
        guard let layout = textLayout(for: measuredSize), textRange.location >= 0,
              NSMaxRange(textRange) <= layout.text.length else { return [] }
        return layout.selectionRectsWithoutStartAndEnd(range: TextRange(range: textRange)).map(\.rect)
    }

    nonisolated func linkSearch(at point: CGPoint) -> (inAdditionalTruncationMessage: Bool, candidates: [TextLinkHit]) {
        let (text, container, names, truncation, message) = textStorage.withLock {
            (
                $0.common.attributedText,
                $0.textContainer,
                $0.common.linkAttributeNames,
                $0.common.truncationAttributedText,
                $0.common.additionalTruncationMessage
            )
        }
        guard let text else { return (false, []) }
        var sized = container
        sized.size = measuredSize
        guard let layout = TextLayoutCache.shared.layout(container: sized, text: text) else { return (false, []) }

        if Self.isPointInsideAdditionalTruncationMessage(
            point,
            layout: layout,
            truncation: truncation,
            additionalMessage: message
        ) {
            return (true, [])
        }

        let visibleRange = layout.visibleRange
        let clampedRange = NSIntersectionRange(visibleRange, text.fullRange)
        var candidates: [TextLinkHit] = []
        for offset in TextNodeConstants.linkSearchOffsets {
            let testPoint = CGPoint(x: point.x + offset.width, y: point.y + offset.height)
            guard let position = layout.closestPosition(point: testPoint),
                  NSLocationInRange(position.offset, clampedRange) else { continue }
            for name in names {
                var effectiveRange = NSRange(location: 0, length: 0)
                guard let value = text.attributedString.attribute(
                    name,
                    at: position.offset,
                    longestEffectiveRange: &effectiveRange,
                    in: clampedRange
                ) else { continue }
                candidates.append(TextLinkHit(
                    attributeName: name,
                    value: value,
                    range: NSIntersectionRange(visibleRange, effectiveRange)
                ))
            }
        }
        return (false, candidates)
    }

    nonisolated static func isPointInsideAdditionalTruncationMessage(
        _ point: CGPoint,
        layout: TextLayout,
        truncation: AttributedText?,
        additionalMessage: AttributedText?
    ) -> Bool {
        guard let truncatedLine = layout.truncatedLine, let additionalMessage else { return false }
        let line = truncatedLine.ctLine
        let stringIndexForPosition = CTLineGetStringIndexForPosition(line, point)
        guard stringIndexForPosition != kCFNotFound else { return false }
        let truncatedLineGlyphCount = CTLineGetGlyphCount(line)
        let truncationTokenGlyphCount = truncation
            .map { CTLineGetGlyphCount(CTLineCreateWithAttributedString($0.attributedString)) } ?? 0
        let additionalMessageGlyphCount =
            CTLineGetGlyphCount(CTLineCreateWithAttributedString(additionalMessage.attributedString))

        switch layout.container.truncationType {
        case .start:
            let composedGlyphCount = truncationTokenGlyphCount + additionalMessageGlyphCount
            return stringIndexForPosition > truncationTokenGlyphCount && stringIndexForPosition < composedGlyphCount
        case .middle:
            let composedGlyphCount = truncationTokenGlyphCount + additionalMessageGlyphCount
            let firstTruncatedTokenIndex = (truncatedLineGlyphCount - composedGlyphCount) / 2
            return firstTruncatedTokenIndex + truncationTokenGlyphCount < stringIndexForPosition
                && stringIndexForPosition < firstTruncatedTokenIndex + composedGlyphCount
        case .end:
            return stringIndexForPosition > truncatedLineGlyphCount - additionalMessageGlyphCount
        case .none:
            return layout.textRange(point: point) == nil
        }
    }
}
