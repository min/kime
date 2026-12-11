import KimeCore
import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

// Measures and draws with KimeText's `TextKitRenderer` (immutable, `Sendable`); the renderer for the
// last measured size is cached in `textKitStorage`. Same locking rules as `TextNode`.

/// Draws interactive rich text with the legacy TextKit engine. Prefer `TextNode`; this node exists for parity
/// with TextKit-specific behaviour (font-size scaling, TextKit truncation, entity attributes).
open class TextKitNode: ControlNode, TextDisplaying, TextNodeBacking {
    // MARK: - Stored state

    struct State: Sendable {
        var common = TextCommonState()
        var composedTruncationText: AttributedText?
        var lineLimit = 0
        var exclusionPaths: [TextPath] = []
        var textContainerInset: UIEdgeInsets = .zero
        var renderer: TextKitRenderer?
    }

    nonisolated let textKitStorage = Mutex(State())
    @MainActor var interaction = TextInteractionState()

    // MARK: - Initialisation

    /// Creates a text node: transparent, not user-interactive until links or a delegate need it.
    nonisolated public override init() {
        super.init()
        let shadow = TextNode.inheritedShadow
        textKitStorage.withLock {
            $0.common.shadowColor = shadow.color
            $0.common.shadowOffset = shadow.offset
            $0.common.shadowOpacity = shadow.opacity
            $0.common.shadowRadius = shadow.radius
        }
        configureTextNodeDefaults(disableUserInteraction: true)
    }

    // MARK: - TextDisplaying

    /// Removes CoreText-only attributes, updates baseline metrics and accessibility, and invalidates layout.
    nonisolated open var attributedText: AttributedText? {
        get { readCommon(\.attributedText) }
        set {
            let text = newValue ?? .empty
            let oldText: AttributedText?? = textKitStorage.withLock { state in
                guard state.common.attributedText != text else { return .none }
                let old = state.common.attributedText
                state.common.attributedText = AttributedText(
                    attributedString: TextKitCoreTextAdditions.cleansingCoreTextAttributes(from: text.attributedString)
                )
                state.composedTruncationText = nil
                return .some(old)
            }
            guard case .some(let oldAttributedText) = oldText else { return }
            finishAttributedTextChange(oldLength: oldAttributedText?.length ?? 0, newText: text)
        }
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
        set { setCommonAndRedisplay(\.truncationMode, newValue) }
    }

    nonisolated public var isTruncated: Bool {
        renderer(for: threadSafeBounds).isTruncated
    }

    nonisolated public func shouldTruncate(sizeRange: SizeRange) -> Bool {
        renderer(for: CGRect(origin: .zero, size: sizeRange.max)).isTruncated
    }

    nonisolated open var lineLimit: Int {
        get { textKitStorage.withLock { $0.lineLimit } }
        set {
            let changed = textKitStorage.withLock { state in
                guard state.lineLimit != newValue else { return false }
                state.lineLimit = newValue
                return true
            }
            if changed {
                setNeedsDisplay()
            }
        }
    }

    nonisolated public var lineCount: Int {
        renderer(for: threadSafeBounds).lineCount
    }

    nonisolated open var exclusionPaths: [TextPath] {
        get { textKitStorage.withLock { $0.exclusionPaths } }
        set {
            let changed = textKitStorage.withLock { state in
                guard state.exclusionPaths != newValue else { return false }
                state.exclusionPaths = newValue
                return true
            }
            if changed {
                setNeedsLayout()
                setNeedsDisplay()
            }
        }
    }

    nonisolated open var textContainerInset: UIEdgeInsets {
        get { textKitStorage.withLock { $0.textContainerInset } }
        set {
            let changed = textKitStorage.withLock { state in
                guard state.textContainerInset != newValue else { return false }
                state.textContainerInset = newValue
                return true
            }
            if changed {
                setNeedsLayout()
            }
        }
    }

    /// Font scale factors tried, in order, until the text fits without truncating a word.
    nonisolated open var pointSizeScaleFactors: [CGFloat] {
        get { readCommon(\.pointSizeScaleFactors) }
        set { setCommonAndRedisplay(\.pointSizeScaleFactors, newValue) }
    }

