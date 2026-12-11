import Foundation
import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// Regression tests for KimeMarkdownUI audit fixes (C1, C2, C3, B1, B4, B5, B8, B10, P8, P10).
@Suite(.serialized) struct MarkdownAuditCorrectnessTests {
    // MARK: C1 — Loaded MarkdownNode retain cycle

    #if !os(tvOS)
        @Test @MainActor func loadedSelectableMarkdownNodeDeallocates() async {
            let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
            weak var weakNode: MarkdownNode?
            weak var weakStorage: MarkdownSelectionStorage?
            weak var weakEnvironment: MarkdownEnvironment?

            do {
                let environment = MarkdownEnvironment(
                    imageLoader: FakeImageLoader(),
                    imageCache: nil
                )
                let node = MarkdownNode(
                    document: doc(paragraph(1, "Hello selectable world.")),
                    environment: environment
                )
                #expect(node.isSelectable)
                let size = layOut(node, width: 320)
                node.frame = CGRect(origin: .zero, size: size)
                window.addSubview(node.view)
                node.setNeedsLayout()
                node.layoutIfNeeded()
                #expect(node.isLoaded)
                #expect(node.selectionStorage.inputView.withLock { $0 } != nil)

                weakNode = node
                weakStorage = node.selectionStorage
                weakEnvironment = environment
                node.view.removeFromSuperview()
            }

            await Task.yield()
            #expect(weakNode == nil, "Loaded selectable MarkdownNode leaked via MarkdownTextInputView.onCopy")
            #expect(weakStorage == nil)
            #expect(weakEnvironment == nil)
        }
    #endif

    // MARK: C2 — O(2^N) math waiter explosion

    @Test func twelvePendingMathFormulasRebuildLinearly() async {
        let renderer = GatedMathRenderer()
        let environment = MarkdownEnvironment(mathRenderer: renderer)
        var inlines: [MarkdownInline] = []
        for index in 1...12 {
            inlines.append(.math("x_\(index)"))
            inlines.append(.text(" "))
        }
        let block = paragraph(1, inlines: inlines)
        let node = MarkdownTextBlockNode(block: block, environment: environment, context: .topLevel)

        let rebuildCount = Atomic<Int>(0)
        // Initial apply registers 12 pending formulas.
        node.rebuild(previous: nil)

        // Wait until all 12 render requests have started and suspended at their gates.
        await waitUntil { renderer.waitingKeys().count == 12 }

        // Release formulas one by one: previously each completion caused all remaining keys
        // to double their waiters (2^11 = 2048 calls). With owner deduplication each key holds
        // at most 1 waiter for this block.
        for index in 1...12 {
            let maxWaitersBefore = environment.shared.withLock { state in
                state.mathWaiters.values.map(\.count).max() ?? 0
            }
            #expect(maxWaitersBefore <= 1, "Duplicate waiters accumulated before releasing formula \(index)")
            renderer.release(latex: "x_\(index)")
            await waitUntil {
                environment.shared.withLock { state in
                    state.mathImages.keys.contains { $0.latex == "x_\(index)" }
                        && !state.mathWaiters.keys.contains { $0.latex == "x_\(index)" }
                }
            }
            rebuildCount.add(1, ordering: .relaxed)
        }
        await environment.waitForPendingWork()

        let remainingWaiters = environment.shared.withLock { $0.mathWaiters.count }
        #expect(remainingWaiters == 0)
        #expect(rebuildCount.load(ordering: .relaxed) == 12)
        // Verify direct loadMath waiter deduplication for an owner across repeated calls.
        let directCalls = Atomic<Int>(0)
        let directOwner = ObjectIdentifier(node)
        let directRenderer = GatedMathRenderer()
        let directEnv = MarkdownEnvironment(mathRenderer: directRenderer)
        let keys = (1...12).map { index in
            MarkdownEnvironment.MathKey(
                latex: "y_\(index)",
                isDisplay: false,
                fontSize: 16,
                color: .label,
                scale: 2
            )
        }
        let remainingKeys = Mutex(keys)
        @Sendable func registerRemaining() {
            let pending = remainingKeys.withLock { $0 }
            directEnv.loadMath(keys: pending, owner: directOwner) {
                directCalls.add(1, ordering: .relaxed)
                registerRemaining()
            }
        }
        registerRemaining()
        await waitUntil { directRenderer.waitingKeys().count == 12 }
        for index in 1...12 {
            remainingKeys.withLock { $0.removeAll { $0.latex == "y_\(index)" } }
            directRenderer.release(latex: "y_\(index)")
            await waitUntil {
                directEnv.shared.withLock { state in
                    state.mathImages.keys.contains { $0.latex == "y_\(index)" }
                }
            }
        }
        await directEnv.waitForPendingWork()
        #expect(directCalls.load(ordering: .relaxed) == 12)
    }

