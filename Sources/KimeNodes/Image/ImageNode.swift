import KimeCore
import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

// Locking: `imageStorage` is a leaf `Mutex`; never call DisplayNode API or an `open` member while holding it.

/// Transforms an image before display, given the node's traits. Identity distinguishes cache entries.
public struct ImageModification: Sendable, Hashable {
    public let id: UInt64
    public let transform: @Sendable (UIImage, TraitCollection) -> UIImage?

    public init(transform: @escaping @Sendable (UIImage, TraitCollection) -> UIImage?) {
        id = Self.counter.add(1, ordering: .relaxed).newValue
        self.transform = transform
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    private static let counter = Atomic<UInt64>(0)
}

/// The shared background colour for image and text placeholders.
let defaultPlaceholderColor = UIColor(white: 0.95, alpha: 1)

/// Draws an image cropped and scaled to its bounds. Supports template tinting, image modifications, and animation.
open class ImageNode: ControlNode {
    // MARK: - Stored state

    struct State: Sendable {
        var image: UIImage?
        var placeholderColor: UIColor? = defaultPlaceholderColor
        var isCropEnabled = true
        var forceUpscaling = false
        var regenerateFromImageAsset = false
        var forcedSize: CGSize = .zero
        var cropRect = CGRect(x: 0.5, y: 0.5, width: 0, height: 0)
        var cropDisplayBounds: CGRect = .zero
        var imageModification: ImageModification?
        var displayCompletions: [@MainActor @Sendable (_ cancelled: Bool) -> Void] = []
        var isDefaultFocusAppearance = true
        var weakCacheEntry: WeakMap<ContentsKey, UIImage>.Entry?

        // Animated image.
        var animatedImage: (any AnimatedImage)?
        var animatedImagePaused = false
        var animatedImageRunLoopMode: RunLoop.Mode = .common
        var lastSuccessfulFrameIndex = 0
        var playHead: CFTimeInterval = 0
        var playedLoops = 0
        var lastDisplayLinkFire: CFTimeInterval = 0
        var isDisplayLinkRunning = false
    }

    nonisolated let imageStorage = Mutex(State())
    var displayLink: CADisplayLink?
    var animatedFrameBuffer: AnimatedImageFrameBuffer?
    var debugLabelNode: TextNode?

    /// When true, image nodes show an overlay with the ratio of image pixels to drawn pixels. Default false.
    nonisolated public static var showsImageScalingOverlay: Bool {
        get { scalingOverlayFlag.load(ordering: .relaxed) }
        set { scalingOverlayFlag.store(newValue, ordering: .relaxed) }
    }

    nonisolated private static let scalingOverlayFlag = Atomic<Bool>(false)

    // MARK: - Initialisation

    nonisolated public override init() {
        super.init()
        withLock {
            contentsScale = ScreenScale.current
            contentMode = .scaleAspectFill
            isOpaque = false
            clipsToBounds = true
            // Explicit backgroundColor prevents UITableViewCell selection from making the subview opaque.
            backgroundColor = .clear
        }
    }

    // MARK: - Image

    nonisolated open var image: UIImage? {
        get { imageStorage.withLock { $0.image } }
        set { setImageInternal(newValue) }
    }

    nonisolated public var placeholderColor: UIColor? {
        get { imageStorage.withLock { $0.placeholderColor } }
        set {
            let changed = imageStorage.withLock { state -> Bool in
                guard state.placeholderColor != newValue else { return false }
                state.placeholderColor = newValue
                return true
            }
            if changed {
                placeholderEnabled = newValue != nil
            }
        }
    }

    nonisolated public var isCropEnabled: Bool {
        get { imageStorage.withLock { $0.isCropEnabled } }
        set { set(cropEnabled: newValue, recropImmediately: false, cropBounds: threadSafeBounds) }
    }

    nonisolated public func set(cropEnabled: Bool, recropImmediately: Bool, cropBounds: CGRect) {
        let image = imageStorage.withLock { state -> UIImage?? in
            guard state.isCropEnabled != cropEnabled else { return .none }
            state.isCropEnabled = cropEnabled
            state.cropDisplayBounds = cropBounds
            return .some(state.image)
        }
        guard case .some(.some) = image else { return }
        MainThread.perform {
            if recropImmediately {
                self.asyncLayer?.displayImmediately()
            } else {
                self.setNeedsDisplay()
            }
        }
    }

    nonisolated public var forceUpscaling: Bool {
        get { imageStorage.withLock { $0.forceUpscaling } }
        set { imageStorage.withLock { $0.forceUpscaling = newValue } }
    }

    nonisolated public var forcedSize: CGSize {
        get { imageStorage.withLock { $0.forcedSize } }
        set { imageStorage.withLock { $0.forcedSize = newValue } }
    }

