import AVFoundation
import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: V (video and map). New tests for VideoNode's async API (upstream ASVideoNode.mm had only
// delegate callbacks): the `playerStates` stream, `playWhenReady()` and its cancellation, and the
// notification-driven end-of-playback handling (upstream `didPlayToEnd:`; ASVideoNodeTests covered
// the pause/repeat part synchronously).
//
// States are driven through the internal `setPlayerState(_:)` and `handle…` methods. The
// end-of-playback tests post `AVPlayerItem.didPlayToEndTimeNotification` right after the item is set
// up, so the implementation must register its notification observation by the time
// `setCurrentItem(_:)` returns.

@MainActor
@Suite(.timeLimit(.minutes(1))) struct VideoNodeAsyncTests {
    private struct PlaybackTestError: Error {}

    // MARK: - playerStates

    // new: playerStates yields the current state first, then each change in order
    @Test func playerStatesYieldsCurrentStateThenChanges() async {
        let node = VideoNode()
        var states = node.playerStates.makeAsyncIterator()

        #expect(await states.next() == .unknown)

        node.setPlayerState(.initialLoading)
        node.setPlayerState(.readyToPlay)
        node.setPlayerState(.playing)

        #expect(await states.next() == .initialLoading)
        #expect(await states.next() == .readyToPlay)
        #expect(await states.next() == .playing)
    }

    // new: a stream created after a change starts with the then-current state
    @Test func playerStatesStartsWithStateAtCreation() async {
        let node = VideoNode()
        node.setPlayerState(.loading)

        var states = node.playerStates.makeAsyncIterator()
        #expect(await states.next() == .loading)

        node.setPlayerState(.paused)
        #expect(await states.next() == .paused)
    }

    // new: setting the current state again is not a change and yields nothing (upstream
    // `setPlayerState:` returned early when the state did not change)
    @Test func playerStatesSkipsUnchangedState() async {
        let node = VideoNode()
        var states = node.playerStates.makeAsyncIterator()
        #expect(await states.next() == .unknown)

        node.setPlayerState(.unknown)
        node.setPlayerState(.paused)

        #expect(await states.next() == .paused)
    }

    // new: each playerStates call is an independent stream receiving every change
    @Test func multiplePlayerStatesStreamsAreIndependent() async {
        let node = VideoNode()
        var first = node.playerStates.makeAsyncIterator()
        var second = node.playerStates.makeAsyncIterator()

        #expect(await first.next() == .unknown)
        node.setPlayerState(.initialLoading)
        #expect(await first.next() == .initialLoading)

        // The second stream was not consumed meanwhile; it still delivers everything in order.
        #expect(await second.next() == .unknown)
        #expect(await second.next() == .initialLoading)

        node.setPlayerState(.readyToPlay)
        #expect(await second.next() == .readyToPlay)
        #expect(await first.next() == .readyToPlay)
    }

    // new: playerStates finishes when the node deinitialises
    @Test func playerStatesFinishesOnDeinit() async {
        var node: VideoNode? = VideoNode()
        weak let weakNode = node
        var states = node!.playerStates.makeAsyncIterator()
        #expect(await states.next() == .unknown)

        node = nil
        #expect(weakNode == nil)

        #expect(await states.next() == nil)
    }

    // new: playerStates reflects end-of-playback driven by the notification
    @Test func playerStatesYieldsFinishedOnPlayToEnd() async {
        let node = VideoNode()
        let observer = VideoTestNodeObserver()
        await preparePlayableNode(node, observer: observer)
        node.setPlayerState(.playing)

        var states = node.playerStates.makeAsyncIterator()
        #expect(await states.next() == .playing)

        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: node.currentItem)

        #expect(await states.next() == .finished)
    }

    // MARK: - playWhenReady

    // new: playWhenReady returns once the state becomes .playing
    @Test func playWhenReadyReturnsWhenPlaying() async throws {
        let node = VideoNode()
        let task = Task { @MainActor in try await node.playWhenReady() }

        // `play()` marks the node as wanting playback before the state changes.
        #expect(await waitUntil { node.shouldBePlaying })
        node.setPlayerState(.readyToPlay)
        node.setPlayerState(.playing)

        try await task.value
        #expect(node.playerState == .playing)
    }

    // new: playWhenReady returns immediately when already playing
    @Test func playWhenReadyReturnsImmediatelyWhenAlreadyPlaying() async throws {
        let node = VideoNode()
        node.setPlayerState(.playing)

        try await node.playWhenReady()

        #expect(node.playerState == .playing)
    }

    // new: playWhenReady throws CancellationError when the calling task is cancelled, and pauses
    @Test func playWhenReadyThrowsCancellationErrorWhenCancelled() async {
        let node = VideoNode()
        let task = Task { @MainActor in try await node.playWhenReady() }

        #expect(await waitUntil { node.shouldBePlaying })
        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        // Upstream `pause` clears `shouldBePlaying`.
        #expect(!node.shouldBePlaying)
        #expect(node.playerState != .playing)
    }

    // new: playWhenReady throws when the item fails to play
    @Test func playWhenReadyThrowsOnFailure() async {
        let node = VideoNode()
        let task = Task { @MainActor in try await node.playWhenReady() }

        #expect(await waitUntil { node.shouldBePlaying })
        node.handleFailure(PlaybackTestError())

        await #expect(throws: (any Error).self) {
            try await task.value
        }
    }

    // MARK: - End of playback (notifications)

    /// Playable asset, observer, loaded, visible + display + preload, prepared (upstream test setup).
    /// The asset never finishes loading, so its item cannot fail (and reset the player's rate) while
    /// the end-of-playback notification is handled (see VideoTestInertAsset.swift).
    private func preparePlayableNode(_ node: VideoNode, observer: VideoTestNodeObserver) async {
        node.assetPlayability = { _ in true }
        observer.attach(to: node)
        let asset = videoTestInertAsset(VideoTestURLs.first)
        node.asset = asset
        _ = node.layer
        node.setInterfaceState([.visible, .display, .preload])
        await waitForCATransactionQueue()
        node.prepareToPlay(asset: asset, keys: videoTestRequestedKeys)
    }

    // new: the end notification for the current item without autorepeat pauses, seeks to zero and
    // notifies the handler (upstream `didPlayToEnd:`)
    @Test func didPlayToEndNotificationPausesWithoutAutorepeat() async {
        let node = VideoNode()
        let observer = VideoTestNodeObserver()
        node.loops = false
        await preparePlayableNode(node, observer: observer)
        node.play()
        #expect(node.currentItem != nil)

        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: node.currentItem)
        #expect(await waitUntil { observer.didPlayToEndCount == 1 })

        #expect(!node.isPlaying)
        #expect(!node.shouldBePlaying)
        #expect(node.playerState == .finished)
        #expect(observer.stateChanges.last?.to == .finished)
    }

    // new: the end notification with autorepeat seeks to zero and plays again (upstream `didPlayToEnd:`)
    @Test func didPlayToEndNotificationRepeatsWithAutorepeat() async {
        let node = VideoNode()
        let observer = VideoTestNodeObserver()
        node.loops = true
        await preparePlayableNode(node, observer: observer)
        node.play()

        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: node.currentItem)
        #expect(await waitUntil { observer.didPlayToEndCount == 1 })

        #expect(node.isPlaying)
        #expect(node.shouldBePlaying)
        #expect(node.player.map { CMTimeGetSeconds($0.currentTime()) } == 0)
    }

    // new: the end notification of another item is ignored (the observation is scoped to the
    // current item)
    @Test func didPlayToEndNotificationForOtherItemIsIgnored() async {
        let node = VideoNode()
        let observer = VideoTestNodeObserver()
        await preparePlayableNode(node, observer: observer)
        node.play()

        let otherItem = AVPlayerItem(url: VideoTestURLs.second)
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: otherItem)
        // Posted after the foreign one, so once it is handled the foreign one would have been too.
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: node.currentItem)

        #expect(await waitUntil { observer.didPlayToEndCount >= 1 })
        #expect(observer.didPlayToEndCount == 1)
    }

    // new: after the node exits preload (item dropped) the old item's end notification does nothing
    @Test func didPlayToEndNotificationAfterExitPreloadIsIgnored() async {
        let node = VideoNode()
        let observer = VideoTestNodeObserver()
        await preparePlayableNode(node, observer: observer)
        let oldItem = node.currentItem
        #expect(oldItem != nil)

        node.didExitPreload()
        #expect(node.currentItem == nil)

        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: oldItem)
        // Let any (wrongly) remaining observation run.
        for _ in 0..<10 {
            await Task.yield()
        }

        #expect(observer.didPlayToEndCount == 0)
    }
}
