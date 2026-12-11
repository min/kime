import CoreGraphics
import Foundation
import Synchronization

/// Decodes an animated image's frames ahead of playback, off the main thread.
final class AnimatedImageFrameBuffer: Sendable {
    enum Frame: Sendable {
        case ready(CGImage)
        case pending
        case failed
    }

    private struct State: Sendable {
        var frames: [Int: CGImage] = [:]
        var failed: Set<Int> = []
        var windowStart = 0
        var decodeTask: Task<Void, Never>?
        var isStopped = false
        var decodeLog: [Int] = []
    }

    let image: any AnimatedImage
    let capacity: Int
    private let frameCount: Int
    private let state = Mutex(State())

    static let defaultBudgetBytes = 12 * 1024 * 1024

    init(image: any AnimatedImage, budgetBytes: Int = AnimatedImageFrameBuffer.defaultBudgetBytes) {
        self.image = image
        let frameCount = max(image.frameCount, 0)
        self.frameCount = frameCount
        let bytesPerFrame = image.bytesPerFrame
        capacity = min(frameCount, max(3, bytesPerFrame > 0 ? budgetBytes / bytesPerFrame : frameCount))
    }

    func frame(at index: Int) -> Frame {
        let (frame, startDecoding) = state.withLock { state -> (Frame, Bool) in
            if let frame = state.frames[index] {
                return (.ready(frame), false)
            }
            if state.failed.contains(index) {
                return (.failed, false)
            }
            if !isInWindow(index, start: state.windowStart) {
                state.windowStart = index
                evict(&state)
            }
            return (.pending, true)
        }
        if startDecoding {
            startDecodingIfNeeded()
        }
        return frame
    }

    func advance(to index: Int) {
        state.withLock { state in
            guard state.windowStart != index else { return }
            state.windowStart = index
            evict(&state)
        }
        startDecodingIfNeeded()
    }

    func prefetch(from index: Int) {
        advance(to: index)
        startDecodingIfNeeded()
    }

    func stop() {
        let (task, frames) = state.withLock { state -> (Task<Void, Never>?, [Int: CGImage]) in
            state.isStopped = true
            let task = state.decodeTask
            state.decodeTask = nil
            let frames = state.frames
            state.frames = [:]
            return (task, frames)
        }
        task?.cancel()
        withExtendedLifetime(frames) {}
    }

    func resume() {
        state.withLock { $0.isStopped = false }
    }

    var decodeLog: [Int] {
        state.withLock { $0.decodeLog }
    }

    var isDecoding: Bool {
        state.withLock { $0.decodeTask != nil }
    }

    // MARK: - Decoding

    private func isInWindow(_ index: Int, start: Int) -> Bool {
        guard frameCount > 0 else { return false }
        return ((index - start) % frameCount + frameCount) % frameCount < capacity
    }

    private func evict(_ state: inout State) {
        guard capacity < frameCount else { return }
        let start = state.windowStart
        for index in state.frames.keys where !isInWindow(index, start: start) {
            state.frames[index] = nil
        }
    }

    private func nextIndexToDecode(_ state: State) -> Int? {
        guard frameCount > 0 else { return nil }
        for offset in 0..<capacity {
            let index = (state.windowStart + offset) % frameCount
            if state.frames[index] == nil, !state.failed.contains(index) {
                return index
            }
        }
        return nil
    }

    private func startDecodingIfNeeded() {
        state.withLock { state in
            guard state.decodeTask == nil, !state.isStopped, nextIndexToDecode(state) != nil else { return }
            state.decodeTask = Task.detached(priority: .userInitiated) { [self] in await decodeLoop() }
        }
    }

    private func decodeLoop() async {
        while true {
            let next = state.withLock { state -> Int? in
                guard !state.isStopped, !Task.isCancelled, let next = nextIndexToDecode(state) else {
                    if !Task.isCancelled {
                        state.decodeTask = nil
                    }
                    return nil
                }
                return next
            }
            guard let next else { return }
            let frame = await image.frame(index: next)
            state.withLock { state in
                guard !state.isStopped, !Task.isCancelled else { return }
                state.decodeLog.append(next)
                guard isInWindow(next, start: state.windowStart) else { return }
                if let frame {
                    state.frames[next] = frame
                } else {
                    state.failed.insert(next)
                }
            }
        }
    }
}