    nonisolated public var cropRect: CGRect {
        get { imageStorage.withLock { $0.cropRect } }
        set {
            let image = imageStorage.withLock { state -> UIImage?? in
                guard state.cropRect != newValue else { return .none }
                state.cropRect = newValue
                return .some(state.image)
            }
            guard case .some(let image) = image else { return }
            let boundsSize = threadSafeBounds.size
            let imageSize = image?.size ?? .zero
            let isCroppingImage = boundsSize.width < imageSize.width || boundsSize.height < imageSize.height
            MainThread.perform {
                if self.isLoaded, self.contentMode == .scaleAspectFill, isCroppingImage {
                    self.setNeedsDisplay()
                }
            }
        }
    }

    nonisolated public var imageModification: ImageModification? {
        get { imageStorage.withLock { $0.imageModification } }
        set { imageStorage.withLock { $0.imageModification = newValue } }
    }

    nonisolated public func setNeedsDisplay(completion: (@MainActor @Sendable (Bool) -> Void)?) {
        if isDisplaySuspended {
            if let completion {
                MainThread.perform { completion(true) }
            }
            return
        }
        if let completion {
            imageStorage.withLock { $0.displayCompletions.append(completion) }
        }
        setNeedsDisplay()
    }

    nonisolated public func redisplay() async -> Bool {
        guard image != nil else { return false }
        let once = ResumeOnce<Bool>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.install(continuation)
                setNeedsDisplay { cancelled in once.resume(returning: !cancelled) }
            }
        } onCancel: {
            once.resume(returning: false)
        }
    }

    nonisolated public var isDefaultFocusAppearance: Bool {
        get { imageStorage.withLock { $0.isDefaultFocusAppearance } }
        set { imageStorage.withLock { $0.isDefaultFocusAppearance = newValue } }
    }

    // MARK: - Animated image

    nonisolated public var animatedImage: (any AnimatedImage)? {
        get { imageStorage.withLock { $0.animatedImage } }
        set { setAnimatedImageInternal(newValue) }
    }

    nonisolated public var animatedImagePaused: Bool {
        get { imageStorage.withLock { $0.animatedImagePaused } }
        set { setAnimatedImagePausedInternal(newValue) }
    }

    nonisolated public var animatedImageRunLoopMode: RunLoop.Mode {
        get { imageStorage.withLock { $0.animatedImageRunLoopMode } }
        set { setAnimatedImageRunLoopModeInternal(newValue) }
    }

    nonisolated open func animatedImageDidChange(
        current: (any AnimatedImage)?,
        previous: (any AnimatedImage)?
    ) {}

    // MARK: - Overrides

    nonisolated open override func size(fitting: CGSize) -> CGSize {
        imageStorage.withLock { $0.image }?.size ?? super.size(fitting: fitting)
    }

    nonisolated open override func placeholderImage() -> UIImage? {
        let size = measuredSize
        guard size.width * size.height >= .ulpOfOne else { return nil }
        let traits = traitCollection
        let color = imageStorage.withLock { $0.placeholderColor }
        return NodeGraphics.makeImage(traitCollection: traits, size: size, opaque: false, scale: 1) { _ in
            color?.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
        }
    }

    nonisolated open override class var displayFunction: DisplayFunction? {
        .image { ImageNode.displayImage(with: $0 as? DrawParameters, isCancelled: $1) }
    }

    nonisolated open override func drawParameters() -> (any Sendable)? {
        let base = captureImageDrawState()
        let (image, regenerate, state) = imageStorage.withLock { state -> (UIImage?, Bool, State) in
            let regenerate = state.regenerateFromImageAsset && state.image != nil
            if regenerate {
                state.regenerateFromImageAsset = false
            }
            var copy = state
            copy.displayCompletions = []
            copy.weakCacheEntry = nil
            return (state.image, regenerate, copy)
        }

        var drawImage = image
        if regenerate, let image {
            let style = UIUserInterfaceStyle(rawValue: base.traits.userInterfaceStyle.rawValue) ?? .unspecified
            if let generated = image.imageAsset?.image(with: UITraitCollection(userInterfaceStyle: style)) {
                drawImage = generated
            }
        }

        return DrawParameters(
            image: drawImage,
            isOpaque: base.isOpaque,
            bounds: base.bounds,
            contentsScale: base.contentsScale,
            backgroundColor: base.backgroundColor,
            tintColor: base.tintColor,
            contentMode: base.contentMode,
            isCropEnabled: state.isCropEnabled,
            forceUpscaling: state.forceUpscaling,
            forcedSize: state.forcedSize,
            cropRect: state.cropRect,
            cropDisplayBounds: state.cropDisplayBounds,
            imageModification: state.imageModification,
            willDisplayNodeContent: base.willDisplay,
            didDisplayNodeContent: base.didDisplay,
            traitCollection: base.traits,
            didDraw: { [weak self] entry in self?.imageStorage.withLock { $0.weakCacheEntry = entry } }
        )
    }

    @MainActor open override func displayDidFinish() {
        super.displayDidFinish()
        let (image, completions) = imageStorage.withLock { state -> (UIImage?, [@MainActor @Sendable (Bool) -> Void]) in
            guard state.image != nil else { return (nil, []) }
            defer { state.displayCompletions = [] }
            return (state.image, state.displayCompletions)
        }

        if let debugLabelNode, let image {
            let imagePixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            let scale = contentsScale
            let boundsPixels = CGSize(
                width: (bounds.width * scale).rounded(.down),
                height: (bounds.height * scale).rounded(.down)
            )
            let ratio = (imagePixels.width * imagePixels.height) / (boundsPixels.width * boundsPixels.height)
            if ratio != 1 {
                debugLabelNode.attributedText = AttributedText(
                    string: String(format: "%.2fx", ratio),
                    attributes: Self.debugLabelAttributes
                )
                debugLabelNode.isHidden = false
            } else {
                debugLabelNode.isHidden = true
                debugLabelNode.attributedText = nil
            }
        }

        for completion in completions {
            completion(false)
        }
    }

    @MainActor open override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplayOnTemplatedImages()
    }

    @MainActor open override func didEnterHierarchy() {
        super.didEnterHierarchy()
        setNeedsDisplayOnTemplatedImages()
    }

    @MainActor open override func clearContents() {
        super.clearContents()
        let entry = imageStorage.withLock { state -> WeakMap<ContentsKey, UIImage>.Entry? in
            defer { state.weakCacheEntry = nil }
            return state.weakCacheEntry
        }
        withExtendedLifetime(entry) {}
    }

    @MainActor open override func didEnterVisible() {
        super.didEnterVisible()
        animatedImageDidEnterVisibleState()
    }

    @MainActor open override func didExitVisible() {
        super.didExitVisible()
        stopAnimating()
    }

    @MainActor open override func didExitDisplay() {
        let isAnimatedImage = animatedImage != nil
        super.didExitDisplay()
        if isAnimatedImage {
            contents = nil
            applyCoverImage(nil)
        }
    }

    @MainActor open override func layout() {
        super.layout()
        if let debugLabelNode {
            let boundsSize = bounds.size
            let labelSize = debugLabelNode.measure(sizeRange: SizeRange(min: .zero, max: boundsSize)).size
            debugLabelNode.frame = CGRect(
                x: boundsSize.width - labelSize.width,
                y: boundsSize.height - labelSize.height,
                width: labelSize.width,
                height: labelSize.height
            )
        }
    }

    nonisolated open override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        let style = traitCollection.userInterfaceStyle
        imageStorage.withLock { state in
            if state.image != nil, style != previous.userInterfaceStyle {
                state.regenerateFromImageAsset = true
            }
        }
    }

    nonisolated open override var defaultAccessibilityLabel: String? {
        guard let image = imageStorage.withLock({ $0.image }), MainThread.isCurrent else { return nil }
        return MainActor.assumeIsolated { image.accessibilityLabel }
    }

    nonisolated open override var defaultAccessibilityTraits: UIAccessibilityTraits {
        .image
    }

    #if os(tvOS)
        @MainActor open override func didLoad() {
            super.didLoad()
        }
    #endif

    // MARK: - Internal

    nonisolated func setImageInternal(_ image: UIImage?) {
        let oldSize = imageStorage.withLock { state -> CGSize? in
            guard state.image !== image else { return nil }
            let oldSize = state.image?.size ?? .zero
            state.image = image
            return oldSize
        }
        guard let oldSize else { return }

        if oldSize != (image?.size ?? .zero) {
            invalidateLayout()
            setNeedsLayout()
        }

        if image != nil {
            setNeedsDisplay()
            if Self.showsImageScalingOverlay {
                DispatchQueue.main.async {
                    guard self.debugLabelNode == nil else { return }
                    let debugLabelNode = TextNode()
                    debugLabelNode.isLayerBacked = true
                    self.debugLabelNode = debugLabelNode
                    self.add(subnode: debugLabelNode)
                }
            }
        } else {
            contents = nil
        }
    }

    nonisolated func applyCoverImage(_ coverImage: UIImage?) {
        if !imageStorage.withLock({ $0.isDisplayLinkRunning }) {
            setImageInternal(coverImage)
        }
    }

    nonisolated func setNeedsDisplayOnTemplatedImages() {
        if imageStorage.withLock({ $0.image?.renderingMode == .alwaysTemplate }) {
            setNeedsDisplay()
        }
    }

    nonisolated static var debugLabelAttributes: [NSAttributedString.Key: Any] {
        [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.red]
    }
}
