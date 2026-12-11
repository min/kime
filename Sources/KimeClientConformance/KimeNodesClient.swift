import AVFoundation
import Kime
import Synchronization
import UIKit

// Typical client use of KimeNodes from app code: a custom image loader and cache, a control node
// subclass with closure and target-action handling, a text node with link closures, an async
// image node created and loaded from a detached task, and a video node observed with the async API.
// Compiles under Swift 6 with no unsafe annotations and no pre-concurrency imports.

// MARK: - A custom image loader and cache

/// An in-memory image cache shared by every node, keyed by request (URL, size bucket, options).
final class MemoryImageCache: ImageCache {
    private let responses = Mutex<[ImageCacheKey: ImageResponse]>([:])

    func cachedImage(request: ImageRequest) async -> ImageResponse? {
        memoryCachedImage(request: request)
    }

    func memoryCachedImage(request: ImageRequest) -> ImageResponse? {
        guard var response = responses.withLock({ $0[request.cacheKey] }) else { return nil }
        response.source = .memoryCache
        return response
    }

    func store(response: ImageResponse, request: ImageRequest) {
        responses.withLock { $0[request.cacheKey] = response }
    }

    func clearFetchedImage(request: ImageRequest) {
        responses.withLock { $0[request.cacheKey] = nil }
    }
}

/// Downloads with `URLSession.bytes(from:)`, reporting progress and following the node's priority.
/// Task cancellation cancels the download; the node stores results in its cache.
struct StreamingImageLoader: ImageLoader {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        let clock = ContinuousClock()
        let start = clock.now
        let (bytes, response) = try await session.bytes(from: request.url)
        context.onPriorityChange { priority in
            bytes.task.priority = priority == .visible ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
        }
        let expected = max(response.expectedContentLength, 1)
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count % 16384 == 0 {
                context.report(event: .progress(value: Double(data.count) / Double(expected)))
            }
        }
        guard let image = UIImage(data: data) else {
            throw ImageLoadingError.undecodableData
        }
        // A real loader would downsample to `request.targetPixelSize` here.
        return ImageResponse(
            image: image,
            source: .network,
            dataSize: data.count,
            duration: start.duration(to: clock.now)
        )
    }
}

// MARK: - A control node subclass

/// A two-state switch drawn as a filled or hollow circle. Tracking toggles it and sends
/// `.valueChanged`.
final class ToggleNode: ControlNode {
    struct DrawParameters: Sendable {
        var isOn: Bool
        var color: UIColor
    }

    /// Read by `drawParameters()` off main, so it lives behind a Mutex.
    private let state = Mutex(false)

    nonisolated var isOn: Bool {
        get { state.withLock { $0 } }
        set {
            state.withLock { $0 = newValue }
            setNeedsDisplay()
        }
    }

    nonisolated override init() {
        super.init()
        isOpaque = false
        style.preferredSize = CGSize(width: 44, height: 44)
    }

    override class var displayFunction: DisplayFunction? {
        .draw { context in
            guard let parameters = context.parameters as? DrawParameters else { return }
            let rect = context.bounds.insetBy(dx: 4, dy: 4)
            context.cgContext.setStrokeColor(parameters.color.cgColor)
            context.cgContext.setFillColor(parameters.color.cgColor)
            context.cgContext.setLineWidth(2)
            if parameters.isOn {
                context.cgContext.fillEllipse(in: rect)
            } else {
                context.cgContext.strokeEllipse(in: rect)
            }
        }
    }

    override func drawParameters() -> (any Sendable)? {
        DrawParameters(isOn: isOn, color: .systemGreen)
    }

    override func endTracking(touch: UITouch?, event: UIEvent?) {
        super.endTracking(touch: touch, event: event)
        guard isTouchInside else { return }
        isOn.toggle()
        sendActions(events: .valueChanged, event: event)
    }
}

// MARK: - A text node with links

/// Opens tapped links; highlights only `.link` attributes whose value is a URL.
@MainActor final class LinkOpener {
    private(set) var openedURLs: [URL] = []

    func attach(to textNode: TextNode) {
        textNode.onLinkTap = { [weak self] match, _ in
            guard let url = match.value as? URL else { return }
            self?.openedURLs.append(url)
            UIApplication.shared.open(url)
        }
        textNode.shouldHighlightLink = { match, _ in
            match.value is URL
        }
        textNode.onTruncationTap = { [weak textNode] in
            textNode?.lineLimit = 0
        }
    }
}