    // MARK: B5 — Unbounded failed inline-image retries

    @Test func failedInlineImageIsNotRetriedAcrossStreamingUpdates() async {
        let failingLoader = FailingImageLoader()
        let environment = MarkdownEnvironment(imageLoader: failingLoader, imageCache: nil)
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment)

        for chunk in 1...6 {
            node.document = doc(paragraph(1, inlines: [
                .image(MarkdownImage(source: "https://example.com/missing.png", alternative: [.text("broken")])),
                .text(" chunk \(chunk)"),
            ]))
            await environment.waitForPendingWork()
        }
        #expect(failingLoader.attempts.load(ordering: .relaxed) == 1)

        // Changing the image loader clears the failure set so a working loader can succeed.
        let workingLoader = FakeImageLoader(size: CGSize(width: 24, height: 24))
        environment.imageLoader = workingLoader
        node.restyle()
        await environment.waitForPendingWork()
        #expect(workingLoader.requests.withLock { $0.count } == 1)
        let url = URL(string: "https://example.com/missing.png")
        #expect(url.flatMap { environment.inlineImage(url: $0) } != nil)
    }

    // MARK: B4 — Finished background tasks drain without waitForPendingWork

    @Test func finishedTasksDrainWithoutWaitForPendingWork() async {
        let environment = MarkdownEnvironment()
        let completed = Atomic<Int>(0)
        for _ in 0..<200 {
            environment.run {
                completed.add(1, ordering: .relaxed)
            }
        }
        await waitUntil(timeout: 5.0) {
            completed.load(ordering: .relaxed) == 200
                && environment.shared.withLock { $0.tasks.isEmpty && $0.completedTasks.isEmpty }
        }
        let (tasksCount, completedCount) = environment.shared.withLock { state in
            (state.tasks.count, state.completedTasks.count)
        }
        #expect(tasksCount == 0)
        #expect(completedCount == 0)
    }

    // MARK: B1 — Duplicate-URL, rewritten-URL, animated block images & pure layout

    @Test @MainActor func duplicateURLPlainAndLinkedBlockImagesBothResize() async throws {
        let loader = FakeImageLoader(size: CGSize(width: 200, height: 400))
        var style = MarkdownStyle.default
        style.image.placeholderHeight = 120
        let environment = MarkdownEnvironment(style: style, imageLoader: loader, imageCache: nil)

        let imageURL = "https://example.com/shared.png"
        let plainBlock = image(1, source: imageURL, alt: "plain")
        let linkedBlock = MarkdownBlock(
            id: id(2),
            content: .paragraph([
                .link(MarkdownLink(
                    destination: "https://example.com/target",
                    content: [.image(MarkdownImage(source: imageURL, alternative: [.text("linked")]))]
                )),
            ])
        )
        let node = MarkdownNode(document: doc(plainBlock, linkedBlock), environment: environment)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 1000))
        let initialSize = layOut(node, width: 300)
        node.frame = CGRect(origin: .zero, size: initialSize)
        window.addSubview(node.view)
        node.layoutIfNeeded()

        let first = try #require(node.blockNodes[0] as? MarkdownImageBlockNode)
        let second = try #require(node.blockNodes[1] as? MarkdownImageBlockNode)
        // Pure layout must not mutate imageNode.style.preferredSize.
        #expect(first.imageNode.style.preferredSize == .zero)
        #expect(second.imageNode.style.preferredSize == .zero)

        await waitUntil(timeout: 5.0) {
            first.imageNode.image != nil && second.imageNode.image != nil
                && first.imageNode.backgroundColor == nil && second.imageNode.backgroundColor == nil
        }

        let resizedFirst = layOut(first, width: 300)
        let resizedSecond = layOut(second, width: 300)
        #expect(resizedFirst.height == 400)
        #expect(resizedSecond.height == 400)
        #expect(first.imageNode.style.preferredSize == .zero)
        #expect(second.imageNode.style.preferredSize == .zero)
        node.view.removeFromSuperview()
    }

    @Test @MainActor func rewrittenRequestURLAndAnimatedImageBlockResize() async throws {
        let animatedLoader = FakeAnimatedImageLoader(size: CGSize(width: 150, height: 300))
        var style = MarkdownStyle.default
        style.image.placeholderHeight = 100
        let environment = MarkdownEnvironment(style: style, imageLoader: animatedLoader, imageCache: nil)
        environment.imageRequestModifier = { request in
            if let rewritten = URL(string: "https://cdn.example.com/rewritten.gif") {
                request.url = rewritten
            }
        }
        let node = MarkdownNode(
            document: doc(image(1, source: "https://example.com/original.gif", alt: "anim")),
            environment: environment
        )
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        let initialSize = layOut(node, width: 300)
        node.frame = CGRect(origin: .zero, size: initialSize)
        window.addSubview(node.view)
        node.layoutIfNeeded()

        let block = try #require(node.blockNodes[0] as? MarkdownImageBlockNode)
        #expect(block.imageNode.backgroundColor != nil)

        await waitUntil(timeout: 5.0) {
            block.imageNode.animatedImage != nil && block.imageNode.backgroundColor == nil
        }

        let originalURL = try #require(URL(string: "https://example.com/original.gif"))
        #expect(environment.imageSize(url: originalURL) == CGSize(width: 150, height: 300))
        let resized = layOut(block, width: 300)
        #expect(resized.height == 300)
        node.view.removeFromSuperview()
    }

    // MARK: C3 — Off-main updates and resourceDidLoad on loaded blocks

    @Test @MainActor func offMainUpdatesOnLoadedBlocksRespectThreadAffinity() async throws {
        let environment = MarkdownEnvironment(
            mathRenderer: BoxMathRenderer(),
            imageLoader: FakeImageLoader(),
            imageCache: nil
        )
        environment.onTaskToggle = { _, _ in }
        let node = MarkdownNode(
            document: doc(
                image(1, source: "https://example.com/a.png", alt: "Initial alt"),
                details(2, summary: "Summary A", open: false, paragraph(21, "Body")),
                list(3, item(31, task: .unchecked, paragraph(311, "Task A"))),
                math(4, "E=mc^2")
            ),
            environment: environment
        )
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let size = layOut(node, width: 320)
        node.frame = CGRect(origin: .zero, size: size)
        window.addSubview(node.view)
        node.layoutIfNeeded()

        let imageBlock = try #require(node.blockNodes[0] as? MarkdownImageBlockNode)
        let detailsBlock = try #require(node.blockNodes[1] as? MarkdownDetailsBlockNode)
        let listBlock = try #require(node.blockNodes[2] as? MarkdownListBlockNode)
        let mathBlock = try #require(node.blockNodes[3] as? MarkdownMathBlockNode)
        #expect(imageBlock.isLoaded)
        #expect(detailsBlock.isLoaded)
        #expect(listBlock.isLoaded)
        #expect(mathBlock.isLoaded)

        // Update all loaded blocks from a background thread (should dispatch bridged accessibility writes).
        await Task.detached {
            node.document = doc(
                image(1, source: "https://example.com/a.png", alt: "Updated alt"),
                details(2, summary: "Summary B", open: true, paragraph(21, "Body updated")),
                list(3, item(31, task: .checked, paragraph(311, "Task A"))),
                math(4, "a^2+b^2=c^2")
            )
            mathBlock.resourceDidLoad()
        }.value

        await environment.waitForPendingWork()
        await waitUntil(timeout: 5.0) {
            imageBlock.imageNode.accessibilityLabel == "Updated alt"
                && detailsBlock.summaryRow.accessibilityLabel == "Summary B"
                && detailsBlock.summaryRow.accessibilityValue == "Expanded"
                && listBlock.items[0].checkbox.accessibilityLabel == "Checked"
                && listBlock.items[0].checkbox.accessibilityValue == "1"
        }
        node.view.removeFromSuperview()
    }

    // MARK: B8 — blockNodeProvider reuse, restyle fallback, and custom block invalidation

    @Test func blockNodeProviderReuseRestyleFallbackAndInvalidation() throws {
        let providerCalls = Mutex<[MarkdownBlockID]>([])
        let shouldProvide = Atomic<Bool>(true)
        let customNode = Node()
        customNode.style.preferredSize = CGSize(width: 120, height: 60)

        let environment = MarkdownEnvironment()
        environment.blockNodeProvider = { block in
            providerCalls.withLock { $0.append(block.id) }
            guard shouldProvide.load(ordering: .relaxed) else { return nil }
            if case .codeBlock = block.content {
                return customNode
            }
            return nil
        }

        let first = paragraph(1, "Unchanged")
        let second = code(2, "v1", language: "chart")
        let node = MarkdownNode(document: doc(first, second), environment: environment)
        let customHost = try #require(node.blockNodes[1] as? MarkdownCustomBlockNode)
        providerCalls.withLock { $0.removeAll() }

        // Updating only block 2 should NOT re-invoke blockNodeProvider for unchanged block 1.
        node.document = doc(first, code(2, "v2", language: "chart"))
        #expect(providerCalls.withLock { $0 } == [id(2)])
        #expect(node.blockNodes[1] === customHost)

        // Updating customHost with unchanged content + same node + restyle: false does not invalidate layout.
        _ = layOut(customHost, width: 300)
        let beforeLayouts = customHost.layoutComputations.load(ordering: .relaxed)
        customHost.update(block: customHost.block, provided: customNode, restyle: false)
        _ = layOut(customHost, width: 300)
        #expect(customHost.layoutComputations.load(ordering: .relaxed) == beforeLayouts)

        // When provider returns nil during restyle, fall back to a built-in node instead of stale custom host.
        shouldProvide.store(false, ordering: .relaxed)
        let fallback = MarkdownBlockNode.node(
            block: customHost.block,
            reusing: customHost,
            environment: environment,
            context: .topLevel,
            restyle: true
        )
        #expect(!(fallback is MarkdownCustomBlockNode))
        #expect(fallback is MarkdownCodeBlockNode)
    }

    // MARK: P8 + B10 — List marker measurement and interactive checkbox VoiceOver

    @Test func interactiveTaskListDoesNotDuplicateVoiceOverAnnouncement() throws {
        let environment = MarkdownEnvironment()
        let taskListBlock = list(
            1,
            item(10, task: .unchecked, paragraph(100, "Buy milk")),
            item(11, task: .checked, paragraph(110, "Walk dog"))
        )

        // Read-only (no onTaskToggle): uses canvas (no checkbox views); labels include status prefix.
        let listNode = try #require(
            MarkdownBlockNode.make(block: taskListBlock, environment: environment, context: .topLevel)
                as? MarkdownListBlockNode
        )
        let canvas = try #require(listNode.canvasNode)
        #expect(listNode.items.isEmpty)
        #expect(canvas.rows[0].accessibilityLabel == "Unchecked, Buy milk")
        #expect(canvas.rows[1].accessibilityLabel == "Checked, Walk dog")

        // Interactive (onTaskToggle set): checkbox announces Checked/Unchecked; text node has NO duplicate prefix.
        environment.onTaskToggle = { _, _ in }
        listNode.restyle()
        let firstText = try #require((listNode.items[0].children[0] as? MarkdownTextBlockNode)?.textNode)
        let secondText = try #require((listNode.items[1].children[0] as? MarkdownTextBlockNode)?.textNode)
        #expect(listNode.items[0].checkbox.isAccessibilityElement)
        #expect(listNode.items[0].checkbox.accessibilityLabel == "Unchecked")
        #expect(firstText.defaultAccessibilityLabel == "Buy milk")
        #expect(listNode.items[1].checkbox.accessibilityLabel == "Checked")
        #expect(secondText.defaultAccessibilityLabel == "Walk dog")
    }

    // MARK: P10 + B10 — MarkdownTextInputView lazy Select All, direction bounds, emoji surrogates

    #if !os(tvOS)
        @Test @MainActor func canPerformActionSelectAllStaysLazyWithoutSelection() {
            let harness = SelectionHarness(doc(paragraph(1, "Hello world")))
            defer { harness.tearDown() }
            #expect(!harness.controller.hasIndex)
            #expect(!harness.controller.isActive)

            let canSelectAll = harness.input.canPerformAction(
                #selector(UIResponderStandardEditActions.selectAll(_:)),
                withSender: nil
            )
            #expect(canSelectAll)
            #expect(!harness.controller.hasIndex)
            #expect(!harness.controller.isActive)

            // Empty / image-only document reports false without activating the index.
            let imageOnlyHarness = SelectionHarness(doc(image(1, source: "https://example.com/a.png", alt: "pic")))
            defer { imageOnlyHarness.tearDown() }
            #expect(!imageOnlyHarness.input.canPerformAction(
                #selector(UIResponderStandardEditActions.selectAll(_:)),
                withSender: nil
            ))
            #expect(!imageOnlyHarness.controller.hasIndex)
            #expect(!imageOnlyHarness.controller.isActive)
        }

        @Test @MainActor func positionInDirectionReturnsNilOutOfBoundsAndExtendsEmojiIntact() throws {
            let textContent = "A😀👨‍👩‍👧‍👦B"
            let harness = SelectionHarness(doc(paragraph(1, textContent)))
            defer { harness.tearDown() }
            let input = harness.input
            let length = (textContent as NSString).length

            // position(from:in:offset:) returns nil past 0 or length instead of clamping.
            #expect(input.position(from: MarkdownTextPosition(offset: 0), in: .left, offset: 1) == nil)
            #expect(input.position(from: MarkdownTextPosition(offset: length), in: .right, offset: 1) == nil)
            #expect(harness.offset(input.position(from: MarkdownTextPosition(offset: 1), in: .left, offset: 1)) == 0)
            #expect(harness.offset(input.position(from: MarkdownTextPosition(offset: 0), in: .right, offset: 1)) == 1)

            // characterRange(byExtending:in:) respects surrogate pairs & composed emoji sequences.
            let emojiRight = try #require(
                input.characterRange(byExtending: MarkdownTextPosition(offset: 1), in: .right) as? MarkdownTextRange
            )
            #expect(emojiRight.range == NSRange(location: 1, length: 2))
            #expect(input.text(in: emojiRight) == "😀")

            let emojiLeft = try #require(
                input.characterRange(byExtending: MarkdownTextPosition(offset: 3), in: .left) as? MarkdownTextRange
            )
            #expect(emojiLeft.range == NSRange(location: 1, length: 2))
            #expect(input.text(in: emojiLeft) == "😀")

            let familyRight = try #require(
                input.characterRange(byExtending: MarkdownTextPosition(offset: 3), in: .right) as? MarkdownTextRange
            )
            #expect(input.text(in: familyRight) == "👨‍👩‍👧‍👦")

            let familyLeft = try #require(
                input.characterRange(
                    byExtending: MarkdownTextPosition(offset: length - 1),
                    in: .left
                ) as? MarkdownTextRange
            )
            #expect(input.text(in: familyLeft) == "👨‍👩‍👧‍👦")
        }
    #endif
}

