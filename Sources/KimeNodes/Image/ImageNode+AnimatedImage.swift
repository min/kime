import KimeCore
import KimeDisplay
import UIKit

/// The display link's target: forwards ticks to a weakly held image node.
final class ImageNodeDisplayLinkTarget: NSObject {
    private let node: WeakReference<ImageNode>

    init(node: ImageNode) {
        self.node = WeakReference(node)
    }

    @MainActor @objc func displayLinkFired(_ displayLink: CADisplayLink) {
        guard let node = node.object else {
            displayLink.invalidate()
            return
        }
        node.displayLinkFired(displayLink)
    }
}

extension ImageNode {
    nonisolated func setAnimatedImageInternal(_ animatedImage: (any AnimatedImage)?) {
        let previous = imageStorage.withLock { state -> (any AnimatedImage)?? in
            guard state.animatedImage !== animatedImage else { return .none }
            let previous = state.animatedImage
            state.animatedImage = animatedImage
            state.playHead = 0
            state.playedLoops = 0
            state.lastSuccessfulFrameIndex = .max
            return .some(previous)
        }
        guard case .some(let previousAnimatedImage) = previous else { return }

        if let animatedImage {
            if let coverImage = animatedImage.coverImage {
                coverImageCompleted(coverImage)
            }
            setShouldAnimate(true)
        } else {
            contents = nil
            applyCoverImage(nil)
            MainThread.perform { self.discardAnimatedFrameBuffer() }
        }

        DispatchQueue.main.async {
            self.animatedImageDidChange(current: animatedImage, previous: previousAnimatedImage)
        }
    }

    nonisolated func setAnimatedImagePausedInternal(_ paused: Bool) {
        imageStorage.withLock { $0.animatedImagePaused = paused }
        setShouldAnimate(!paused)
    }

    nonisolated func setAnimatedImageRunLoopModeInternal(_ mode: RunLoop.Mode) {
        let previousMode = imageStorage.withLock { state -> RunLoop.Mode in
            defer { state.animatedImageRunLoopMode = mode }
            return state.animatedImageRunLoopMode
        }
        guard previousMode != mode else { return }
        MainThread.perform {
            guard let displayLink = self.displayLink else { return }
            displayLink.remove(from: .main, forMode: previousMode)
            displayLink.add(to: .main, forMode: mode)
        }
    }

    nonisolated func coverImageCompleted(_ coverImage: UIImage) {
        MainThread.perform {
            guard self.interfaceState.contains(.display),
                  !self.imageStorage.withLock({ $0.isDisplayLinkRunning }) else { return }
            self.applyCoverImage(coverImage)
        }
    }

    nonisolated func setShouldAnimate(_ shouldAnimate: Bool) {
        MainThread.perform {
            if shouldAnimate {
                self.startAnimating()
            } else {
                self.stopAnimating()
            }
        }
    }

    @MainActor func animatedImageDidEnterVisibleState() {
        guard let animatedImage else { return }
        if let coverImage = animatedImage.coverImage {
            applyCoverImage(coverImage)
        }
        startAnimating()
    }

    @MainActor func startAnimating() {
        guard interfaceState.contains(.visible) else { return }
        let (paused, animatedImage, mode, playHead) = imageStorage.withLock {
            ($0.animatedImagePaused, $0.animatedImage, $0.animatedImageRunLoopMode, $0.playHead)
        }
        guard !paused, let animatedImage, animatedImage.frameCount > 0 else { return }

        let buffer = animatedFrameBuffer(for: animatedImage)
        buffer.resume()
        buffer.prefetch(from: frameIndex(atPlayHead: playHead, of: animatedImage))

        if let displayLink {
            displayLink.isPaused = false
        } else {
            let displayLink = CADisplayLink(
                target: ImageNodeDisplayLinkTarget(node: self),
                selector: #selector(ImageNodeDisplayLinkTarget.displayLinkFired(_:))
            )
            self.displayLink = displayLink
            displayLink.add(to: .main, forMode: mode)
        }
        imageStorage.withLock { $0.isDisplayLinkRunning = true }
    }

    @MainActor func stopAnimating() {
        displayLink?.isPaused = true
        imageStorage.withLock { state in
            state.isDisplayLinkRunning = false
            state.lastDisplayLinkFire = 0
        }
        animatedFrameBuffer?.stop()
    }

    @MainActor func displayLinkFired(_ displayLink: CADisplayLink) {
        let now = CACurrentMediaTime()
        let elapsed = imageStorage.withLock { state -> CFTimeInterval in
            let elapsed = state.lastDisplayLinkFire == 0 ? 0 : displayLink.targetTimestamp - displayLink.timestamp
            state.lastDisplayLinkFire = now
            return elapsed
        }
        advanceAnimation(by: elapsed)
    }

    @MainActor func advanceAnimation(by elapsed: CFTimeInterval) {
        guard let animatedImage, animatedImage.frameCount > 0 else { return }
        let totalDuration = animatedImage.totalDuration
        guard totalDuration > 0 else { return }
        var (playHead, playedLoops, lastSuccessfulFrameIndex) = imageStorage.withLock {
            ($0.playHead, $0.playedLoops, $0.lastSuccessfulFrameIndex)
        }
        playHead += elapsed
        while playHead >= totalDuration {
            playHead = 0
            playedLoops += 1
        }

        if animatedImage.loopCount > 0, playedLoops >= animatedImage.loopCount {
            imageStorage.withLock { $0.playedLoops = playedLoops }
            stopAnimating()
            return
        }

        let frameIndex = frameIndex(atPlayHead: playHead, of: animatedImage)
        func commit(_ shownIndex: Int) {
            imageStorage.withLock { state in
                state.playHead = playHead
                state.playedLoops = playedLoops
                state.lastSuccessfulFrameIndex = shownIndex
            }
        }
        if frameIndex == lastSuccessfulFrameIndex {
            commit(frameIndex)
            return
        }
        let buffer = animatedFrameBuffer(for: animatedImage)
        switch buffer.frame(at: frameIndex) {
        case .ready(let frameImage):
            contents = frameImage
            commit(frameIndex)
            buffer.advance(to: frameIndex)
            displayDidFinish()
        case .failed:
            commit(frameIndex)
            buffer.advance(to: frameIndex)
        case .pending:
            break
        }
    }

    nonisolated func frameIndex(atPlayHead playHead: CFTimeInterval, of animatedImage: any AnimatedImage) -> Int {
        let frameCount = animatedImage.frameCount
        guard frameCount > 0 else { return 0 }
        var remaining = playHead
        for durationIndex in 0..<frameCount {
            remaining -= animatedImage.duration(index: durationIndex)
            if remaining < 0 {
                return durationIndex
            }
        }
        return frameCount - 1
    }

    @MainActor func animatedFrameBuffer(for animatedImage: any AnimatedImage) -> AnimatedImageFrameBuffer {
        if let buffer = animatedFrameBuffer, buffer.image === animatedImage {
            return buffer
        }
        animatedFrameBuffer?.stop()
        let buffer = AnimatedImageFrameBuffer(image: animatedImage)
        animatedFrameBuffer = buffer
        return buffer
    }

    @MainActor func discardAnimatedFrameBuffer() {
        animatedFrameBuffer?.stop()
        animatedFrameBuffer = nil
    }

    @MainActor func invalidateAnimatedImage() {
        displayLink?.invalidate()
        displayLink = nil
        discardAnimatedFrameBuffer()
        imageStorage.withLock { $0.isDisplayLinkRunning = false }
    }
}