/// Builds and measures a two-line text node with a link. Callable from any task.
func makeTermsNode() -> TextNode {
    let text = NSMutableAttributedString(
        string: "By continuing you accept the terms of service.",
        attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]
    )
    let range = (text.string as NSString).range(of: "terms of service")
    text.addAttribute(.link, value: URL(string: "https://example.com/terms")!, range: range)

    let node = TextNode()
    node.attributedText = AttributedText(attributedString: text)
    node.lineLimit = 2
    node.truncationAttributedText = AttributedText(string: "… more")
    node.highlightStyle = .light
    node.passesThroughNonLinkTouches = true
    // Measuring off main is allowed.
    _ = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 300, height: CGFloat.infinity)))
    return node
}

/// Creates the terms node off the main actor, then wires its link handlers.
@MainActor func showTerms(opener: LinkOpener) async -> TextNode {
    let node = await Task.detached { makeTermsNode() }.value
    opener.attach(to: node)
    if let hit = node.linkAttribute(point: CGPoint(x: 10, y: 10)) {
        node.highlightRange = hit.range
    }
    return node
}

// MARK: - An async image node driven from a detached task

/// A request option of this app: which avatar variant to load.
enum AvatarVariant: ImageRequestOption {
    typealias Value = String
}

/// Creates an avatar node and loads its image entirely off the main actor.
func loadAvatar(from url: URL, loader: StreamingImageLoader, cache: MemoryImageCache) async throws -> AsyncImageNode {
    try await Task.detached(priority: .userInitiated) {
        let node = AsyncImageNode(cache: cache, loader: loader)
        node.defaultImage = UIImage(systemName: "person.crop.circle")
        node.rendersProgressiveImages = false
        node.retryPolicy = .exponentialBackoff(maxAttempts: 2)
        // A per-node request hook: a signed variant for this avatar, part of the cache key.
        node.requestModifier = { request in
            request.options[AvatarVariant.self] = "round"
        }
        node.cornerRadius = 20
        node.style.preferredSize = CGSize(width: 40, height: 40)
        // Cancelling the calling task cancels the download.
        let image = try await node.loadImage(url: url)
        _ = image.size
        _ = node.currentImageQuality
        return node
    }.value
}

// MARK: - A screen using all of them

/// A view controller showing a toggle, the terms text, an avatar and a video.
final class NodesDemoViewController: UIViewController {
    private let cache = MemoryImageCache()
    private let loader = StreamingImageLoader()
    private let linkOpener = LinkOpener()
    private let toggle = ToggleNode()
    private let videoNode = VideoNode()
    private var observation: Task<Void, Never>?
    private var actionToken: ControlActionToken?
    private(set) var lastState: VideoNode.PlayerState = .unknown

    override func viewDidLoad() {
        super.viewDidLoad()
        ImageLoading.set(loader: loader, cache: cache)

        // Closure API.
        actionToken = toggle.add(events: .valueChanged) { [weak self] node, _ in
            guard let toggle = node as? ToggleNode else { return }
            self?.videoNode.isMuted = !toggle.isOn
        }
        // Target-action API (the target is a main-actor object, hence Sendable).
        toggle.add(target: self, action: #selector(toggleChanged(_:)), events: .valueChanged)
        view.add(subnode: toggle)

        videoNode.assetURL = URL(fileURLWithPath: "/tmp/demo.mp4")
        videoNode.loops = true
        videoNode.gravity = .resizeAspectFill
        view.add(subnode: videoNode)

        // Observe playback with the async API.
        observation = Task { [videoNode] in
            for await state in videoNode.playerStates {
                self.lastState = state
                if state == .finished {
                    break
                }
            }
        }

        Task {
            let terms = await showTerms(opener: linkOpener)
            view.add(subnode: terms)
            if let url = URL(string: "https://example.com/avatar.png"),
               let avatar = try? await loadAvatar(from: url, loader: loader, cache: cache) {
                view.add(subnode: avatar)
            }
            try? await videoNode.playWhenReady()
        }

        // Typed event stream.
        Task { [toggle] in
            for await event in toggle.events(matching: [.touchDown, .touchUpInside]) where event == .touchDown {
                toggle.isHighlighted = true
            }
        }
    }

    @objc private func toggleChanged(_ sender: Any) {
        if toggle.isOn {
            videoNode.play()
        } else {
            videoNode.pause()
        }
    }

    deinit {
        observation?.cancel()
    }
}
