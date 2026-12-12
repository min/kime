import Foundation
@testable import KimeDisplay
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Group: D (display). New tests for asynchronous display: the awaitable `recursivelyEnsureDisplay()`
// and its cancellation, display suspension, synchronous display, subtree rasterization and
// placeholders (upstream ASDisplayNode+AsyncDisplay.mm / ASDisplayNode.mm "Display"; upstream had
// no direct tests for most of these).

/// Shared state of an `AsyncDisplayTestNode`'s drawing, read off the main thread.
private final class AsyncDisplayTestProbe: Sendable {
    let drawCount = Counter()
    let drawStarted = Counter()
    let sawCancellation = Counter()
    let drewOnMain = CallRecorder<Bool>()
    /// While true, drawing waits (polling `isCancelled`) instead of finishing.
    let blocksDrawing = Mutex(false)
    let fillColor: UIColor

    init(fillColor: UIColor = .red) {
        self.fillColor = fillColor
    }
}

/// A node that fills its bounds with the probe's colour and records each draw.
private final class AsyncDisplayTestNode: Node {
    nonisolated let probe: AsyncDisplayTestProbe
    nonisolated private let placeholder = Mutex<UIImage?>(nil)

    nonisolated init(probe: AsyncDisplayTestProbe = AsyncDisplayTestProbe()) {
        self.probe = probe
        super.init()
    }

    nonisolated var testPlaceholderImage: UIImage? {
        get { placeholder.withLock { $0 } }
        set { placeholder.withLock { $0 = newValue } }
    }

