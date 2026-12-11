@preconcurrency import AVFoundation
import KimeCore
import KimeDisplay
import KimeLayout
import os
import Synchronization
import UIKit

/// An async image node that plays video with `AVPlayer`, showing a video frame (or remote image) as placeholder.
open class VideoNode: AsyncImageNode {
    public enum PlayerState: Int, Sendable, Hashable {
        case unknown
        case initialLoading
        case readyToPlay
        case playbackLikelyToKeepUpButNotPlaying
        case playing
        case loading
        case paused
        case finished
    }

    // MARK: - Stored state

    struct State: Sendable {
        var assetURL: URL?
        var assetURLOfAsset: URL?
        var shouldBePlaying = false
        var autoplays = false
        var loops = false
        var isMuted = false
        var recoversFromStallAggressively = false
        var playerState: VideoNode.PlayerState = .unknown
        var periodicTimeObserverTimescale: Int32 = 10000
        var gravity: AVLayerVideoGravity = .resizeAspect
        var lastPlaybackTime: CMTime = .zero
        var stateContinuations: [UUID: AsyncStream<VideoNode.PlayerState>.Continuation] = [:]
        var playWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
        var cancelledPlayWaiters: Set<UUID> = []
        var playerNode: Node?
        var hasPlayer = false
        var hasAssetOrPlayer = false
        var notificationTasks: [Task<Void, Never>] = []
        var assetLoadTask: Task<Void, Never>?
        var placeholderTask: Task<Void, Never>?
        var applicationActiveTask: Task<Void, Never>?

        // Closure handlers (all invoked on @MainActor).
        var onStateChange: (@MainActor @Sendable (PlayerState, PlayerState) -> Void)?
        var shouldChangeState: (@MainActor @Sendable (PlayerState) -> Bool)?
        var onPlaybackTime: (@MainActor @Sendable (TimeInterval) -> Void)?
        var onPlaybackEnd: (@MainActor @Sendable () -> Void)?
        var onTap: (@MainActor @Sendable () -> Bool)?
        var onStall: (@MainActor @Sendable (TimeInterval) -> Void)?
        var onRecoverFromStall: (@MainActor @Sendable () -> Void)?
        var onStartInitialLoading: (@MainActor @Sendable () -> Void)?
        var onFinishInitialLoading: (@MainActor @Sendable () -> Void)?
        var onCurrentItemChange: (@MainActor @Sendable (AVPlayerItem) -> Void)?
        var onAssetLoadError: (@MainActor @Sendable (String, AVAsset, any Error) -> Void)?
    }

    nonisolated let videoStorage = Mutex(State())

    // Main-actor AVFoundation state and observers.
    var assetStorage: AVAsset?
    var videoCompositionStorage: AVVideoComposition?
    var audioMixStorage: AVAudioMix?
    var playerStorage: AVPlayer?
    var currentItemStorage: AVPlayerItem?
    var timeObserver: Any?
    var itemObservations: [NSKeyValueObservation] = []
    var playerObservations: [NSKeyValueObservation] = []
    var assetPlayabilityResult: (asset: AVAsset, result: Result<Bool, any Error>)?
    /// Decides whether an asset is playable (default: `try await asset.load(.isPlayable)`). Test seam.
    var assetPlayability: (@MainActor (AVAsset) async throws -> Bool)?

    nonisolated static let requestedKeys = ["playable"]

    // MARK: - Initialisation