// MARK: Test helpers

/// Math renderer that suspends each formula on its own continuation until released by the test.
private final class GatedMathRenderer: MarkdownMathRenderer {
    private let continuations = Mutex<[String: [CheckedContinuation<Void, Never>]]>([:])

    func waitingKeys() -> Set<String> {
        continuations.withLock { Set($0.keys) }
    }

    func release(latex: String) {
        let pending = continuations.withLock { $0.removeValue(forKey: latex) ?? [] }
        for continuation in pending {
            continuation.resume()
        }
    }

    func image(
        latex: String,
        isDisplay: Bool,
        fontSize: CGFloat,
        color: UIColor,
        scale: CGFloat
    ) async -> MarkdownMathImage? {
        await withCheckedContinuation { continuation in
            continuations.withLock { $0[latex, default: []].append(continuation) }
        }
        let size = CGSize(width: 20, height: 14)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return MarkdownMathImage(image: image, descent: 2)
    }
}

private final class FailingImageLoader: ImageLoader {
    struct LoadFailure: Error {}

    let attempts = Atomic<Int>(0)

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        attempts.add(1, ordering: .relaxed)
        throw LoadFailure()
    }
}

private final class FakeAnimatedImage: AnimatedImage {
    let coverImage: UIImage?
    let frameCount = 2
    let loopCount = 0

    init(size: CGSize) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        coverImage = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemPurple.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func duration(index: Int) -> CFTimeInterval {
        0.1
    }

    func frame(index: Int) async -> CGImage? {
        coverImage?.cgImage
    }
}

private final class FakeAnimatedImageLoader: ImageLoader {
    let size: CGSize

    init(size: CGSize) {
        self.size = size
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        ImageResponse(content: .animated(image: FakeAnimatedImage(size: size)), source: .network)
    }
}