    nonisolated open var placeholderColor: UIColor? {
        get { readCommon(\.placeholderColor) }
        set { setCommonPlaceholderColor(newValue) }
    }

    nonisolated open var placeholderInsets: UIEdgeInsets {
        get { readCommon(\.placeholderInsets) }
        set { writeCommon(\.placeholderInsets, newValue) }
    }

    nonisolated public var shadowPadding: UIEdgeInsets {
        renderer(for: threadSafeBounds).shadower.shadowPadding
    }

    nonisolated public func rects(range: NSRange) -> [CGRect] {
        rects(for: range, measureOption: .capHeight)
    }

    nonisolated public func highlightRects(range: NSRange) -> [CGRect] {
        rects(for: range, measureOption: .block)
    }

    nonisolated public func frame(range: NSRange) -> CGRect {
        let renderer = renderer(for: threadSafeBounds)
        return TextNodeSupport.adjust(renderer.frame(range: range), forShadowPadding: renderer.shadower.shadowPadding)
    }

    nonisolated public func trailingRect() -> CGRect {
        let renderer = renderer(for: threadSafeBounds)
        return TextNodeSupport.adjust(renderer.trailingRect, forShadowPadding: renderer.shadower.shadowPadding)
    }

    nonisolated open var linkAttributeNames: [NSAttributedString.Key] {
        get { readCommon(\.linkAttributeNames) }
        set { writeCommon(\.linkAttributeNames, newValue) }
    }

    nonisolated public func linkAttribute(point: CGPoint) -> TextLinkHit? {
        Self.resolve(linkSearch(at: point), accepting: { _ in true }).link
    }

    nonisolated open var highlightStyle: TextNode.HighlightStyle {
        get { readCommon(\.highlightStyle) }
        set { writeCommon(\.highlightStyle, newValue) }
    }

    nonisolated open var highlightRange: NSRange {
        get { readCommon(\.highlightRange) }
        set { set(highlightRange: newValue, animated: false) }
    }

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

    // MARK: - Overrides: layout and drawing

    nonisolated open override func size(fitting: CGSize) -> CGSize {
        assert(fitting.width >= 0, "Constrained width for text (\(fitting.width)) is too narrow")
        assert(fitting.height >= 0, "Constrained height for text (\(fitting.height)) is too short")
        applyDeferredAccessibilityBeforeLoad()

        let renderer = renderer(for: CGRect(origin: .zero, size: fitting))
        var size = renderer.size
        let (text, inset) = textKitStorage.withLock { ($0.common.attributedText, $0.textContainerInset) }
        if let text, text.length > 0 {
            var metrics = TextNodeSupport.baselineMetrics(of: text)
            if renderer.currentScaleFactor > 0, renderer.currentScaleFactor < 1 {
                metrics.ascender *= renderer.currentScaleFactor
                metrics.descender *= renderer.currentScaleFactor
            }
            style.ascender = metrics.ascender
            style.descender = metrics.descender
        }
        size.width += inset.left + inset.right
        size.height += inset.top + inset.bottom
        return CGSize(width: min(size.width, fitting.width), height: min(size.height, fitting.height))
    }

    nonisolated open override class var displayFunction: DisplayFunction? {
        .draw { TextKitNode.draw($0) }
    }

    nonisolated open override func drawParameters() -> (any Sendable)? {
        let tintColor = tintColor
        let bounds = threadSafeBounds
        let (followsTint, inset) = textKitStorage
            .withLock { ($0.common.textColorFollowsTintColor, $0.textContainerInset) }
        return DrawParameters(
            renderer: renderer(for: bounds, tintColor: followsTint ? tintColor : nil),
            bounds: bounds,
            textContainerInset: inset,
            backgroundColor: backgroundColor,
            isOpaque: isOpaque,
            contentsScale: contentsScaleForDisplay
        )
    }