    nonisolated public override init(cache: (any ImageCache)?, loader: any ImageLoader) {
        super.init(cache: cache, loader: loader)
        contentMode = .scaleAspectFit
        add(events: .touchUpInside) { node, _ in (node as? VideoNode)?.handleTap() }
        let weakSelf = WeakReference(self)
        let applicationActiveTask = Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                weakSelf.object?.handleApplicationDidBecomeActive()
            }
        }
        videoStorage.withLock { $0.applicationActiveTask = applicationActiveTask }
    }

    nonisolated public convenience init() {
        self.init(cache: ImageLoading.cache, loader: ImageLoading.loader)
    }

    deinit {
        let (continuations, waiters, tasks) = videoStorage.withLock { state in
            let continuations = Array(state.stateContinuations.values)
            let waiters = Array(state.playWaiters.values)
            let tasks = state.notificationTasks + [
                state.assetLoadTask,
                state.placeholderTask,
                state.applicationActiveTask,
            ].compactMap(\.self)
            state.stateContinuations = [:]
            state.playWaiters = [:]
            return (continuations, waiters, tasks)
        }
        for task in tasks {
            task.cancel()
        }
        for continuation in continuations {
            continuation.finish()
        }
        for waiter in waiters {
            waiter.resume(throwing: CancellationError())
        }
    }

    // MARK: - Handlers

    nonisolated public var onStateChange: (@MainActor @Sendable (PlayerState, PlayerState) -> Void)? {
        get { videoStorage.withLock { $0.onStateChange } }
        set { videoStorage.withLock { $0.onStateChange = newValue } }
    }

    nonisolated public var shouldChangeState: (@MainActor @Sendable (PlayerState) -> Bool)? {
        get { videoStorage.withLock { $0.shouldChangeState } }
        set { videoStorage.withLock { $0.shouldChangeState = newValue } }
    }

    nonisolated public var onPlaybackTime: (@MainActor @Sendable (TimeInterval) -> Void)? {
        get { videoStorage.withLock { $0.onPlaybackTime } }
        set {
            let hasPlayer = videoStorage.withLock { state -> Bool in
                state.onPlaybackTime = newValue
                return state.hasPlayer
            }
            guard hasPlayer else { return }
            MainThread.perform { [self] in updateTimeObserver() }
        }
    }

    nonisolated public var onPlaybackEnd: (@MainActor @Sendable () -> Void)? {
        get { videoStorage.withLock { $0.onPlaybackEnd } }
        set { videoStorage.withLock { $0.onPlaybackEnd = newValue } }
    }

    nonisolated public var onTap: (@MainActor @Sendable () -> Bool)? {
        get { videoStorage.withLock { $0.onTap } }
        set { videoStorage.withLock { $0.onTap = newValue } }
    }

    nonisolated public var onStall: (@MainActor @Sendable (TimeInterval) -> Void)? {
        get { videoStorage.withLock { $0.onStall } }
        set { videoStorage.withLock { $0.onStall = newValue } }
    }

    nonisolated public var onRecoverFromStall: (@MainActor @Sendable () -> Void)? {
        get { videoStorage.withLock { $0.onRecoverFromStall } }
        set { videoStorage.withLock { $0.onRecoverFromStall = newValue } }
    }

    nonisolated public var onStartInitialLoading: (@MainActor @Sendable () -> Void)? {
        get { videoStorage.withLock { $0.onStartInitialLoading } }
        set { videoStorage.withLock { $0.onStartInitialLoading = newValue } }
    }

    nonisolated public var onFinishInitialLoading: (@MainActor @Sendable () -> Void)? {
        get { videoStorage.withLock { $0.onFinishInitialLoading } }
        set { videoStorage.withLock { $0.onFinishInitialLoading = newValue } }
    }

    nonisolated public var onCurrentItemChange: (@MainActor @Sendable (AVPlayerItem) -> Void)? {
        get { videoStorage.withLock { $0.onCurrentItemChange } }
        set { videoStorage.withLock { $0.onCurrentItemChange = newValue } }
    }

    nonisolated public var onAssetLoadError: (@MainActor @Sendable (String, AVAsset, any Error) -> Void)? {
        get { videoStorage.withLock { $0.onAssetLoadError } }
        set { videoStorage.withLock { $0.onAssetLoadError = newValue } }
    }

    // MARK: - Asset and player

    @MainActor public var asset: AVAsset? {
        get {
            if let existing = assetStorage {
                return existing
            }
            if let pendingURL = videoStorage.withLock({ $0.assetURL }) {
                let created = AVURLAsset(url: pendingURL)
                assetStorage = created
                videoStorage.withLock { $0.hasAssetOrPlayer = true }
                return created
            }
            return nil
        }
        set {
            guard !Self.assetsAreEqual(newValue, assetStorage) else { return }
            setAndFetchAsset(newValue, url: nil)
        }
    }

    nonisolated public var assetURL: URL? {
        get { videoStorage.withLock { $0.assetURL ?? $0.assetURLOfAsset } }
        set {
            // Fast path off main before preload: defer `AVURLAsset(url:)` FigXPC IPC off the main thread.
            if !MainThread.isCurrent, !isPreloading {
                let handledOffMain = videoStorage.withLock { state -> Bool in
                    guard !state.hasAssetOrPlayer else { return false }
                    state.assetURL = newValue
                    return true
                }
                if handledOffMain {
                    return
                }
            }
            MainThread.perform { [self] in
                guard newValue != assetURL else { return }
                setAndFetchAsset(newValue.map { AVURLAsset(url: $0) }, url: newValue)
            }
        }
    }

    @MainActor public var videoComposition: AVVideoComposition? {
        get { videoCompositionStorage }
        set {
            videoCompositionStorage = newValue
            currentItemStorage?.videoComposition = newValue
        }
    }

    @MainActor public var audioMix: AVAudioMix? {
        get { audioMixStorage }
        set {
            audioMixStorage = newValue
            currentItemStorage?.audioMix = newValue
        }
    }

    @MainActor public var player: AVPlayer? {
        playerStorage
    }

    @MainActor public var currentItem: AVPlayerItem? {
        currentItemStorage
    }

    @MainActor public var playerLayer: AVPlayerLayer? {
        guard let playerNode, playerNode.isLoaded else { return nil }
        return playerNode.layer as? AVPlayerLayer
    }

    // MARK: - Playback

    @MainActor public func play() {
        guard isStateChangeValid(.playing) else { return }
        if playerStorage == nil {
            setNeedsPreload()
        }
        attachPlayerNodeIfNeeded()
        playerStorage?.play()
        shouldBePlaying = true
    }

    @MainActor public func playWhenReady() async throws {
        guard playerState != .playing else { return }
        let id = UUID()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    let cancelled = videoStorage.withLock { state -> Bool in
                        if state.cancelledPlayWaiters.remove(id) != nil {
                            return true
                        }
                        state.playWaiters[id] = continuation
                        return false
                    }
                    if cancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    play()
                    if playerState == .playing {
                        resumePlayWaiters(with: .success(()))
                    }
                }
            } onCancel: {
                let continuation = videoStorage.withLock { state -> CheckedContinuation<Void, any Error>? in
                    guard let continuation = state.playWaiters.removeValue(forKey: id) else {
                        state.cancelledPlayWaiters.insert(id)
                        return nil
                    }
                    return continuation
                }
                continuation?.resume(throwing: CancellationError())
            }
        } catch is CancellationError {
            videoStorage.withLock { _ = $0.cancelledPlayWaiters.remove(id) }
            pause()
            throw CancellationError()
        }
    }

    @MainActor public func pause() {
        guard isStateChangeValid(.paused) else { return }
        playerStorage?.pause()
        shouldBePlaying = false
    }

    @MainActor public var isPlaying: Bool {
        guard let player = playerStorage else { return false }
        return player.rate > 0 && player.error == nil
    }

    @MainActor public func resetToPlaceholder() {
        if let playerNode {
            playerNode.removeFromSupernode()
            self.playerNode = nil
        }
        playerStorage?.seek(to: .zero)
        pause()
    }

    nonisolated public var playerState: VideoNode.PlayerState {
        videoStorage.withLock { $0.playerState }
    }

    nonisolated public var playerStates: AsyncStream<VideoNode.PlayerState> {
        let (stream, continuation) = AsyncStream.makeStream(of: VideoNode.PlayerState.self)
        let id = UUID()
        let weakSelf = WeakReference(self)
        continuation.onTermination = { _ in
            weakSelf.object?.videoStorage.withLock { _ = $0.stateContinuations.removeValue(forKey: id) }
        }
        videoStorage.withLock { state in
            continuation.yield(state.playerState)
            state.stateContinuations[id] = continuation
        }
        return stream
    }

    nonisolated public var autoplays: Bool {
        get { videoStorage.withLock { $0.autoplays } }
        set { videoStorage.withLock { $0.autoplays = newValue } }
    }

    nonisolated public var loops: Bool {
        get { videoStorage.withLock { $0.loops } }
        set { videoStorage.withLock { $0.loops = newValue } }
    }

    nonisolated public var isMuted: Bool {
        get { videoStorage.withLock { $0.isMuted } }
        set {
            let hasPlayer = videoStorage.withLock { state -> Bool in
                state.isMuted = newValue
                return state.hasPlayer
            }
            guard hasPlayer else { return }
            MainThread.perform { [self] in playerStorage?.isMuted = isMuted }
        }
    }

    nonisolated public var recoversFromStallAggressively: Bool {
        get { videoStorage.withLock { $0.recoversFromStallAggressively } }
        set { videoStorage.withLock { $0.recoversFromStallAggressively = newValue } }
    }

    nonisolated public var periodicTimeObserverTimescale: Int32 {
        get { videoStorage.withLock { $0.periodicTimeObserverTimescale } }
        set { videoStorage.withLock { $0.periodicTimeObserverTimescale = newValue } }
    }

    nonisolated public var gravity: AVLayerVideoGravity {
        get { videoStorage.withLock { $0.gravity } }
        set {
            let (changed, hasPlayerNode) = videoStorage.withLock { state -> (Bool, Bool) in
                guard state.gravity != newValue else { return (false, false) }
                state.gravity = newValue
                return (true, state.playerNode != nil)
            }
            guard changed else { return }
            contentMode = Self.contentMode(for: newValue)
            guard hasPlayerNode else { return }
            MainThread.perform { [self] in playerLayer?.videoGravity = gravity }
        }
    }

    @MainActor public func placeholderImage(time: CMTime) async throws -> UIImage {
        guard let asset = assetStorage else { throw AVError(.noImageAtTime) }
        return try await Self.generateImage(of: asset, videoComposition: videoCompositionStorage, at: time)
    }

    // MARK: - Overrides

    @MainActor open override func layout() {
        super.layout()
        playerNode?.frame = bounds
    }

    nonisolated open override func size(fitting: CGSize) -> CGSize {
        var size = fitting
        if !size.width.isFinite || !size.height.isFinite
            || size.width >= .greatestFiniteMagnitude || size.height >= .greatestFiniteMagnitude {
            size = .zero
        }
        if let playerNode = videoStorage.withLock({ $0.playerNode }) {
            playerNode.style.preferredSize = size
            _ = playerNode.measure(sizeRange: SizeRange(min: .zero, max: size))
        }
        return size
    }

    @MainActor open override func didEnterPreload() {
        super.didEnterPreload()
        let pendingURL = videoStorage.withLock { $0.assetURL }
        guard assetStorage != nil || pendingURL != nil, playerState == .unknown else { return }

        setPlayerState(.loading)
        onStartInitialLoading?()

        let keys = Self.requestedKeys
        let customPlayability = assetPlayability
        let existingAsset = assetStorage
        let weakSelf = WeakReference(self)
        let task = Task { @MainActor in
            let asset: AVAsset
            let result: Result<Bool, any Error>
            if let existingAsset {
                asset = existingAsset
                result = await Self.evaluatePlayability(of: existingAsset, custom: customPlayability)
                guard !Task.isCancelled, let node = weakSelf.object, node.assetStorage === existingAsset else { return }
            } else if let pendingURL {
                // Create `AVURLAsset` and load playability off main so FigXPC IPC never stalls a 120 Hz frame.
                let loaded = await Task.detached(priority: .userInitiated) { () -> (
                    AVURLAsset,
                    Result<Bool, any Error>?
                ) in
                    let urlAsset = AVURLAsset(url: pendingURL)
                    guard customPlayability == nil else { return (urlAsset, nil) }
                    do {
                        return try await (urlAsset, .success(urlAsset.load(.isPlayable)))
                    } catch {
                        return (urlAsset, .failure(error))
                    }
                }.value
                guard !Task.isCancelled, let node = weakSelf.object,
                      node.videoStorage.withLock({ $0.assetURL }) == pendingURL else { return }
                asset = loaded.0
                node.assetStorage = loaded.0
                node.videoStorage.withLock {
                    $0.assetURLOfAsset = pendingURL
                    $0.hasAssetOrPlayer = true
                }
                if let loadedResult = loaded.1 {
                    result = loadedResult
                } else {
                    result = await Self.evaluatePlayability(of: loaded.0, custom: customPlayability)
                    guard !Task.isCancelled, node.assetStorage === loaded.0 else { return }
                }
            } else {
                return
            }
            guard !Task.isCancelled, let node = weakSelf.object else { return }
            node.videoStorage.withLock { $0.assetLoadTask = nil }
            node.assetPlayabilityResult = (asset, result)
            node.onFinishInitialLoading?()
            node.prepareToPlay(asset: asset, keys: keys)
        }
        replaceTask(\.assetLoadTask, with: task)
    }

    @MainActor open override func didExitPreload() {
        super.didExitPreload()
        replaceTask(\.assetLoadTask, with: nil)
        setPlayer(nil)
        setCurrentItem(nil)
        setPlayerState(.unknown)
    }

    @MainActor open override func didEnterVisible() {
        super.didEnterVisible()
        let (shouldPlay, lastPlaybackTime) = videoStorage.withLock {
            ($0.shouldBePlaying || $0.autoplays, $0.lastPlaybackTime)
        }
        guard shouldPlay else { return }
        if let player = playerStorage, lastPlaybackTime.isValid {
            player.seek(to: lastPlaybackTime)
        }
        play()
    }

    @MainActor open override func didExitVisible() {
        super.didExitVisible()
        guard shouldBePlaying else { return }
        pause()
        if let currentTime = playerStorage?.currentTime(), currentTime.isValid {
            videoStorage.withLock { $0.lastPlaybackTime = currentTime }
        }
        shouldBePlaying = true
    }

    // MARK: - Internal

    nonisolated var shouldBePlaying: Bool {
        get { videoStorage.withLock { $0.shouldBePlaying } }
        set { videoStorage.withLock { $0.shouldBePlaying = newValue } }
    }

    @MainActor var playerNode: Node? {
        get { videoStorage.withLock { $0.playerNode } }
        set {
            videoStorage.withLock { $0.playerNode = newValue }
            setNeedsLayout()
        }
    }

    @MainActor private func attachPlayerNodeIfNeeded() {
        guard playerNode == nil else { return }
        let node = makePlayerNode()
        playerNode = node
        add(subnode: node)
    }

    @MainActor func makePlayerNode() -> Node {
        let weakSelf = WeakReference(self)
        return Node(layerProvider: {
            let playerLayer = AVPlayerLayer()
            playerLayer.player = weakSelf.object?.player
            playerLayer.videoGravity = weakSelf.object?.gravity ?? .resizeAspect
            return playerLayer
        })
    }

    @MainActor func makePlayerItem() -> AVPlayerItem? {
        let playerItem: AVPlayerItem
        if let asset = assetStorage {
            playerItem = AVPlayerItem(asset: asset)
        } else if let assetURL = videoStorage.withLock({ $0.assetURL }) {
            playerItem = AVPlayerItem(url: assetURL)
            assetStorage = playerItem.asset
            videoStorage.withLock { $0.hasAssetOrPlayer = true }
        } else {
            return nil
        }
        playerItem.videoComposition = videoCompositionStorage
        playerItem.audioMix = audioMixStorage
        return playerItem
    }

    @MainActor func prepareToPlay(asset: AVAsset, keys: [String]) {
        func reportFailure(_ error: any Error) {
            Log.node.error("Asset loading failed with error: \(String(describing: error))")
            for key in keys {
                onAssetLoadError?(key, asset, error)
            }
        }

        let playable: Bool?
        if let cached = assetPlayabilityResult, cached.asset === asset {
            switch cached.result {
            case .success(let isPlayable): playable = isPlayable
            case .failure(let error):
                reportFailure(error)
                playable = false
            }
        } else {
            switch asset.status(of: .isPlayable) {
            case .loaded(let isPlayable): playable = isPlayable
            case .failed(let error):
                reportFailure(error)
                playable = false
            case .notYetLoaded, .loading: playable = nil
            }
        }
        if playable == false {
            Log.node.debug("Asset is not playable.")
            return
        }

        if let item = currentItemStorage, item.asset === assetStorage, playerStorage?.currentItem === item {
            return
        }
        guard let playerItem = makePlayerItem() else { return }
        setCurrentItem(playerItem)

        if let player = playerStorage {
            player.replaceCurrentItem(with: playerItem)
        } else {
            setPlayer(AVPlayer(playerItem: playerItem))
        }

        // Pre-attach the AVPlayerLayer host in preload for autoplaying videos to avoid a frame hitch on visibility.
        if autoplays {
            attachPlayerNodeIfNeeded()
        }

        onCurrentItemChange?(playerItem)
        if image == nil, url == nil {
            generatePlaceholderImage()
        }
    }

    @MainActor func setCurrentItem(_ item: AVPlayerItem?) {
        for observation in itemObservations {
            observation.invalidate()
        }
        itemObservations = []
        let oldTasks = videoStorage.withLock { state -> [Task<Void, Never>] in
            defer { state.notificationTasks = [] }
            return state.notificationTasks
        }
        for task in oldTasks {
            task.cancel()
        }

        currentItemStorage = item
        guard let item else { return }
        let weakSelf = WeakReference(self)
        itemObservations = Self.makeItemObservations(item, node: weakSelf)

        let center = NotificationCenter.default
        let ended = center.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item)
        let stalled = center.notifications(named: AVPlayerItem.playbackStalledNotification, object: item)
        let failed = center.notifications(named: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        videoStorage.withLock {
            $0.notificationTasks = [
                Self.observe(ended, item: item, node: weakSelf) { node, _ in node.handleDidPlayToEnd() },
                Self.observe(stalled, item: item, node: weakSelf) { node, _ in node.handleStall() },
                Self.observe(failed, item: item, node: weakSelf) { node, item in node.handleFailure(item.error) },
            ]
        }
    }

    @MainActor func setPlayer(_ player: AVPlayer?) {
        if let oldPlayer = playerStorage, let timeObserver {
            oldPlayer.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        for observation in playerObservations {
            observation.invalidate()
        }
        playerObservations = []

        playerStorage = player
        videoStorage.withLock {
            $0.hasPlayer = player != nil
            if player != nil {
                $0.hasAssetOrPlayer = true
            }
        }
        player?.isMuted = isMuted
        playerLayer?.player = player

        guard let player else { return }
        playerObservations = Self.makePlayerObservations(player, node: WeakReference(self))
        updateTimeObserver()
    }

    /// Registers the periodic time observer only while `onPlaybackTime` is installed.
    @MainActor func updateTimeObserver() {
        guard let player = playerStorage else { return }
        if onPlaybackTime != nil {
            guard timeObserver == nil else { return }
            let interval = CMTime(value: 1, timescale: periodicTimeObserverTimescale)
            timeObserver = Self.addPeriodicTimeObserver(to: player, interval: interval, node: WeakReference(self))
        } else if let existing = timeObserver {
            player.removeTimeObserver(existing)
            timeObserver = nil
        }
    }

    @MainActor func setVideoPlaceholderImage(_ image: UIImage?) {
        if image != nil {
            contentMode = Self.contentMode(for: gravity)
        }
        self.image = image
    }

    @MainActor func generatePlaceholderImage() {
        guard let asset = assetStorage else { return }
        let videoComposition = videoCompositionStorage
        let weakSelf = WeakReference(self)
        let task = Task { @MainActor in
            let image: UIImage
            do {
                image = try await Self.generateImage(of: asset, videoComposition: videoComposition, at: .zero)
            } catch {
                if !(error is CancellationError) {
                    Log.node.debug("Asset preview image generation failed with error: \(String(describing: error))")
                }
                return
            }
            guard !Task.isCancelled, let node = weakSelf.object,
                  Self.assetsAreEqual(node.assetStorage, asset) else { return }
            node.setVideoPlaceholderImage(image)
        }
        replaceTask(\.placeholderTask, with: task)
    }

    @MainActor func setPlayerState(_ state: VideoNode.PlayerState) {
        let oldState = playerState
        guard oldState != state else { return }
        onStateChange?(oldState, state)
        let continuations = videoStorage.withLock { storage in
            storage.playerState = state
            return Array(storage.stateContinuations.values)
        }
        for continuation in continuations {
            continuation.yield(state)
        }
        if state == .playing {
            resumePlayWaiters(with: .success(()))
        }
    }

    @MainActor func isStateChangeValid(_ state: VideoNode.PlayerState) -> Bool {
        shouldChangeState?(state) ?? true
    }

    @MainActor func handleItemStatusChange(_ status: AVPlayerItem.Status) {
        switch status {
        case .readyToPlay:
            if playerState != .playing {
                setPlayerState(.readyToPlay)
                if shouldBePlaying, isVisible {
                    play()
                }
            }
            if image == nil, url == nil {
                generatePlaceholderImage()
            }
        case .failed:
            handleFailure(currentItemStorage?.error)
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    @MainActor func handlePlaybackLikelyToKeepUpChange(_ likelyToKeepUp: Bool) {
        if likelyToKeepUp, playerState == .playing {
            return
        }
        if !likelyToKeepUp {
            setPlayerState(.loading)
        } else if playerState != .finished {
            setPlayerState(.playbackLikelyToKeepUpButNotPlaying)
        }
        if shouldBePlaying, recoversFromStallAggressively || likelyToKeepUp, isVisible {
            if playerState == .loading {
                onRecoverFromStall?()
            }
            play()
        }
    }

    @MainActor func handlePlaybackBufferEmptyChange(_ bufferEmpty: Bool) {
        if shouldBePlaying, bufferEmpty, isVisible {
            setPlayerState(.loading)
        }
    }

    @MainActor func handleRateChange(_ rate: Float) {
        if rate == 0 {
            if playerState == .playing {
                setPlayerState(.paused)
            }
        } else {
            setPlayerState(.playing)
        }
    }

    @MainActor func handleDidPlayToEnd() {
        setPlayerState(.finished)
        onPlaybackEnd?()
        if loops {
            playerStorage?.seek(to: .zero)
            play()
        } else {
            pause()
        }
    }

    @MainActor func handleStall() {
        setPlayerState(.loading)
        let seconds = (playerStorage?.currentItem?.currentTime()).map(CMTimeGetSeconds) ?? 0
        onStall?(seconds)
    }

    @MainActor func handleFailure(_ error: (any Error)?) {
        Log.node.error("Failed to play video: \(String(describing: error))")
        resumePlayWaiters(with: .failure(error ?? AVError(.unknown)))
    }

    @MainActor func handleApplicationDidBecomeActive() {
        if shouldBePlaying, isVisible {
            play()
        }
    }

    @MainActor func handlePeriodicTime(_ time: CMTime) {
        let seconds = CMTimeGetSeconds(time)
        guard seconds > 0 else { return }
        onPlaybackTime?(seconds)
    }

    @MainActor func handleTap() {
        if let onTap, onTap() {
            return
        }
        if shouldBePlaying {
            pause()
        } else {
            play()
        }
    }

    // MARK: - Helpers

    @MainActor private func replaceTask(
        _ keyPath: WritableKeyPath<State, Task<Void, Never>?>,
        with newTask: Task<Void, Never>?
    ) {
        let previous = videoStorage.withLock { state -> Task<Void, Never>? in
            defer { state[keyPath: keyPath] = newTask }
            return state[keyPath: keyPath]
        }
        previous?.cancel()
    }

    @MainActor private static func evaluatePlayability(
        of asset: AVAsset,
        custom: (@MainActor (AVAsset) async throws -> Bool)?
    ) async -> Result<Bool, any Error> {
        do {
            if let custom {
                return try await .success(custom(asset))
            }
            return try await .success(asset.load(.isPlayable))
        } catch {
            return .failure(error)
        }
    }

    @MainActor func resumePlayWaiters(with result: Result<Void, any Error>) {
        let waiters = videoStorage.withLock { state -> [CheckedContinuation<Void, any Error>] in
            defer { state.playWaiters = [:] }
            return Array(state.playWaiters.values)
        }
        for waiter in waiters {
            waiter.resume(with: result)
        }
    }

    @MainActor func setAndFetchAsset(_ asset: AVAsset?, url assetURL: URL?) {
        didExitPreload()
        setVideoPlaceholderImage(nil)
        let placeholderTask = videoStorage.withLock { state -> Task<Void, Never>? in
            defer { state.placeholderTask = nil }
            state.assetURL = assetURL
            state.assetURLOfAsset = (asset as? AVURLAsset)?.url
            state.hasAssetOrPlayer = asset != nil || playerStorage != nil
            return state.placeholderTask
        }
        placeholderTask?.cancel()
        assetStorage = asset
        assetPlayabilityResult = nil
        setNeedsPreload()
    }

    nonisolated static func assetsAreEqual(_ lhs: AVAsset?, _ rhs: AVAsset?) -> Bool {
        if lhs === rhs {
            return true
        }
        guard let lhs = lhs as? AVURLAsset, let rhs = rhs as? AVURLAsset else { return false }
        return lhs.url == rhs.url
    }

    nonisolated static func contentMode(for gravity: AVLayerVideoGravity) -> UIView.ContentMode {
        switch gravity {
        case .resizeAspectFill: .scaleAspectFill
        case .resize: .scaleToFill
        default: .scaleAspectFit
        }
    }

    @MainActor static func generateImage(
        of asset: AVAsset,
        videoComposition: AVVideoComposition?,
        at time: CMTime
    ) async throws -> UIImage {
        let visualTracks = try await asset.loadTracks(withMediaCharacteristic: .visual)
        guard !visualTracks.isEmpty else { throw AVError(.noImageAtTime) }
        try Task.checkCancellation()

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.videoComposition = videoComposition
        let cgImage = try await withTaskCancellationHandler {
            try await generator.image(at: time).image
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
        return UIImage(cgImage: cgImage)
    }

    nonisolated static func onMain(
        _ node: WeakReference<VideoNode>,
        _ body: @escaping @MainActor @Sendable (VideoNode) -> Void
    ) {
        MainThread.perform {
            guard let node = node.object else { return }
            body(node)
        }
    }

    nonisolated static func makeItemObservations(
        _ item: AVPlayerItem,
        node: WeakReference<VideoNode>
    ) -> [NSKeyValueObservation] {
        [
            item.observe(\.status, options: [.initial, .new]) { item, _ in
                let status = item.status
                onMain(node) {
                    if $0.currentItemStorage === item {
                        $0.handleItemStatusChange(status)
                    }
                }
            },
            item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { item, change in
                let value = change.newValue ?? item.isPlaybackLikelyToKeepUp
                onMain(node) {
                    if $0.currentItemStorage === item {
                        $0.handlePlaybackLikelyToKeepUpChange(value)
                    }
                }
            },
            item.observe(\.isPlaybackBufferEmpty, options: [.new]) { item, change in
                let value = change.newValue ?? item.isPlaybackBufferEmpty
                onMain(node) {
                    if $0.currentItemStorage === item {
                        $0.handlePlaybackBufferEmptyChange(value)
                    }
                }
            },
        ]
    }

    nonisolated static func makePlayerObservations(
        _ player: AVPlayer,
        node: WeakReference<VideoNode>
    ) -> [NSKeyValueObservation] {
        [
            player.observe(\.rate, options: [.new]) { player, change in
                let rate = change.newValue ?? player.rate
                onMain(node) {
                    if $0.playerStorage === player {
                        $0.handleRateChange(rate)
                    }
                }
            },
        ]
    }

    nonisolated static func observe(
        _ notifications: NotificationCenter.Notifications,
        item: AVPlayerItem,
        node: WeakReference<VideoNode>,
        handler: @escaping @MainActor @Sendable (VideoNode, AVPlayerItem) -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor in
            for await _ in notifications {
                guard let node = node.object, node.currentItemStorage === item else { continue }
                handler(node, item)
            }
        }
    }

    nonisolated static func addPeriodicTimeObserver(
        to player: AVPlayer,
        interval: CMTime,
        node: WeakReference<VideoNode>
    ) -> Any {
        player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            onMain(node) { $0.handlePeriodicTime(time) }
        }
    }
}
