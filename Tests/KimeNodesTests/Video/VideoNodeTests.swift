import AVFoundation
import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: V (video and map). Translates upstream Tests/ASVideoNodeTests.mm.
//
// Translation notes:
// - Assets: upstream's `[AVURLAsset assetWithURL:[NSURL URLWithString:@"firstURL"]]` and
//   `[AVAsset assetWithURL:_url]` become `AVURLAsset` on file URLs that do not exist (`VideoTestURLs`);
//   no test needs the network.
// - OCMock partial mocks: `[[assetMock stub] andReturnValue:@YES] isPlayable` becomes the internal
//   `assetPlayability` seam set to `{ _ in true }`; `expect … andForwardToRealObject
//   prepareToPlayAsset:withKeys:` plus `verifyWithDelay:1.0` becomes `VideoTestPrepareRecordingNode`
//   and `waitUntil(timeout: 1)` on its recorded calls.
// - `setInterfaceState:` is the package `setInterfaceState(_:)` followed by
//   `waitForCATransactionQueue()` (interface-state changes may be coalesced to the next commit).
// - Direct `observeValueForKeyPath:` calls become the internal `handle…Change(_:)` methods.
// - `[_videoNode didLoad]` becomes loading the node (`_ = videoNode.layer`), which calls `didLoad()`.
// - Notifications are observed by a main-actor task, so after posting
//   `AVPlayerItem.didPlayToEndTimeNotification` the tests wait for the delegate's
//   `videoDidPlayToEnd` (upstream checked synchronously after `postNotificationName:`).
// - Upstream methods without assertions are translated without assertions (they check that the
//   sequence does not trap).