    nonisolated open override func placeholderImage() -> UIImage? {
        let size = measuredSize
        guard size.width * size.height >= .ulpOfOne else { return nil }
        let (color, insets) = withCommonState { ($0.placeholderColor, $0.placeholderInsets) }
        let renderer = renderer(for: threadSafeBounds)
        let lineRects = Self.rects(renderer.firstVisibleRange, measureOption: .lineHeight, renderer: renderer)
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

    @MainActor open override func clearContents() {
        super.clearContents()
        invalidateRenderer()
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
        textKitStorage.withLock { body(&$0.common) }
    }

    nonisolated func invalidateTruncationText() {
        textKitStorage.withLock { $0.composedTruncationText = nil }
        setNeedsDisplay()
    }

    nonisolated func currentVisibleRange() -> NSRange {
        renderer(for: threadSafeBounds).firstVisibleRange
    }

    @MainActor func highlightOverlayRects(for range: NSRange) -> [CGRect] {
        let inset = textKitStorage.withLock { $0.textContainerInset }
        return rects(for: range, measureOption: .block).map { rect in
            CGRect(
                x: rect.origin.x,
                y: rect.origin.y,
                width: rect.width + inset.left + inset.right,
                height: rect.height + inset.top + inset.bottom
            )
        }
    }

    @MainActor func highlightableLink(at point: CGPoint) -> (inAdditionalTruncationMessage: Bool, link: TextLinkHit?) {
        let shouldHighlightLink = shouldHighlightLink
        return Self.resolve(linkSearch(at: point)) { hit in
            shouldHighlightLink?(hit, point) ?? true
        }
    }

    // MARK: - Internal

    struct DrawParameters: Sendable {
        var renderer: TextKitRenderer?
        var bounds: CGRect
        var textContainerInset: UIEdgeInsets
        var backgroundColor: UIColor?
        var isOpaque: Bool
        var contentsScale: CGFloat
    }

    struct GlyphCandidate {
        var distance: CGFloat
        var isInTruncationMessage: Bool
        var hits: [TextLinkHit]
    }

    nonisolated static func draw(_ context: DrawingContext) {
        guard let parameters = context.parameters as? DrawParameters, let renderer = parameters.renderer else { return }
        let bounds = parameters.bounds
        guard bounds.width > 0, bounds.height > 0, !context.isCancelled() else { return }
        let cgContext = context.cgContext
        let inset = parameters.textContainerInset

        cgContext.saveGState()
        cgContext.translateBy(x: inset.left, y: inset.top)
        if !context.isRasterizing, let backgroundColor = parameters.backgroundColor {
            cgContext.setFillColor(backgroundColor.cgColor)
            cgContext.setBlendMode(.copy)
            cgContext.fill(cgContext.boundingBoxOfClipPath)
            cgContext.setBlendMode(.normal)
        }
        renderer.draw(context: cgContext, bounds: bounds)
        cgContext.restoreGState()
    }

    nonisolated func rendererAttributes() -> TextKitAttributes {
        textKitStorage.withLock { Self.attributes(of: &$0, tintColor: nil) }
    }

    nonisolated func renderer(for bounds: CGRect) -> TextKitRenderer {
        renderer(for: bounds, tintColor: nil)
    }

    nonisolated func renderer(for bounds: CGRect, tintColor: UIColor?) -> TextKitRenderer {
        let (attributes, constrainedSize, cached) = textKitStorage.withLock { state in
            let attributes = Self.attributes(of: &state, tintColor: tintColor)
            let inset = state.textContainerInset
            let size = CGSize(
                width: max(bounds.width - inset.left - inset.right, 0),
                height: max(bounds.height - inset.top - inset.bottom, 0)
            )
            let cached = state.renderer.flatMap { $0.attributes == attributes && $0.constrainedSize == size ? $0 : nil }
            return (attributes, size, cached)
        }
        if let cached {
            return cached
        }
        let renderer = TextKitRenderer(attributes: attributes, constrainedSize: constrainedSize)
        textKitStorage.withLock { $0.renderer = renderer }
        return renderer
    }

    nonisolated static func attributes(of state: inout State, tintColor: UIColor?) -> TextKitAttributes {
        if state.composedTruncationText == nil {
            state.composedTruncationText = TextNodeSupport.composedTruncationText(
                truncation: state.common.truncationAttributedText,
                additionalMessage: state.common.additionalTruncationMessage,
                text: state.common.attributedText,
                cleansingCoreText: true
            )
        }
        return TextKitAttributes(
            attributedString: state.common.attributedText,
            truncationAttributedString: state.composedTruncationText,
            lineBreakMode: state.common.truncationMode,
            maximumNumberOfLines: state.lineLimit,
            exclusionPaths: state.exclusionPaths,
            shadowOffset: state.common.shadowOffset,
            shadowColor: state.common.shadowColor.map { UIColor(cgColor: $0) },
            shadowOpacity: state.common.shadowOpacity,
            shadowRadius: state.common.shadowRadius,
            pointSizeScaleFactors: state.common.pointSizeScaleFactors,
            tintColor: tintColor
        )
    }

    nonisolated func invalidateRenderer() {
        textKitStorage.withLock { $0.renderer = nil }
    }

    nonisolated func rects(for textRange: NSRange, measureOption: TextKitRendererMeasureOption) -> [CGRect] {
        Self.rects(textRange, measureOption: measureOption, renderer: renderer(for: threadSafeBounds))
    }

    nonisolated static func rects(
        _ textRange: NSRange,
        measureOption: TextKitRendererMeasureOption,
        renderer: TextKitRenderer
    ) -> [CGRect] {
        let shadowPadding = renderer.shadower.shadowPadding
        return renderer.rects(range: textRange, measureOption: measureOption).map {
            TextNodeSupport.adjust($0, forShadowPadding: shadowPadding)
        }
    }

    nonisolated func linkSearch(at point: CGPoint) -> [GlyphCandidate] {
        let renderer = renderer(for: threadSafeBounds)
        let (text, names) = withCommonState { ($0.attributedText, $0.linkAttributeNames) }
        guard let text else { return [] }
        let visibleRange = renderer.firstVisibleRange
        let clampedRange = NSIntersectionRange(visibleRange, text.fullRange)
        var candidates: [GlyphCandidate] = []
        renderer.enumerateTextIndexes(position: point) { characterIndex, glyphBoundingRect, _ in
            let distance = hypot(point.x - glyphBoundingRect.midX, point.y - glyphBoundingRect.midY)
            guard NSLocationInRange(characterIndex, visibleRange) else {
                candidates.append(GlyphCandidate(distance: distance, isInTruncationMessage: true, hits: []))
                return
            }
            var hits: [TextLinkHit] = []
            for name in names {
                var range = NSRange(location: 0, length: 0)
                guard let value = text.attributedString.attribute(
                    name,
                    at: characterIndex,
                    longestEffectiveRange: &range,
                    in: clampedRange
                ) else { continue }
                if NSMaxRange(range) > NSMaxRange(visibleRange) {
                    range.length = max(NSMaxRange(visibleRange) - range.location, 0)
                }
                hits.append(TextLinkHit(attributeName: name, value: value, range: range))
            }
            candidates.append(GlyphCandidate(distance: distance, isInTruncationMessage: false, hits: hits))
        }
        return candidates
    }

    nonisolated static func resolve(
        _ candidates: [GlyphCandidate],
        accepting accept: (TextLinkHit) -> Bool
    ) -> (inAdditionalTruncationMessage: Bool, link: TextLinkHit?) {
        var minimumGlyphDistance = CGFloat.greatestFiniteMagnitude
        var inTruncationMessage = false
        var link: TextLinkHit?
        for candidate in candidates {
            if candidate.distance >= minimumGlyphDistance {
                continue
            }
            if candidate.isInTruncationMessage {
                inTruncationMessage = true
            }
            if inTruncationMessage {
                continue
            }
            for hit in candidate.hits where accept(hit) {
                minimumGlyphDistance = candidate.distance
                link = hit
                break
            }
        }
        return (inTruncationMessage, link)
    }
}
