import AVFoundation
import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: V (video and map). New tests for VideoPlayerNode (upstream ASVideoPlayerNode.mm had no
// tests): the control state machine, time strings, control creation from the delegate, layout,
// property forwarding to the video node and delegate forwarding.
//
// Expected values come from upstream ASVideoPlayerNode.mm:
// - `videoNode:willChangePlayerState:toState:` (state machine, see `expectedControlUpdate`);
// - `createDefaultControlElementArray` (default controls), `createControls` (custom controls are used
//   when the delegate supplies them together with a layout), `setControlsDisabled:`;
// - `layoutSpecThatFits:` / `defaultLayoutSpecThatFits:` (video node fills the bounds; control bar is
//   a 10 pt inset horizontal stack, centred cross axis, at the bottom of a vertical stack; scrubber
//   preferred size {maxWidth, 44} with flexShrink 1; playback button preferred size {16, 22});
// - `setAsset:` / `didEnterPreloadState` (pending asset).
// The time strings follow Kime's documented format ("m:ss", "h:mm:ss", "-" before durations), which
// differs from upstream's "%02i:%02i" with no prefix.

@MainActor
@Suite(.timeLimit(.minutes(1))) struct VideoPlayerNodeTests {
    // MARK: - State machine

    /// Upstream `videoNode:willChangePlayerState:toState:`, which depends only on the new state:
    /// - readyToPlay: duration refreshed, spinner removed, button untouched;
    /// - playing: button pause, spinner removed;
    /// - playbackLikelyToKeepUpButNotPlaying: button untouched, spinner removed;
    /// - paused: button play, spinner removed;
    /// - loading, initialLoading: button play, spinner shown;
    /// - unknown, finished: button play, spinner untouched.
    private static func expectedControlUpdate(to state: VideoNode.PlayerState) -> VideoPlayerNode.ControlUpdate {
        switch state {
        case .readyToPlay:
            VideoPlayerNode.ControlUpdate(playbackButtonType: nil, showsSpinner: false, updatesDuration: true)
        case .playing:
            VideoPlayerNode.ControlUpdate(playbackButtonType: .pause, showsSpinner: false)
        case .playbackLikelyToKeepUpButNotPlaying:
            VideoPlayerNode.ControlUpdate(playbackButtonType: nil, showsSpinner: false)
        case .paused:
            VideoPlayerNode.ControlUpdate(playbackButtonType: .play, showsSpinner: false)
        case .loading, .initialLoading:
            VideoPlayerNode.ControlUpdate(playbackButtonType: .play, showsSpinner: true)
        case .unknown, .finished:
            VideoPlayerNode.ControlUpdate(playbackButtonType: .play, showsSpinner: nil)
        }
    }

    // new: controlStateTransition(previous:current:) for every pair of states matches upstream's state machine
    @Test(arguments: videoTestAllPlayerStates, videoTestAllPlayerStates)
    func controlStateTransition(from: VideoNode.PlayerState, to: VideoNode.PlayerState) {
        #expect(VideoPlayerNode.controlStateTransition(previous: from, current: to) == Self
            .expectedControlUpdate(to: to))
    }

    // new: a video node state change applies the control update to the playback button and spinner
    @Test func videoNodeStateChangeUpdatesControls() {
        let player = VideoPlayerNode()
        _ = player.view

        player.videoNode.setPlayerState(.initialLoading)
        #expect(player.spinnerNode != nil)
        #expect(videoTestSubnodes(of: player, contain: player.spinnerNode))

        player.videoNode.setPlayerState(.playing)
        #expect(player.playbackButtonNode?.buttonType == .pause)
        #expect(player.spinnerNode == nil)

        player.videoNode.setPlayerState(.paused)
        #expect(player.playbackButtonNode?.buttonType == .play)
    }

    // MARK: - Time strings

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600)
    }

    // new: defaultTimeString formats times as mm:ss (upstream timeStringForCMTime:forTimeLabelType:, "%02i:%02i")
    @Test func defaultTimeStringElapsed() {
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(0), type: .elapsedText) == "00:00")
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(5), type: .elapsedText) == "00:05")
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(62), type: .elapsedText) == "01:02")
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(659), type: .elapsedText) == "10:59")
    }

    // new: defaultTimeString switches to h:mm:ss past an hour (upstream "%i:%02i:%02i")
    @Test func defaultTimeStringHours() {
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(3723), type: .elapsedText) == "1:02:03")
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(3600), type: .elapsedText) == "1:00:00")
    }

    // new: defaultTimeString truncates fractional seconds (upstream cast the seconds to an integer)
    @Test func defaultTimeStringTruncatesFractions() {
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(5.9), type: .elapsedText) == "00:05")
    }

    // new: durations use the same format (upstream adds no "-" prefix)
    @Test func defaultTimeStringDuration() {
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(5), type: .durationText) == "00:05")
        #expect(VideoPlayerNode.defaultTimeString(time: Self.time(3723), type: .durationText) == "1:02:03")
    }

    // new: an invalid time is "00:00" (upstream CMTIME_IS_VALID check)
    @Test func defaultTimeStringInvalidTime() {
        #expect(VideoPlayerNode.defaultTimeString(time: .invalid, type: .elapsedText) == "00:00")
    }

    // MARK: - Controls

    // new: the default appearance controls match upstream's default control array
    @Test func defaultNeededControlsFromDelegateDefaults() {
        let player = VideoPlayerNode()
        #expect(player.appearance.controls == [
            .playbackButton,
            .elapsedText,
            .scrubber,
            .durationText,
        ])
        #expect(player.customControls == nil)
        #expect(player.controlsLayout == nil)
        #expect(player.shouldChangeState == nil)
        #expect(player.onTap == nil)
    }

    /// The keys upstream's default controls are cached under.
    private static let defaultControlKeys: Set<String> = [
        VideoPlayerNode.ControlType.playbackButton.key,
        VideoPlayerNode.ControlType.elapsedText.key,
        VideoPlayerNode.ControlType.scrubber.key,
        VideoPlayerNode.ControlType.durationText.key,
    ]

    private static func expectDefaultControls(_ player: VideoPlayerNode) {
        #expect(Set(player.cachedControls.keys) == defaultControlKeys)
        #expect(player.playbackButtonNode != nil)
        #expect(player.elapsedTextNode != nil)
        #expect(player.scrubberNode != nil)
        #expect(player.durationTextNode != nil)
        #expect(player.fullScreenButtonNode == nil)
        for control in player.cachedControls.values {
            #expect(videoTestSubnodes(of: player, contain: control))
        }
    }

    // new: without custom configuration, loading creates the default controls as subnodes
    @Test func loadingCreatesDefaultControlsWithoutDelegate() {
        let player = VideoPlayerNode()
        _ = player.view
        Self.expectDefaultControls(player)
    }

    // new: default VideoPlayerAppearance gives the default controls
    @Test func loadingCreatesDefaultControlsWithDefaultsDelegate() {
        let player = VideoPlayerNode()
        player.appearance = VideoPlayerAppearance()
        _ = player.view
        Self.expectDefaultControls(player)
    }

    // new: appearance.controls chooses which controls are created
    @Test func neededDefaultControlsFromDelegate() {
        let player = VideoPlayerNode()
        let observer = VideoTestPlayerObserver()
        observer.neededControls = [.playbackButton, .fullScreenButton]
        observer.attach(to: player)
        _ = player.view

        #expect(Set(player.cachedControls.keys) == [
            VideoPlayerNode.ControlType.playbackButton.key, VideoPlayerNode.ControlType.fullScreenButton.key,
        ])
        #expect(player.playbackButtonNode != nil)
        #expect(player.fullScreenButtonNode != nil)
        #expect(player.elapsedTextNode == nil)
        #expect(player.durationTextNode == nil)
        #expect(player.scrubberNode == nil)
        #expect(player.controlsForLayoutSpec().map { ObjectIdentifier($0) } == [
            player.playbackButtonNode, player.fullScreenButtonNode,
        ].compactMap(\.self).map { ObjectIdentifier($0) })
    }

    // new: controlsForLayoutSpec orders the controls as upstream (playback, elapsed, scrubber,
    // duration, full screen) whatever the needed order
    @Test func controlsForLayoutSpecOrder() {
        let player = VideoPlayerNode()
        let observer = VideoTestPlayerObserver()
        observer.neededControls = [.fullScreenButton, .durationText, .scrubber, .elapsedText, .playbackButton]
        observer.attach(to: player)
        _ = player.view

        let expected: [Node?] = [
            player.playbackButtonNode, player.elapsedTextNode, player.scrubberNode,
            player.durationTextNode, player.fullScreenButtonNode,
        ]
        #expect(expected.allSatisfy { $0 != nil })
        #expect(player.controlsForLayoutSpec().map { ObjectIdentifier($0) } == expected.compactMap(\.self)
            .map { ObjectIdentifier($0) })
    }

    // new: customControls become subnodes and are passed to controlsLayout
    @Test func customControlsAndLayoutFromDelegate() {
        let player = VideoPlayerNode()
        let observer = VideoTestPlayerObserver()
        let custom = Node()
        custom.style.preferredSize = CGSize(width: 40, height: 40)
        observer.customControls = ["custom": custom]
        observer.customLayout = { controls, _ in
            guard let node = controls["custom"] else { return nil }
            return StackLayout(direction: .vertical, justifyContent: .end, alignItems: .end, children: [node])
        }
        observer.attach(to: player)
        _ = player.view

        #expect(player.cachedControls["custom"] === custom)
        #expect(videoTestSubnodes(of: player, contain: custom))

        let size = CGSize(width: 320, height: 180)
        let layout = player.measure(sizeRange: SizeRange(size: size))

        #expect(observer.layoutSpecCalls.last?.maximumSize == size)
        #expect(observer.layoutSpecCalls.last?.controlKeys == Self.defaultControlKeys.union(["custom"]))
        #expect(videoTestFrame(of: player.videoNode, in: layout) == CGRect(origin: .zero, size: size))
        #expect(videoTestFrame(of: custom, in: layout) == CGRect(x: 280, y: 140, width: 40, height: 40))
        // The default control bar is not laid out when controlsLayout supplies a layout.
        if let scrubber = player.scrubberNode {
            #expect(videoTestFrame(of: scrubber, in: layout) == nil)
        }
    }

    // new: controlsDisabled removes the controls; re-enabling creates them again
    @Test func controlsDisabledRemovesControls() {
        let player = VideoPlayerNode()
        _ = player.view
        let playbackButton = player.playbackButtonNode
        #expect(videoTestSubnodes(of: player, contain: playbackButton))

        player.controlsDisabled = true
        #expect(player.controlsDisabled)
        #expect(player.cachedControls.isEmpty)
        #expect(player.playbackButtonNode == nil)
        #expect(!videoTestSubnodes(of: player, contain: playbackButton))
        #expect(player.controlsForLayoutSpec().isEmpty)

        player.controlsDisabled = false
        Self.expectDefaultControls(player)
    }

    // new: with controls disabled before load, none are created
    @Test func controlsDisabledBeforeLoadCreatesNoControls() {
        let player = VideoPlayerNode()
        player.controlsDisabled = true
        _ = player.view

        #expect(player.cachedControls.isEmpty)
        #expect(player.subnodes.allSatisfy { $0 === player.videoNode })
    }

    // MARK: - Layout

    // new: the default layout fills the bounds with the video node and puts the control bar at the
    // bottom over it (upstream `defaultLayoutSpecThatFits:`)
    @Test func defaultLayoutPlacesControlBarAtBottom() throws {
        let player = VideoPlayerNode()
        _ = player.view
        let size = CGSize(width: 320, height: 180)

        let layout = player.measure(sizeRange: SizeRange(size: size))

        #expect(layout.size == size)
        #expect(videoTestFrame(of: player.videoNode, in: layout) == CGRect(origin: .zero, size: size))

        // Bar: 10 pt insets around a 44 pt tall row (the scrubber), at the bottom of the 180 pt stack.
        let scrubber = try #require(player.scrubberNode)
        let scrubberFrame = try #require(videoTestFrame(of: scrubber, in: layout))
        #expect(scrubberFrame.height == 44)
        #expect(scrubberFrame.maxY == 170)
        #expect(scrubberFrame.maxX <= 310)

        // The playback button is first in the row and centred on the cross axis.
        let button = try #require(player.playbackButtonNode)
        #expect(videoTestFrame(of: button, in: layout) == CGRect(x: 10, y: 137, width: 16, height: 22))

        // The elapsed label follows the button after the 10 pt stack spacing.
        let elapsed = try #require(player.elapsedTextNode)
        let elapsedFrame = try #require(videoTestFrame(of: elapsed, in: layout))
        #expect(elapsedFrame.minX == 36)
    }

    // new: layout of the loaded player sets the subnode frames from the calculated layout
    @Test func layoutAppliesControlFrames() throws {
        let player = VideoPlayerNode()
        _ = player.view
        player.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        player.layoutIfNeeded()

        #expect(player.videoNode.frame == CGRect(x: 0, y: 0, width: 320, height: 180))
        let button = try #require(player.playbackButtonNode)
        #expect(button.frame == CGRect(x: 10, y: 137, width: 16, height: 22))
    }

    // MARK: - Forwarding

    // new: playback properties are forwarded to the video node
    @Test func propertiesAreForwardedToVideoNode() {
        let player = VideoPlayerNode()
        let videoNode = player.videoNode

        player.autoplays = true
        #expect(videoNode.autoplays)
        player.loops = true
        #expect(videoNode.loops)
        player.isMuted = true
        #expect(videoNode.isMuted)
        player.recoversFromStallAggressively = true
        #expect(videoNode.recoversFromStallAggressively)
        player.periodicTimeObserverTimescale = 600
        #expect(videoNode.periodicTimeObserverTimescale == 600)
        player.gravity = .resizeAspectFill
        #expect(videoNode.gravity == .resizeAspectFill)

        let placeholderURL = URL(filePath: "/kime-video-tests/placeholder.png")
        player.placeholderImageURL = placeholderURL
        #expect(videoNode.url == placeholderURL)

        player.assetURL = VideoTestURLs.first
        #expect(videoNode.assetURL == VideoTestURLs.first)

        videoNode.setPlayerState(.paused)
        #expect(player.playerState == .paused)
    }

    // new: an asset set before preload is held, then applied to the video node on entering preload
    // (upstream `_pendingAsset`)
    @Test func pendingAssetAppliedOnPreload() async {
        let player = VideoPlayerNode()
        let asset = AVURLAsset(url: VideoTestURLs.first)

        player.asset = asset
        #expect(player.asset === asset)
        #expect(player.videoNode.asset == nil)

        player.setInterfaceState(.preload)
        await waitForCATransactionQueue()

        #expect(player.videoNode.asset === asset)
        #expect(player.asset === asset)
    }

    // new: init(asset:videoComposition:audioMix:) forwards the mix to the video node and holds the asset
    @Test func initWithAssetForwardsAudioMix() {
        let asset = AVURLAsset(url: VideoTestURLs.first)
        let audioMix = AVAudioMix()
        let player = VideoPlayerNode(asset: asset, audioMix: audioMix)

        #expect(player.asset === asset)
        #expect(player.videoNode.audioMix === audioMix)
    }

    // new: the video node's forwarding closures are wired by VideoPlayerNode
    @Test func videoNodeDelegateIsForwarder() {
        let player = VideoPlayerNode()
        #expect(player.videoNode.onStateChange != nil)
        #expect(player.videoNode.shouldChangeState != nil)
        #expect(player.videoNode.onPlaybackTime != nil)
        #expect(player.videoNode.onPlaybackEnd != nil)
        #expect(player.videoNode.onTap != nil)
    }

    // new: a video node state change reaches the player's onStateChange handler
    @Test func stateChangeIsForwardedToPlayerDelegate() {
        let player = VideoPlayerNode()
        let observer = VideoTestPlayerObserver()
        observer.attach(to: player)

        player.videoNode.setPlayerState(.initialLoading)
        player.videoNode.setPlayerState(.readyToPlay)

        #expect(observer.stateChanges == [
            VideoTestPlayerObserver.StateChange(from: .unknown, to: .initialLoading),
            VideoTestPlayerObserver.StateChange(from: .initialLoading, to: .readyToPlay),
        ])
    }

    // new: the player's shouldChangeState vetoes the video node's play()
    // (upstream `isStateChangeValid:` asks the handler)
    @Test func shouldChangeStateIsForwardedToPlayerDelegate() {
        let player = VideoPlayerNode()
        let observer = VideoTestPlayerObserver()
        observer.refusedStates = [.playing]
        observer.attach(to: player)

        #expect(!player.videoNode.isStateChangeValid(.playing))
        #expect(player.videoNode.isStateChangeValid(.paused))

        player.videoNode.play()
        #expect(!player.videoNode.shouldBePlaying)
    }

    // new: the video node's end of playback reaches the player's onPlaybackEnd handler
    @Test func didPlayToEndIsForwardedToPlayerDelegate() {
        let player = VideoPlayerNode()
        let observer = VideoTestPlayerObserver()
        observer.attach(to: player)

        player.videoNode.handleDidPlayToEnd()

        #expect(observer.didPlayToEndCount == 1)
    }
}