@MainActor
@Suite(.timeLimit(.minutes(1))) struct VideoNodeTests {
    let videoNode = VideoNode()
    let firstAsset = AVURLAsset(url: VideoTestURLs.first)
    let secondAsset = AVURLAsset(url: VideoTestURLs.second)
    let url = VideoTestURLs.test

    // MARK: - Spinner (upstream assertion-free sequences)

    private func doOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode() async {
        videoNode.setInterfaceState(.preload)
        await waitForCATransactionQueue()
        videoNode.play()
    }

    // upstream: ASVideoNodeTests.testOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode
    @Test func onPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode() async {
        videoNode.asset = firstAsset
        await doOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode()
    }

    // upstream: ASVideoNodeTests.testOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnodeWithUrl
    @Test func onPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnodeWithUrl() async {
        videoNode.asset = AVURLAsset(url: url)
        await doOnPlayIfVideoIsNotReadyInitializeSpinnerAndAddAsSubnode()
    }

    private func doOnPauseSpinnerIsPausedIfPresent() async {
        videoNode.setInterfaceState(.preload)
        await waitForCATransactionQueue()
        videoNode.play()
        videoNode.pause()
    }

    // upstream: ASVideoNodeTests.testOnPauseSpinnerIsPausedIfPresent
    @Test func onPauseSpinnerIsPausedIfPresent() async {
        videoNode.asset = firstAsset
        await doOnPauseSpinnerIsPausedIfPresent()
    }

    // upstream: ASVideoNodeTests.testOnPauseSpinnerIsPausedIfPresentWithURL
    @Test func onPauseSpinnerIsPausedIfPresentWithURL() async {
        videoNode.asset = AVURLAsset(url: url)
        await doOnPauseSpinnerIsPausedIfPresent()
    }

    private func doOnVideoReadySpinnerIsStoppedAndRemoved() async {
        videoNode.setInterfaceState(.preload)
        await waitForCATransactionQueue()
        videoNode.play()
        videoNode.handleItemStatusChange(.readyToPlay)
    }

    // upstream: ASVideoNodeTests.testOnVideoReadySpinnerIsStoppedAndRemoved
    @Test func onVideoReadySpinnerIsStoppedAndRemoved() async {
        videoNode.asset = firstAsset
        await doOnVideoReadySpinnerIsStoppedAndRemoved()
    }

    // upstream: ASVideoNodeTests.testOnVideoReadySpinnerIsStoppedAndRemovedWithURL
    @Test func onVideoReadySpinnerIsStoppedAndRemovedWithURL() async {
        videoNode.asset = AVURLAsset(url: url)
        await doOnVideoReadySpinnerIsStoppedAndRemoved()
    }

    // MARK: - Player creation

    // upstream: ASVideoNodeTests.testPlayerDefaultsToNil
    @Test func playerDefaultsToNil() {
        videoNode.asset = firstAsset
        #expect(videoNode.player == nil)
    }

    // upstream: ASVideoNodeTests.testPlayerDefaultsToNilWithURL
    @Test func playerDefaultsToNilWithURL() {
        videoNode.asset = AVURLAsset(url: url)
        #expect(videoNode.player == nil)
    }

    private func doPlayerIsCreatedAsynchronouslyInPreload(asset: AVAsset) async {
        let node = VideoTestPrepareRecordingNode()
        node.assetPlayability = { _ in true }

        node.asset = asset
        node.setInterfaceState(.preload)
        await waitForCATransactionQueue()

        let prepared = await waitUntil(timeout: 1) { node.prepareCalls.count > 0 }
        #expect(prepared)
        #expect(node.prepareCalls.values == [
            VideoTestPrepareRecordingNode.PrepareCall(assetID: ObjectIdentifier(asset), keys: videoTestRequestedKeys),
        ])
        #expect(node.player != nil)
    }

    // upstream: ASVideoNodeTests.testPlayerIsCreatedAsynchronouslyInPreload
    @Test func playerIsCreatedAsynchronouslyInPreload() async {
        await doPlayerIsCreatedAsynchronouslyInPreload(asset: firstAsset)
    }

    // upstream: ASVideoNodeTests.testPlayerIsCreatedAsynchronouslyInPreloadWithURL
    @Test func playerIsCreatedAsynchronouslyInPreloadWithURL() async {
        await doPlayerIsCreatedAsynchronouslyInPreload(asset: AVURLAsset(url: url))
    }

    // MARK: - Player layer node

    private func doPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying() async {
        videoNode.setInterfaceState([])
        await waitForCATransactionQueue()
        _ = videoNode.layer // loads the node, calling didLoad() (upstream called -didLoad directly)

        #expect(!videoTestSubnodes(of: videoNode, contain: videoNode.playerNode))
    }

    // upstream: ASVideoNodeTests.testPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying
    @Test func playerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying() async {
        videoNode.asset = firstAsset
        await doPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying()
    }

    // upstream: ASVideoNodeTests.testPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlayingWithURL
    @Test func playerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlayingWithURL() async {
        videoNode.asset = AVURLAsset(url: url)
        await doPlayerLayerNodeIsAddedOnDidLoadIfVisibleAndAutoPlaying()
    }

    private func doPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying() async {
        videoNode.pause()
        _ = videoNode.layer
        videoNode.setInterfaceState([.visible, .display])
        await waitForCATransactionQueue()

        #expect(!videoTestSubnodes(of: videoNode, contain: videoNode.playerNode))
    }

    // upstream: ASVideoNodeTests.testPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying
    @Test func playerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying() async {
        videoNode.asset = firstAsset
        await doPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying()
    }

    // upstream: ASVideoNodeTests.testPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlayingWithUrl
    @Test func playerLayerNodeIsNotAddedIfVisibleButShouldNotBePlayingWithUrl() async {
        videoNode.asset = AVURLAsset(url: url)
        await doPlayerLayerNodeIsNotAddedIfVisibleButShouldNotBePlaying()
    }

    // MARK: - Visibility

    private func doVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay() {
        videoNode.autoplays = true
        videoNode.playerNode = Node(layerProvider: { AVPlayerLayer() })
        videoNode.playerNode?.layer.frame = .zero

        _ = videoNode.layer
        videoNode.didEnterVisible()

        #expect(videoNode.shouldBePlaying)
    }

    // upstream: ASVideoNodeTests.testVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay
    @Test func videoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay() {
        videoNode.asset = firstAsset
        doVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay()
    }

    // upstream: ASVideoNodeTests.testVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplayWithURL
    @Test func videoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplayWithURL() {
        videoNode.asset = AVURLAsset(url: url)
        doVideoStartsPlayingOnDidDidBecomeVisibleWhenShouldAutoplay()
    }

    private func doVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater() {
        videoNode.play()

        videoNode.interfaceStateDidChange(newState: [], oldState: .visible)

        #expect(!videoNode.isPlaying)
        #expect(videoNode.shouldBePlaying)
    }

    // upstream: ASVideoNodeTests.testVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater
    @Test func videoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater() {
        videoNode.asset = firstAsset
        doVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater()
    }

    // upstream: ASVideoNodeTests.testVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLaterWithURL
    @Test func videoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLaterWithURL() {
        videoNode.asset = AVURLAsset(url: url)
        doVideoShouldPauseWhenItLeavesVisibleButShouldKnowPlayingShouldRestartLater()
    }

    private func doVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack() {
        videoNode.play()

        videoNode.interfaceStateDidChange(newState: .visible, oldState: [])
        videoNode.interfaceStateDidChange(newState: [], oldState: .visible)

        #expect(videoNode.shouldBePlaying)
    }

    // upstream: ASVideoNodeTests.testVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack
    @Test func videoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack() {
        videoNode.asset = firstAsset
        doVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack()
    }

    // upstream: ASVideoNodeTests.testVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBackWithURL
    @Test func videoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBackWithURL() {
        videoNode.asset = AVURLAsset(url: url)
        doVideoThatIsPlayingWhenItLeavesVisibleRangeStartsAgainWhenItComesBack()
    }

    // MARK: - Muting

    // upstream: ASVideoNodeTests.testMutingShouldMutePlayer
    @Test func mutingShouldMutePlayer() {
        videoNode.setPlayer(AVPlayer())

        videoNode.isMuted = true

        #expect(videoNode.player?.isMuted == true)
    }

    // upstream: ASVideoNodeTests.testUnMutingShouldUnMutePlayer
    @Test func unMutingShouldUnMutePlayer() {
        videoNode.setPlayer(AVPlayer())

        videoNode.isMuted = true
        videoNode.isMuted = false

        #expect(videoNode.player?.isMuted == false)
    }

    // MARK: - Playback end and stalls

    /// Upstream's shared setup: playable asset, loaded, visible + display + preload, prepared. The
    /// asset never finishes loading, so its item cannot fail (and reset the player's rate) while the
    /// end-of-playback notification is handled (see VideoTestInertAsset.swift).
    private func prepareVisiblePlayableNode() async {
        let asset = videoTestInertAsset(VideoTestURLs.first)
        videoNode.assetPlayability = { _ in true }
        videoNode.asset = asset
        _ = videoNode.layer
        videoNode.setInterfaceState([.visible, .display, .preload])
        await waitForCATransactionQueue()
        videoNode.prepareToPlay(asset: asset, keys: videoTestRequestedKeys)
    }

    // upstream: ASVideoNodeTests.testVideoThatDoesNotAutorepeatsShouldPauseOnPlaybackEnd
    @Test func videoThatDoesNotAutorepeatsShouldPauseOnPlaybackEnd() async {
        let observer = VideoTestNodeObserver()
        observer.attach(to: videoNode)
        videoNode.loops = false
        await prepareVisiblePlayableNode()
        videoNode.play()

        #expect(videoNode.isPlaying)

        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: videoNode.currentItem)
        #expect(await waitUntil { observer.didPlayToEndCount == 1 })

        #expect(!videoNode.isPlaying)
        #expect(videoNode.player.map { CMTimeGetSeconds($0.currentTime()) } == 0)
    }

    // upstream: ASVideoNodeTests.testVideoThatAutorepeatsShouldRepeatOnPlaybackEnd
    @Test func videoThatAutorepeatsShouldRepeatOnPlaybackEnd() async {
        let observer = VideoTestNodeObserver()
        observer.attach(to: videoNode)
        videoNode.loops = true
        await prepareVisiblePlayableNode()
        videoNode.play()

        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: videoNode.currentItem)
        #expect(await waitUntil { observer.didPlayToEndCount == 1 })

        #expect(videoNode.isPlaying)
    }

    // upstream: ASVideoNodeTests.testVideoResumedWhenBufferIsLikelyToKeepUp
    @Test func videoResumedWhenBufferIsLikelyToKeepUp() async {
        await prepareVisiblePlayableNode()
        await waitForCATransactionQueue()
        videoNode.pause()
        videoNode.shouldBePlaying = true
        #expect(!videoNode.isPlaying)

        videoNode.handlePlaybackLikelyToKeepUpChange(true)

        #expect(videoNode.isPlaying)
    }

    // MARK: - Placeholder

    // upstream: ASVideoNodeTests.testSettingVideoGravityChangesPlaceholderContentMode
    @Test func settingVideoGravityChangesPlaceholderContentMode() {
        videoNode.setVideoPlaceholderImage(UIImage())
        #expect(videoNode.contentMode == .scaleAspectFit)

        videoNode.gravity = .resize
        #expect(videoNode.contentMode == .scaleToFill)

        videoNode.gravity = .resizeAspect
        #expect(videoNode.contentMode == .scaleAspectFit)

        videoNode.gravity = .resizeAspectFill
        #expect(videoNode.contentMode == .scaleAspectFill)
    }

    // upstream: ASVideoNodeTests.testChangingAssetsChangesPlaceholderImage
    @Test func changingAssetsChangesPlaceholderImage() {
        let firstImage = UIImage()

        videoNode.asset = firstAsset
        videoNode.setVideoPlaceholderImage(firstImage)
        #expect(videoNode.image === firstImage)

        videoNode.asset = secondAsset
        #expect(videoNode.image !== firstImage)
    }

    // upstream: ASVideoNodeTests.testClearingPreloadedContentShouldClearAssetData
    @Test func clearingPreloadedContentShouldClearAssetData() async {
        let node = VideoTestPrepareRecordingNode()
        node.assetPlayability = { _ in true }

        node.asset = firstAsset
        node.didEnterPreload()
        node.setVideoPlaceholderImage(UIImage())

        let prepared = await waitUntil(timeout: 1) { node.prepareCalls.count > 0 }
        #expect(prepared)
        #expect(node.prepareCalls.values == [
            VideoTestPrepareRecordingNode.PrepareCall(
                assetID: ObjectIdentifier(firstAsset),
                keys: videoTestRequestedKeys
            ),
        ])

        #expect(node.player != nil)
        #expect(node.currentItem != nil)
        #expect(node.image != nil)

        node.didExitPreload()
        #expect(node.player == nil)
        #expect(node.currentItem == nil)
    }

    // MARK: - Handlers across class hierarchy

    // upstream: ASVideoNodeTests.testDelegateProperlySetForClassHierarchy
    @Test func delegateProperlySetForClassHierarchy() {
        let observer = VideoTestNodeObserver()
        observer.attach(to: videoNode)
        let imageEvents = CallRecorder<AsyncImageNode.Event>()
        videoNode.onEvent = { event in
            imageEvents.append(event)
        }

        // VideoNode inherits AsyncImageNode's closure handlers alongside its own playback handlers.
        #expect(videoNode.onPlaybackEnd != nil)
        #expect(videoNode.onStateChange != nil)
        #expect((videoNode as AsyncImageNode).onEvent != nil)
    }
}