    override class var displayFunction: DisplayFunction? {
        .draw { context in
            guard let probe = context.parameters as? AsyncDisplayTestProbe else { return }
            probe.drawStarted.increment()
            probe.drewOnMain.append(Thread.isMainThread)
            // A safety valve against a hung test, not a timing assertion: long enough that the
            // other suites holding the main actor cannot run it out before the test cancels.
            let deadline = Date(timeIntervalSinceNow: 30)
            while probe.blocksDrawing.withLock({ $0 }), Date() < deadline {
                if context.isCancelled() {
                    probe.sawCancellation.increment()
                    return
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            context.cgContext.setFillColor(probe.fillColor.cgColor)
            context.cgContext.fill(context.bounds)
            probe.drawCount.increment()
        }
    }

    override func drawParameters() -> (any Sendable)? {
        probe
    }

    override func placeholderImage() -> UIImage? {
        testPlaceholderImage
    }
}

/// The RGBA colour (0...255) of `image` at `point` (in points), given the image covers `bounds`.
private func pixel(of image: CGImage, at point: CGPoint, bounds: CGRect) -> [UInt8] {
    let scaleX = CGFloat(image.width) / bounds.width
    let scaleY = CGFloat(image.height) / bounds.height
    var bytes = [UInt8](repeating: 0, count: 4)
    bytes.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(
            data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        // Draw the image so that the requested pixel lands on the single-pixel context (origin bottom-left).
        let x = -(point.x * scaleX).rounded(.down)
        let y = -(CGFloat(image.height) - 1 - (point.y * scaleY).rounded(.down))
        context.draw(image, in: CGRect(x: x, y: y, width: CGFloat(image.width), height: CGFloat(image.height)))
    }
    return bytes
}

private func contentsImage(_ contents: Any?) -> CGImage? {
    guard let contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
    return (contents as! CGImage)
}

@Suite @MainActor struct AsyncDisplayTests {
    private func makeTree() -> (root: AsyncDisplayTestNode, nodes: [AsyncDisplayTestNode]) {
        let root = AsyncDisplayTestNode()
        let child = AsyncDisplayTestNode()
        let grandchild = AsyncDisplayTestNode()
        root.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        child.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        grandchild.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        root.add(subnode: child)
        child.add(subnode: grandchild)
        return (root, [root, child, grandchild])
    }

    // new: recursivelyEnsureDisplay() returns after every node in the subtree has displayed its contents
    @Test func recursivelyEnsureDisplayReturnsWhenSubtreeHasContents() async throws {
        let (root, nodes) = makeTree()
        _ = root.view
        for node in nodes {
            #expect(node.contents == nil)
        }

        try await root.ensureDisplay()

        for node in nodes {
            #expect(node.contents != nil, "\(node)")
            #expect(node.probe.drawCount.count == 1)
        }
    }

    // new: cancelling the task awaiting recursivelyEnsureDisplay() cancels the in-flight display
    // (display sentinel bumped, isCancelled true in the display function, contents not applied) and
    // throws CancellationError
    @Test func cancellingRecursivelyEnsureDisplayCancelsInFlightDisplay() async {
        let node = AsyncDisplayTestNode()
        node.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        _ = node.view
        node.probe.blocksDrawing.withLock { $0 = true }
        let sentinelBefore = node.displaySentinel.load(ordering: .relaxed)

        let task = Task { @MainActor in
            try await node.ensureDisplay()
        }
        #expect(await waitUntil { node.probe.drawStarted.count == 1 })

        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }

        #expect(node.displaySentinel.load(ordering: .relaxed) > sentinelBefore)
        #expect(await waitUntil { node.probe.sawCancellation.count == 1 })
        node.probe.blocksDrawing.withLock { $0 = false }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(node.probe.drawCount.count == 0)
        #expect(node.contents == nil)
    }

    // new: while display is suspended the node keeps its contents and skips display; resuming displays again
    @Test func displaySuspensionKeepsContentsAndSkipsDisplay() throws {
        let node = AsyncDisplayTestNode()
        node.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        node.displaysAsynchronously = false
        _ = node.view

        node.ensureDisplay(synchronously: true)
        let contents = try #require(node.contents)
        #expect(node.probe.drawCount.count == 1)

        node.isDisplaySuspended = true
        #expect(node.isDisplaySuspended)
        #expect(node.asyncLayer?.isDisplaySuspended == true)
        node.setNeedsDisplay()
        node.ensureDisplay(synchronously: true)
        node.layer.displayIfNeeded()
        #expect(node.probe.drawCount.count == 1)
        let keptContents = (node.contents as AnyObject) === (contents as AnyObject)
        #expect(keptContents)

        node.isDisplaySuspended = false
        node.ensureDisplay(synchronously: true)
        #expect(node.probe.drawCount.count == 2)
    }

    // new: recursivelySetDisplaySuspended(_:) applies to every node of the subtree
    @Test func recursivelySetDisplaySuspended() {
        let (root, nodes) = makeTree()
        root.set(displaySuspended: true)
        #expect(nodes.allSatisfy { $0.isDisplaySuspended })
        root.set(displaySuspended: false)
        #expect(nodes.allSatisfy { !$0.isDisplaySuspended })
    }

    // new: with displaysAsynchronously = false, display runs synchronously on main and the contents
    // are set before displayIfNeeded() returns
    @Test func synchronousDisplayRunsOnMain() {
        let node = AsyncDisplayTestNode()
        node.displaysAsynchronously = false
        #expect(!node.displaysAsynchronously)
        node.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        let layer = node.layer
        #expect(node.asyncLayer?.displaysAsynchronously == false)

        layer.setNeedsDisplay()
        layer.displayIfNeeded()

        #expect(node.contents != nil)
        #expect(node.probe.drewOnMain.values == [true])
    }

    // new: asynchronous display draws off the main thread and applies contents later on main
    @Test func asynchronousDisplayRunsOffMain() {
        let node = AsyncDisplayTestNode()
        #expect(node.displaysAsynchronously)
        node.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        let layer = node.layer

        layer.setNeedsDisplay()
        layer.displayIfNeeded()

        #expect(runRunLoop(until: { node.contents != nil }))
        #expect(node.probe.drewOnMain.values == [false])
    }

    // new: subtree rasterization draws the subnodes into the parent's contents; subnodes get no contents of their own
    @Test func subtreeRasterizationDrawsSubnodesIntoParent() throws {
        let parent = AsyncDisplayTestNode(probe: AsyncDisplayTestProbe(fillColor: .white))
        parent.enableSubtreeRasterization()
        #expect(parent.rasterizesSubtree)
        parent.backgroundColor = .white
        parent.displaysAsynchronously = false
        let bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        parent.frame = bounds

        let child = AsyncDisplayTestNode(probe: AsyncDisplayTestProbe(fillColor: .red))
        child.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        parent.add(subnode: child)
        #expect(child.isRasterizedByAncestor)

        _ = parent.view
        parent.ensureDisplay(synchronously: true)

        let image = try #require(contentsImage(parent.contents))
        #expect(child.contents == nil)
        #expect(child.probe.drawCount.count == 1)

        let inside = pixel(of: image, at: CGPoint(x: 5, y: 5), bounds: bounds)
        let outside = pixel(of: image, at: CGPoint(x: 15, y: 15), bounds: bounds)
        #expect(inside == [255, 0, 0, 255], "child drawn into the parent at its frame")
        #expect(outside == [255, 255, 255, 255], "parent content outside the child")
    }

    // new: with placeholders enabled, the placeholder layer is shown until display completes, then removed
    @Test func placeholderShownUntilDisplayCompletes() {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        let node = AsyncDisplayTestNode()
        node.testPlaceholderImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        node.placeholderEnabled = true
        node.probe.blocksDrawing.withLock { $0 = true }
        node.frame = window.bounds
        window.add(subnode: node)
        window.makeKeyAndVisible()

        #expect(runRunLoop(until: { node.probe.drawStarted.count == 1 }))
        let placeholderLayer = node.placeholderLayer
        #expect(placeholderLayer != nil)
        #expect(placeholderLayer?.superlayer === node.layer)
        #expect(placeholderLayer?.zPosition == 9999)
        #expect(placeholderLayer?.contents != nil)
        #expect(node.contents == nil)

        node.probe.blocksDrawing.withLock { $0 = false }
        #expect(runRunLoop(until: { node.contents != nil }))
        #expect(runRunLoop(until: { node.placeholderLayer?.superlayer == nil }))
    }

    // new: non-displaying container nodes do not trigger setNeedsDisplay on enterHierarchy
    @Test func nonDisplayingContainerSkipsNeedsDisplayOnEnterHierarchy() {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        let container = Node()
        container.backgroundColor = .red
        container.frame = window.bounds
        let containerLayer = container.layer
        containerLayer.displayIfNeeded()
        #expect(!containerLayer.needsDisplay())

        window.add(subnode: container)
        window.makeKeyAndVisible()

        #expect(!containerLayer.needsDisplay())
    }
}
