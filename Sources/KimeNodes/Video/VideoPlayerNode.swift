#if os(iOS) // upstream ASVideoPlayerNode is iOS-only (UISlider is unavailable on tvOS)
    import AVFoundation
    import KimeCore
    import KimeDisplay
    import KimeLayout
    import KimeText
    import Synchronization
    import UIKit

    /// Visual styling and control selection for a `VideoPlayerNode`.
    public struct VideoPlayerAppearance: Sendable {
        public var controls: [VideoPlayerNode.ControlType]
        public var scrubberMinimumTrackTint: UIColor?
        public var scrubberMaximumTrackTint: UIColor?
        public var scrubberThumbTint: UIColor?
        public var scrubberThumbImage: UIImage?
        public var spinnerTint: UIColor?
        public var spinnerStyle: UIActivityIndicatorView.Style
        public var playbackButtonTint: UIColor?
        public var fullScreenButtonImage: UIImage?
        public var timeLabelAttributes: (@MainActor @Sendable (VideoPlayerNode.ControlType)
            -> [NSAttributedString.Key: Any]?)?
        public var timeFormatter: (@MainActor @Sendable (VideoPlayerNode.ControlType, CMTime) -> String?)?

        public init(
            controls: [VideoPlayerNode.ControlType] = [.playbackButton, .elapsedText, .scrubber, .durationText],
            scrubberMinimumTrackTint: UIColor? = nil,
            scrubberMaximumTrackTint: UIColor? = nil,
            scrubberThumbTint: UIColor? = nil,
            scrubberThumbImage: UIImage? = nil,
            spinnerTint: UIColor? = nil,
            spinnerStyle: UIActivityIndicatorView.Style = .large,
            playbackButtonTint: UIColor? = nil,
            fullScreenButtonImage: UIImage? = nil,
            timeLabelAttributes: (@MainActor @Sendable (VideoPlayerNode.ControlType)
                -> [NSAttributedString.Key: Any]?)? = nil,
            timeFormatter: (@MainActor @Sendable (VideoPlayerNode.ControlType, CMTime) -> String?)? = nil
        ) {
            self.controls = controls
            self.scrubberMinimumTrackTint = scrubberMinimumTrackTint
            self.scrubberMaximumTrackTint = scrubberMaximumTrackTint
            self.scrubberThumbTint = scrubberThumbTint
            self.scrubberThumbImage = scrubberThumbImage
            self.spinnerTint = spinnerTint
            self.spinnerStyle = spinnerStyle
            self.playbackButtonTint = playbackButtonTint
            self.fullScreenButtonImage = fullScreenButtonImage
            self.timeLabelAttributes = timeLabelAttributes
            self.timeFormatter = timeFormatter
        }
    }

    /// A video node with playback controls and a loading spinner.
    open class VideoPlayerNode: Node {
        public enum ControlType: Int, Sendable, Hashable, CaseIterable {
            case playbackButton
            case elapsedText
            case durationText
            case scrubber
            case fullScreenButton
            case flexGrowSpacer

            public var key: String {
                switch self {
                case .playbackButton: "playbackButton"
                case .elapsedText: "elapsedText"
                case .durationText: "durationText"
                case .scrubber: "scrubber"
                case .fullScreenButton: "fullScreenButton"
                case .flexGrowSpacer: "flexGrowSpacer"
                }
            }
        }

        public struct ControlUpdate: Sendable, Hashable {
            public var playbackButtonType: VideoPlaybackButtonNode.ButtonType?
            public var showsSpinner: Bool?
            public var updatesDuration: Bool

            public init(
                playbackButtonType: VideoPlaybackButtonNode.ButtonType? = nil,
                showsSpinner: Bool? = nil,
                updatesDuration: Bool = false
            ) {
                self.playbackButtonType = playbackButtonType
                self.showsSpinner = showsSpinner
                self.updatesDuration = updatesDuration
            }
        }

        // MARK: - Stored state

        struct State: Sendable {
            var appearance = VideoPlayerAppearance()
            var customControls: (@MainActor @Sendable (VideoPlayerNode) -> [String: Node])?
            var controlsLayout: (@MainActor @Sendable ([String: Node], CGSize) -> (any LayoutContainer)?)?
            var onTap: (@MainActor @Sendable () -> Bool)?
            var onFullScreenTap: (@MainActor @Sendable (ButtonNode) -> Void)?
            var onStateChange: (@MainActor @Sendable (VideoNode.PlayerState, VideoNode.PlayerState) -> Void)?
            var shouldChangeState: (@MainActor @Sendable (VideoNode.PlayerState) -> Bool)?
            var onPlaybackTime: (@MainActor @Sendable (CMTime) -> Void)?
            var onPlaybackEnd: (@MainActor @Sendable () -> Void)?
            var onCurrentItemChange: (@MainActor @Sendable (AVPlayerItem) -> Void)?
            var onStall: (@MainActor @Sendable (TimeInterval) -> Void)?
            var onStartInitialLoading: (@MainActor @Sendable () -> Void)?
            var onFinishInitialLoading: (@MainActor @Sendable () -> Void)?
            var onRecoverFromStall: (@MainActor @Sendable () -> Void)?
            var controlsDisabled = false
            var isSeeking = false
            var duration: CMTime = .zero
            var defaultControlsColor: UIColor = .white
            var layoutSnapshot = LayoutSnapshot()
        }

        struct LayoutSnapshot: Sendable {
            var controls: [Node] = []
            var scrubber: Node?
            var spinner: Node?
            var customLayout: (maximumSize: CGSize, spec: any LayoutContainer)?
        }

        nonisolated let playerNodeStorage = Mutex(State())
        nonisolated public let videoNode: VideoNode

        // Main-actor control nodes.
        var cachedControls: [String: Node] = [:]
        var playbackButtonNode: VideoPlaybackButtonNode?
        var fullScreenButtonNode: ButtonNode?
        var elapsedTextNode: TextNode?
        var durationTextNode: TextNode?
        var scrubberNode: Node?
        var spinnerNode: Node?
        var flexGrowSpacerNode: Node?
        var pendingAsset: AVAsset?

        // MARK: - Initialisation

        nonisolated public override init() {
            videoNode = VideoNode()
            super.init()
            add(subnode: videoNode)
            wireVideoNodeHandlers()
        }

        nonisolated public convenience init(url: URL) {
            self.init()
            assetURL = url
        }

        @MainActor public convenience init(
            asset: AVAsset,
            videoComposition: AVVideoComposition? = nil,
            audioMix: AVAudioMix? = nil
        ) {
            self.init()
            pendingAsset = asset
            videoNode.videoComposition = videoComposition
            videoNode.audioMix = audioMix
        }

        nonisolated private func wireVideoNodeHandlers() {
            let weakSelf = WeakReference(self)
            videoNode.onStateChange = { previousState, newState in
                weakSelf.object?.videoNodeWillChangePlayerState(previousState, to: newState)
            }
            videoNode.shouldChangeState = { state in
                weakSelf.object?.shouldChangeState?(state) ?? true
            }
            videoNode.onPlaybackTime = { timeInterval in
                weakSelf.object?.videoNodeDidPlayToTimeInterval(timeInterval)
            }
            videoNode.onPlaybackEnd = {
                weakSelf.object?.onPlaybackEnd?()
            }
            videoNode.onTap = {
                weakSelf.object?.videoNodeWasTapped()
                return true
            }
            videoNode.onCurrentItemChange = { item in
                weakSelf.object?.onCurrentItemChange?(item)
            }
            videoNode.onStall = { timeInterval in
                weakSelf.object?.onStall?(timeInterval)
            }
            videoNode.onStartInitialLoading = {
                weakSelf.object?.onStartInitialLoading?()
            }
            videoNode.onFinishInitialLoading = {
                weakSelf.object?.onFinishInitialLoading?()
            }
            videoNode.onRecoverFromStall = {
                weakSelf.object?.onRecoverFromStall?()
            }
        }

        // MARK: - Appearance & handlers

        nonisolated public var appearance: VideoPlayerAppearance {
            get { playerNodeStorage.withLock { $0.appearance } }
            set {
                playerNodeStorage.withLock { state in
                    state.appearance = newValue
                    state.layoutSnapshot.customLayout = nil
                }
                rebuildControlsIfLoaded()
            }
        }

        nonisolated public var customControls: (@MainActor @Sendable (VideoPlayerNode) -> [String: Node])? {
            get { playerNodeStorage.withLock { $0.customControls } }
            set {
                playerNodeStorage.withLock { state in
                    state.customControls = newValue
                    state.layoutSnapshot.customLayout = nil
                }
                rebuildControlsIfLoaded()
            }
        }

        nonisolated public var controlsLayout: (@MainActor @Sendable ([String: Node], CGSize)
            -> (any LayoutContainer)?)? {
            get { playerNodeStorage.withLock { $0.controlsLayout } }
            set {
                playerNodeStorage.withLock { state in
                    state.controlsLayout = newValue
                    state.layoutSnapshot.customLayout = nil
                }
                setNeedsLayout()
            }
        }

        nonisolated public var onTap: (@MainActor @Sendable () -> Bool)? {
            get { playerNodeStorage.withLock { $0.onTap } }
            set { playerNodeStorage.withLock { $0.onTap = newValue } }
        }

        nonisolated public var onFullScreenTap: (@MainActor @Sendable (ButtonNode) -> Void)? {
            get { playerNodeStorage.withLock { $0.onFullScreenTap } }
            set { playerNodeStorage.withLock { $0.onFullScreenTap = newValue } }
        }

        nonisolated public var onStateChange: (@MainActor @Sendable (VideoNode.PlayerState, VideoNode.PlayerState)
            -> Void)? {
            get { playerNodeStorage.withLock { $0.onStateChange } }
            set { playerNodeStorage.withLock { $0.onStateChange = newValue } }
        }

        nonisolated public var shouldChangeState: (@MainActor @Sendable (VideoNode.PlayerState) -> Bool)? {
            get { playerNodeStorage.withLock { $0.shouldChangeState } }
            set { playerNodeStorage.withLock { $0.shouldChangeState = newValue } }
        }

        nonisolated public var onPlaybackTime: (@MainActor @Sendable (CMTime) -> Void)? {
            get { playerNodeStorage.withLock { $0.onPlaybackTime } }
            set { playerNodeStorage.withLock { $0.onPlaybackTime = newValue } }
        }

        nonisolated public var onPlaybackEnd: (@MainActor @Sendable () -> Void)? {
            get { playerNodeStorage.withLock { $0.onPlaybackEnd } }
            set { playerNodeStorage.withLock { $0.onPlaybackEnd = newValue } }
        }

        nonisolated public var onCurrentItemChange: (@MainActor @Sendable (AVPlayerItem) -> Void)? {
            get { playerNodeStorage.withLock { $0.onCurrentItemChange } }
            set { playerNodeStorage.withLock { $0.onCurrentItemChange = newValue } }
        }

        nonisolated public var onStall: (@MainActor @Sendable (TimeInterval) -> Void)? {
            get { playerNodeStorage.withLock { $0.onStall } }
            set { playerNodeStorage.withLock { $0.onStall = newValue } }
        }

        nonisolated public var onStartInitialLoading: (@MainActor @Sendable () -> Void)? {
            get { playerNodeStorage.withLock { $0.onStartInitialLoading } }
            set { playerNodeStorage.withLock { $0.onStartInitialLoading = newValue } }
        }

        nonisolated public var onFinishInitialLoading: (@MainActor @Sendable () -> Void)? {
            get { playerNodeStorage.withLock { $0.onFinishInitialLoading } }
            set { playerNodeStorage.withLock { $0.onFinishInitialLoading = newValue } }
        }

        nonisolated public var onRecoverFromStall: (@MainActor @Sendable () -> Void)? {
            get { playerNodeStorage.withLock { $0.onRecoverFromStall } }
            set { playerNodeStorage.withLock { $0.onRecoverFromStall = newValue } }
        }

        nonisolated private func rebuildControlsIfLoaded() {
            MainThread.perform { [self] in
                guard isLoaded else { return }
                removeControls()
                createControls()
            }
        }

        // MARK: - Configuration

        nonisolated public var duration: CMTime {
            playerNodeStorage.withLock { $0.duration }
        }

        nonisolated public var controlsDisabled: Bool {
            get { playerNodeStorage.withLock { $0.controlsDisabled } }
            set {
                let changed = playerNodeStorage.withLock { state -> Bool in
                    guard state.controlsDisabled != newValue else { return false }
                    state.controlsDisabled = newValue
                    return true
                }
                guard changed else { return }
                MainThread.perform { [self] in
                    if newValue {
                        if !cachedControls.isEmpty {
                            removeControls()
                        }
                    } else {
                        createControls()
                    }
                }
            }
        }

        nonisolated public var autoplays: Bool {
            get { videoNode.autoplays }
            set { videoNode.autoplays = newValue }
        }

        nonisolated public var loops: Bool {
            get { videoNode.loops }
            set { videoNode.loops = newValue }
        }

        nonisolated public var isMuted: Bool {
            get { videoNode.isMuted }
            set { videoNode.isMuted = newValue }
        }

        nonisolated public var playerState: VideoNode.PlayerState {
            videoNode.playerState
        }

        nonisolated public var recoversFromStallAggressively: Bool {
            get { videoNode.recoversFromStallAggressively }
            set { videoNode.recoversFromStallAggressively = newValue }
        }

        nonisolated public var placeholderImageURL: URL? {
            get { videoNode.url }
            set { videoNode.url = newValue }
        }

        @MainActor public var asset: AVAsset? {
            get { pendingAsset ?? videoNode.asset }
            set {
                pendingAsset = nil
                if isPreloading {
                    videoNode.asset = newValue
                } else {
                    pendingAsset = newValue
                }
            }
        }

        nonisolated public var assetURL: URL? {
            get { videoNode.assetURL }
            set { videoNode.assetURL = newValue }
        }

        nonisolated public var periodicTimeObserverTimescale: Int32 {
            get { videoNode.periodicTimeObserverTimescale }
            set { videoNode.periodicTimeObserverTimescale = newValue }
        }

        nonisolated public var gravity: AVLayerVideoGravity {
            get { videoNode.gravity }
            set { videoNode.gravity = newValue }
        }

        // MARK: - Playback

        @MainActor public func seek(percentComplete: CGFloat) {
            let seconds = CMTimeGetSeconds(duration) * Double(percentComplete) / 100
            updateElapsedTimeLabel(seconds)
            videoNode.player?.seek(to: CMTime(
                seconds: seconds,
                preferredTimescale: videoNode.periodicTimeObserverTimescale
            ))
            if videoNode.playerState != .playing {
                togglePlayPause()
            }
        }

        @MainActor public func play() {
            videoNode.play()
        }

        @MainActor public func pause() {
            videoNode.pause()
        }

        @MainActor public var isPlaying: Bool {
            videoNode.isPlaying
        }

        @MainActor public func resetToPlaceholder() {
            videoNode.resetToPlaceholder()
        }

        // MARK: - State machine

        nonisolated public static func controlStateTransition(
            previous: VideoNode.PlayerState,
            current: VideoNode.PlayerState
        ) -> ControlUpdate {
            switch current {
            case .readyToPlay: ControlUpdate(playbackButtonType: nil, showsSpinner: false, updatesDuration: true)
            case .playing: ControlUpdate(playbackButtonType: .pause, showsSpinner: false)
            case .playbackLikelyToKeepUpButNotPlaying: ControlUpdate(playbackButtonType: nil, showsSpinner: false)
            case .paused: ControlUpdate(playbackButtonType: .play, showsSpinner: false)
            case .loading, .initialLoading: ControlUpdate(playbackButtonType: .play, showsSpinner: true)
            case .unknown, .finished: ControlUpdate(playbackButtonType: .play, showsSpinner: nil)
            }
        }

        nonisolated public static func defaultTimeString(
            time: CMTime,
            type: VideoPlayerNode.ControlType
        ) -> String {
            guard time.isValid else { return "00:00" }
            let seconds = CMTimeGetSeconds(time)
            let total = seconds.isFinite && seconds > 0 ? Int(seconds) : 0
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            let secs = total % 60
            return hours > 0 ? String(format: "%i:%02i:%02i", hours, minutes, secs)
                : String(format: "%02i:%02i", minutes, secs)
        }

        // MARK: - Overrides

        @MainActor open override func didLoad() {
            super.didLoad()
            createControls()
        }

        @MainActor open override func didEnterPreload() {
            super.didEnterPreload()
            if let asset = pendingAsset {
                pendingAsset = nil
                if videoNode.asset !== asset {
                    videoNode.asset = asset
                }
            }
        }

        nonisolated open override var supportsLayerBacking: Bool {
            false
        }

        nonisolated open override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
            var maxSize = sizeRange.max
            if !maxSize.width.isFinite || !maxSize.height.isFinite
                || maxSize.width >= .greatestFiniteMagnitude || maxSize.height >= .greatestFiniteMagnitude {
                maxSize = .zero
            }
            videoNode.style.preferredSize = maxSize

            let controlsSpec: any LayoutContainer
            let spinner: Node?
            if MainThread.isCurrent {
                (controlsSpec, spinner) = MainActor.assumeIsolated {
                    (controlsLayoutSpec(maximumSize: maxSize), spinnerNode)
                }
            } else {
                let snapshot = playerNodeStorage.withLock { $0.layoutSnapshot }
                controlsSpec = snapshot.customLayout?.spec ?? Self.makeDefaultLayoutSpec(
                    controls: snapshot.controls,
                    scrubber: snapshot.scrubber,
                    maximumSize: maxSize
                )
                spinner = snapshot.spinner
            }

            var children: [any LayoutElement] = []
            if let spinner {
                let centerSpec = CenterLayout(centeringOptions: .xy, sizingOptions: [], child: spinner)
                centerSpec.style.preferredSize = maxSize
                children.append(centerSpec)
            }
            let overlaySpec = OverlayLayout(child: videoNode, overlay: controlsSpec)
            overlaySpec.style.preferredSize = maxSize
            children.append(overlaySpec)
            return AbsoluteLayout(children: children)
        }

        // MARK: - Internal

        @MainActor func createControls() {
            guard !controlsDisabled else { return }
            let currentAppearance = appearance
            for type in currentAppearance.controls {
                switch type {
                case .playbackButton: createPlaybackButton()
                case .elapsedText: createElapsedTextNode()
                case .durationText: createDurationTextNode()
                case .scrubber: createScrubber()
                case .fullScreenButton: createFullScreenButton()
                case .flexGrowSpacer: createFlexGrowSpacer()
                }
            }

            if let extraControls = customControls?(self) {
                for (key, node) in extraControls {
                    cachedControls[key] = node
                    add(subnode: node)
                }
            }
            updateLayoutSnapshot()
            setNeedsLayout()
        }

        @MainActor func removeControls() {
            let controls = cachedControls
            cachedControls = [:]
            playbackButtonNode = nil
            fullScreenButtonNode = nil
            elapsedTextNode = nil
            durationTextNode = nil
            scrubberNode = nil
            flexGrowSpacerNode = nil
            for node in controls.values {
                node.removeFromSupernode()
            }
            updateLayoutSnapshot()
            setNeedsLayout()
        }

        @MainActor func controlsForLayoutSpec() -> [Node] {
            let order: [ControlType] = [.playbackButton, .elapsedText, .scrubber, .durationText, .fullScreenButton]
            return order.compactMap { cachedControls[$0.key] }
        }

        @MainActor func controlsLayoutSpec(maximumSize: CGSize) -> any LayoutContainer {
            if let controlsLayout, let spec = controlsLayout(cachedControls, maximumSize) {
                playerNodeStorage.withLock { $0.layoutSnapshot.customLayout = (maximumSize, spec) }
                return spec
            }
            return Self.makeDefaultLayoutSpec(
                controls: controlsForLayoutSpec(),
                scrubber: scrubberNode,
                maximumSize: maximumSize
            )
        }

        nonisolated static func makeDefaultLayoutSpec(
            controls: [Node],
            scrubber: Node?,
            maximumSize: CGSize
        ) -> any LayoutContainer {
            scrubber?.style.preferredSize = CGSize(width: maximumSize.width, height: 44)
            let spacer = StackLayout()
            spacer.style.flexGrow = 1

            let controlBarSpec = StackLayout(
                direction: .horizontal,
                spacing: 10,
                justifyContent: .start,
                alignItems: .center,
                children: controls
            )
            controlBarSpec.style.alignSelf = .stretch

            let controlBarInsetSpec = InsetLayout(insets: LayoutInsets(all: 10), child: controlBarSpec)
            controlBarInsetSpec.style.alignSelf = .stretch

            return StackLayout(
                direction: .vertical,
                spacing: 0,
                justifyContent: .start,
                alignItems: .start,
                children: [spacer, controlBarInsetSpec]
            )
        }

        @MainActor func updateLayoutSnapshot() {
            let controls = controlsForLayoutSpec()
            let scrubber = scrubberNode
            let spinner = spinnerNode
            playerNodeStorage.withLock {
                $0.layoutSnapshot.controls = controls
                $0.layoutSnapshot.scrubber = scrubber
                $0.layoutSnapshot.spinner = spinner
            }
        }

        @MainActor private func ensureControl<N: Node>(
            _ slot: inout N?,
            type: ControlType,
            make: () -> N
        ) {
            if slot == nil {
                let node = make()
                slot = node
                cachedControls[type.key] = node
            }
            if let node = slot {
                add(subnode: node)
            }
        }

        @MainActor func createPlaybackButton() {
            ensureControl(&playbackButtonNode, type: .playbackButton) {
                let button = VideoPlaybackButtonNode()
                button.style.preferredSize = CGSize(width: 16, height: 22)
                button.tintColor = appearance.playbackButtonTint ?? defaultControlsColor
                if videoNode.playerState == .playing {
                    button.buttonType = .pause
                }
                let weakSelf = WeakReference(self)
                button.add(events: .touchUpInside) { _, _ in weakSelf.object?.togglePlayPause() }
                return button
            }
        }

        @MainActor func createFullScreenButton() {
            ensureControl(&fullScreenButtonNode, type: .fullScreenButton) {
                let button = ButtonNode()
                button.style.preferredSize = CGSize(width: 16, height: 22)
                if let image = appearance.fullScreenButtonImage {
                    button.set(image: image, state: .normal)
                }
                let weakSelf = WeakReference(self)
                button.add(events: .touchUpInside) { node, _ in
                    guard let button = node as? ButtonNode else { return }
                    weakSelf.object?.onFullScreenTap?(button)
                }
                return button
            }
        }

        @MainActor func createElapsedTextNode() {
            ensureControl(&elapsedTextNode, type: .elapsedText) {
                let textNode = TextNode()
                textNode.attributedText = timeLabelText("00:00", type: .elapsedText)
                textNode.truncationMode = .byClipping
                return textNode
            }
        }

        @MainActor func createDurationTextNode() {
            ensureControl(&durationTextNode, type: .durationText) {
                let textNode = TextNode()
                textNode.attributedText = timeLabelText("00:00", type: .durationText)
                textNode.truncationMode = .byClipping
                return textNode
            }
            updateDurationTimeLabel()
        }

        @MainActor func createScrubber() {
            ensureControl(&scrubberNode, type: .scrubber) {
                let weakSelf = WeakReference(self)
                let scrubber = Node(viewProvider: {
                    let slider = UISlider(frame: .zero)
                    slider.minimumValue = 0
                    slider.maximumValue = 1
                    if let player = weakSelf.object {
                        let currentAppearance = player.appearance
                        if let tint = currentAppearance.scrubberMinimumTrackTint {
                            slider.minimumTrackTintColor = tint
                        }
                        if let tint = currentAppearance.scrubberMaximumTrackTint {
                            slider.maximumTrackTintColor = tint
                        }
                        if let tint = currentAppearance.scrubberThumbTint {
                            slider.thumbTintColor = tint
                        }
                        if let thumbImage = currentAppearance.scrubberThumbImage {
                            slider.setThumbImage(thumbImage, for: .normal)
                        }
                    }
                    slider.addAction(UIAction { _ in
                        weakSelf.object?.playerNodeStorage.withLock { $0.isSeeking = true }
                    }, for: .touchDown)
                    slider.addAction(UIAction { _ in
                        weakSelf.object?.playerNodeStorage.withLock { $0.isSeeking = false }
                    }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
                    slider.addAction(UIAction { action in
                        guard let slider = action.sender as? UISlider else { return }
                        weakSelf.object?.seek(percentComplete: CGFloat(slider.value) * 100)
                    }, for: .valueChanged)
                    return slider
                })
                scrubber.style.flexShrink = 1
                return scrubber
            }
        }

        @MainActor func createFlexGrowSpacer() {
            ensureControl(&flexGrowSpacerNode, type: .flexGrowSpacer) {
                let spacer = Node()
                spacer.style.flexGrow = 1
                return spacer
            }
        }

        @MainActor var defaultControlsColor: UIColor {
            playerNodeStorage.withLock { $0.defaultControlsColor }
        }

        @MainActor func timeLabelText(_ string: String, type: VideoPlayerNode.ControlType) -> AttributedText {
            let attributes = appearance.timeLabelAttributes?(type) ?? [
                .font: UIFont.systemFont(ofSize: 12),
                .foregroundColor: defaultControlsColor,
            ]
            return AttributedText(string: string, attributes: attributes)
        }

        @MainActor func timeString(for time: CMTime, type: VideoPlayerNode.ControlType) -> String {
            guard time.isValid else { return "00:00" }
            return appearance.timeFormatter?(type, time)
                ?? Self.defaultTimeString(time: time, type: type)
        }

        @MainActor func apply(_ update: ControlUpdate) {
            if update.updatesDuration {
                let duration = videoNode.currentItem?.duration ?? CMTime()
                playerNodeStorage.withLock { $0.duration = duration }
                updateDurationTimeLabel()
            }
            if let buttonType = update.playbackButtonType {
                playbackButtonNode?.buttonType = buttonType
            }
            switch update.showsSpinner {
            case true?: showSpinner()
            case false?: removeSpinner()
            case nil: break
            }
        }

        @MainActor func updateDurationTimeLabel() {
            guard let durationTextNode else { return }
            durationTextNode.attributedText = timeLabelText(
                timeString(for: duration, type: .durationText),
                type: .durationText
            )
        }

        @MainActor func updateElapsedTimeLabel(_ seconds: TimeInterval) {
            guard let elapsedTextNode else { return }
            let time = CMTime(seconds: seconds, preferredTimescale: videoNode.periodicTimeObserverTimescale)
            elapsedTextNode.attributedText = timeLabelText(
                timeString(for: time, type: .elapsedText),
                type: .elapsedText
            )
        }

        @MainActor func showSpinner() {
            if spinnerNode == nil {
                let weakSelf = WeakReference(self)
                let spinner = Node(viewProvider: {
                    let currentAppearance = weakSelf.object?.appearance
                    let spinnerView = UIActivityIndicatorView(style: currentAppearance?.spinnerStyle ?? .large)
                    spinnerView.backgroundColor = .clear
                    if let player = weakSelf.object {
                        spinnerView.color = currentAppearance?.spinnerTint ?? player.defaultControlsColor
                    }
                    spinnerView.startAnimating()
                    return spinnerView
                })
                spinner.style.preferredSize = CGSize(width: 44, height: 44)
                spinnerNode = spinner
                add(subnode: spinner)
                updateLayoutSnapshot()
                setNeedsLayout()
            }
            if let spinnerNode, spinnerNode.isLoaded {
                (spinnerNode.view as? UIActivityIndicatorView)?.startAnimating()
            }
        }

        @MainActor func removeSpinner() {
            guard let spinnerNode else { return }
            self.spinnerNode = nil
            spinnerNode.removeFromSupernode()
            updateLayoutSnapshot()
            setNeedsLayout()
        }

        @MainActor func togglePlayPause() {
            if videoNode.playerState == .playing {
                videoNode.pause()
            } else {
                videoNode.play()
            }
        }

        @MainActor func videoNodeWillChangePlayerState(
            _ state: VideoNode.PlayerState,
            to toState: VideoNode.PlayerState
        ) {
            onStateChange?(state, toState)
            apply(Self.controlStateTransition(previous: state, current: toState))
        }

        @MainActor func videoNodeDidPlayToTimeInterval(_ timeInterval: TimeInterval) {
            onPlaybackTime?(videoNode.player?.currentTime() ?? .zero)
            guard !playerNodeStorage.withLock({ $0.isSeeking }) else { return }
            updateElapsedTimeLabel(timeInterval)
            if let scrubberNode, scrubberNode.isLoaded, let slider = scrubberNode.view as? UISlider {
                let durationSeconds = CMTimeGetSeconds(duration)
                if durationSeconds > 0 {
                    slider.setValue(Float(timeInterval / durationSeconds), animated: false)
                }
            }
        }

        @MainActor func videoNodeWasTapped() {
            if let onTap, onTap() {
                return
            }
            togglePlayPause()
        }
    }
#endif
