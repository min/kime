import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images). New tests for animated-image playback (gaps 5 and 6; upstream asked the
// animated image for each frame synchronously on the main thread and had no playback tests). The
// display link is kept paused (`animatedImagePaused`) and the play head is driven with
// `advanceAnimation(by:)`, so every step is deterministic; frames come from the node's
// `AnimatedImageFrameBuffer`, which decodes off the main thread.

/// The frame the node shows, as an object to compare by identity.
@MainActor private func shownFrame(_ node: ImageNode) -> AnyObject? {
    node.contents as AnyObject?
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct ImageNodeAnimatedPlaybackTests {
    /// A visible node with its display link paused, showing `animated`.
    private func makeNode(_ animated: ImageFakeAnimatedImage) -> ImageNode {
        let node = ImageNode()
        node.animatedImagePaused = true
        node.enterInterfaceState(.inHierarchy)
        node.animatedImage = animated
        return node
    }

    /// Waits until the node's frame buffer has decoded `count` frames.
    private func waitForDecodedFrames(_ node: ImageNode, _ count: Int) async -> Bool {
        let buffer = node.animatedFrameBuffer
        return await imageEventually { (buffer?.decodeLog.count ?? 0) >= count }
    }

    // new: playback never asks the animated image for a frame on the main thread, and holds on a
    // frame that is not decoded yet instead of waiting for it (gap 5)
    @Test func playbackNeverRequestsFramesOnMain() async {
        let animated = ImageFakeAnimatedImage(frameCount: 4, frameDuration: 0.25, holdsFrames: true)
        let node = makeNode(animated)

        node.advanceAnimation(by: 0.3)
        // Frame 1 is due but not decoded: nothing is shown and the play head holds.
        #expect(shownFrame(node) !== animated.frames[1])
        #expect(node.imageStorage.withLock { $0.playHead } == 0)
        #expect(
            await imageEventually { !animated.frameRequests.isEmpty },
            "the buffer asked for the frame in the background"
        )

        animated.releaseFrames()
        #expect(await waitForDecodedFrames(node, 4))
        node.advanceAnimation(by: 0.3)
        #expect(shownFrame(node) === animated.frames[1])

        let requests = animated.frameRequests
        #expect(!requests.isEmpty)
        #expect(requests.allSatisfy { !$0.onMainThread }, "a frame was requested on the main thread")
    }

    // new: decoding runs ahead of the play head in playback order (gap 5)
    @Test func framesAreDecodedAheadInPlaybackOrder() async {
        let animated = ImageFakeAnimatedImage(frameCount: 5, frameDuration: 0.2)
        let node = makeNode(animated)

        node.advanceAnimation(by: 0)
        #expect(await waitForDecodedFrames(node, 5))
        #expect(node.animatedFrameBuffer?.decodeLog == [0, 1, 2, 3, 4])

        // All frames fit the budget: playing through decodes nothing again.
        for _ in 0..<10 {
            node.advanceAnimation(by: 0.2)
        }
        #expect(node.animatedFrameBuffer?.decodeLog == [0, 1, 2, 3, 4])
    }

    // new: a buffer smaller than the animation keeps a window ahead of the play head
    @Test func boundedBufferDecodesAWindowAhead() async {
        let animated = ImageFakeAnimatedImage(frameCount: 10, frameDuration: 0.1)
        let buffer = AnimatedImageFrameBuffer(image: animated, budgetBytes: 1)
        #expect(buffer.capacity == 3)

        buffer.prefetch(from: 0)
        #expect(await imageEventually { buffer.decodeLog.count >= 3 })
        #expect(buffer.decodeLog == [0, 1, 2])

        buffer.advance(to: 1)
        #expect(await imageEventually { buffer.decodeLog.count >= 4 })
        #expect(buffer.decodeLog == [0, 1, 2, 3])
        if case .ready = buffer.frame(at: 0) {
            Issue.record("frame 0 left the window and should have been dropped")
        }

        // Wrapping around: the window after the last frame continues at frame 0; frame 1 is kept.
        buffer.advance(to: 9)
        #expect(await imageEventually { buffer.decodeLog.suffix(2) == [9, 0] })
        #expect(buffer.decodeLog == [0, 1, 2, 3, 9, 0])
        if case .ready = buffer.frame(at: 1) {} else {
            Issue.record("frame 1 stayed in the window and should have been kept")
        }
        buffer.stop()
    }

    // new: playback reaches the last frame and loops back to the first (gap 6; upstream's frame
    // index past the end was `frameCount`, a frame that does not exist)
    @Test func loopsCorrectlyAtLastFrame() async {
        let animated = ImageFakeAnimatedImage(frameCount: 4, frameDuration: 0.25)
        let node = makeNode(animated)
        node.advanceAnimation(by: 0)
        #expect(await waitForDecodedFrames(node, 4))

        node.advanceAnimation(by: 0)
        #expect(shownFrame(node) === animated.frames[0])
        for index in 1...3 {
            node.advanceAnimation(by: 0.25)
            #expect(shownFrame(node) === animated.frames[index], "frame \(index)")
        }
        #expect(node.imageStorage.withLock { $0.playedLoops } == 0)

        // The end of the last frame: back to frame 0, one loop played.
        node.advanceAnimation(by: 0.25)
        #expect(shownFrame(node) === animated.frames[0])
        #expect(node.imageStorage.withLock { $0.playedLoops } == 1)
        #expect(node.imageStorage.withLock { $0.playHead } == 0)

        // Two loops in one step.
        node.advanceAnimation(by: 2.0)
        #expect(node.imageStorage.withLock { $0.playedLoops } == 2)
    }

    // new: the frame index at or past the end is the last frame, never `frameCount` (gap 6 regression)
    @Test func frameIndexPastTheEndIsTheLastFrame() {
        let animated = ImageFakeAnimatedImage(frameCount: 4, frameDuration: 0.25)
        let node = ImageNode()
        #expect(node.frameIndex(atPlayHead: 0, of: animated) == 0)
        #expect(node.frameIndex(atPlayHead: 0.25, of: animated) == 1)
        #expect(node.frameIndex(atPlayHead: 0.9999, of: animated) == 3)
        #expect(node.frameIndex(atPlayHead: 1.0, of: animated) == 3)
        #expect(node.frameIndex(atPlayHead: 7.5, of: animated) == 3)
    }

    // new: an animation with a loop count stops on its last frame after that many loops
    @Test func loopCountStopsPlayback() async {
        let animated = ImageFakeAnimatedImage(frameCount: 4, frameDuration: 0.25, loopCount: 1)
        let node = makeNode(animated)
        node.advanceAnimation(by: 0)
        #expect(await waitForDecodedFrames(node, 4))
        node.advanceAnimation(by: 0)
        for _ in 1...3 {
            node.advanceAnimation(by: 0.25)
        }
        #expect(shownFrame(node) === animated.frames[3])

        node.advanceAnimation(by: 0.25)
        #expect(shownFrame(node) === animated.frames[3], "stays on the last frame")
        #expect(node.imageStorage.withLock { $0.playedLoops } == 1)
        #expect(!node.imageStorage.withLock { $0.isDisplayLinkRunning })
    }

    // new: a frame the animated image cannot produce is skipped, not waited for forever
    @Test func failedFramesAreSkipped() async {
        final class Gappy: AnimatedImage {
            let inner = ImageFakeAnimatedImage(frameCount: 3, frameDuration: 0.25)
            var coverImage: UIImage? {
                inner.coverImage
            }

            var frameCount: Int {
                3
            }

            var loopCount: Int {
                0
            }

            func duration(index: Int) -> CFTimeInterval {
                0.25
            }

            func frame(index: Int) async -> CGImage? {
                index == 1 ? nil : await inner.frame(index: index)
            }
        }
        let animated = Gappy()
        let node = ImageNode()
        node.animatedImagePaused = true
        node.enterInterfaceState(.inHierarchy)
        node.animatedImage = animated
        node.advanceAnimation(by: 0)
        #expect(await waitForDecodedFrames(node, 3))

        node.advanceAnimation(by: 0)
        #expect(shownFrame(node) === animated.inner.frames[0])
        node.advanceAnimation(by: 0.25) // frame 1 failed: skipped, frame 0 stays
        #expect(shownFrame(node) === animated.inner.frames[0])
        #expect(node.imageStorage.withLock { $0.playHead } == 0.25)
        node.advanceAnimation(by: 0.25)
        #expect(shownFrame(node) === animated.inner.frames[2])
    }

    // new: setting a new animated image resets playback and replaces the frame buffer
    @Test func newAnimatedImageResetsPlayback() async {
        let first = ImageFakeAnimatedImage(frameCount: 4, frameDuration: 0.25)
        let node = makeNode(first)
        node.advanceAnimation(by: 0)
        #expect(await waitForDecodedFrames(node, 4))
        node.advanceAnimation(by: 0.6)
        #expect(node.imageStorage.withLock { $0.playHead } > 0)

        let second = ImageFakeAnimatedImage(frameCount: 2, frameDuration: 0.5)
        node.animatedImage = second
        #expect(node.imageStorage.withLock { $0.playHead } == 0)
        node.advanceAnimation(by: 0)
        #expect(node.animatedFrameBuffer?.image === second)
        #expect(await waitForDecodedFrames(node, 2))
        node.advanceAnimation(by: 0)
        #expect(shownFrame(node) === second.frames[0])

        node.animatedImage = nil
        #expect(await waitUntil { node.animatedFrameBuffer == nil })
    }

    // new: pausing stops decoding and drops the decoded frames; resuming decodes again
    @Test func pausingStopsDecoding() async throws {
        let animated = ImageFakeAnimatedImage(frameCount: 4, frameDuration: 0.25)
        let node = ImageNode()
        node.enterInterfaceState(.inHierarchy)
        node.animatedImage = animated
        // Not paused: the display link runs and the buffer decodes.
        #expect(await waitUntil { (node.animatedFrameBuffer?.decodeLog.count ?? 0) >= 4 })

        node.animatedImagePaused = true
        #expect(!node.imageStorage.withLock { $0.isDisplayLinkRunning })
        let buffer = try #require(node.animatedFrameBuffer)
        if case .ready = buffer.frame(at: 2) {
            Issue.record("a paused animation keeps no frames")
        }
        buffer.stop()
        node.exitInterfaceState(.inHierarchy)
    }
}
