import AsyncDisplayKit
import UIKit
import XCTest

// Texture side of the side-by-side benchmarks. KimeBench/KimeBenchTests.swift runs the same
// scenarios, with the same names, parameters and data, against Kime. Keep them in step.

@MainActor final class TextureBench: XCTestCase {
    private let widthRange = ASSizeRange(
        min: CGSize(width: BenchConfig.layoutWidth, height: 0),
        max: CGSize(width: BenchConfig.layoutWidth, height: .infinity)
    )
    private let textRange = ASSizeRange(min: .zero, max: CGSize(width: BenchConfig.textWidth, height: .infinity))

    private func makeTrees(count: Int, seed: UInt64) -> [TextureFeedCell] {
        let items = BenchData.feedItems(count: count, seed: seed)
        var nodes: [TextureFeedCell] = []
        Bench.offMain { nodes = items.map { TextureFeedCell(item: $0) } }
        return nodes
    }

    // MARK: 1. Node creation

    func testNodeCreation() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let items = BenchData.feedItems(
                count: BenchConfig.feedTreeCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            var nodes: [TextureFeedCell] = []
            Bench.measureOffMain(self) { nodes = items.map { TextureFeedCell(item: $0) } }
            XCTAssertEqual(nodes.count, BenchConfig.feedTreeCount)
        }
    }

    // MARK: 2. Layout

    func testLayoutSerial() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let nodes = makeTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            let range = widthRange
            Bench.begin(self)
            Bench.offMain {
                for node in nodes {
                    _ = node.layoutThatFits(range)
                }
            }
            Bench.end(self)
            // Keep the trees alive past the measured window: otherwise Swift may release them at their
            // last use inside it, and their teardown is not what this scenario measures.
            withExtendedLifetime(nodes) {}
        }
    }

    func testLayoutConcurrent() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let nodes = makeTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            let range = widthRange
            let slices = Bench.slices(nodes.count, parts: BenchConfig.concurrentLayoutTasks)
            Bench.begin(self)
            Bench.concurrently(slices.count) { part in
                for index in slices[part] {
                    _ = nodes[index].layoutThatFits(range)
                }
            }
            Bench.end(self)
            // Keep the trees alive past the measured window: otherwise Swift may release them at their
            // last use inside it, and their teardown is not what this scenario measures.
            withExtendedLifetime(nodes) {}
        }
    }

    // MARK: 3. Text measurement

    func testTextMeasurement() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let strings = BenchData.measurementStrings(
                count: BenchConfig.textCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let nodes = strings.map { _ in ASTextNode2() }
            Bench.begin(self)
            for (node, string) in zip(nodes, strings) {
                node.attributedText = string
                _ = node.layoutThatFits(textRange)
            }
            Bench.end(self)
            // Keep the trees alive past the measured window: otherwise Swift may release them at their
            // last use inside it, and their teardown is not what this scenario measures.
            withExtendedLifetime(nodes) {}
        }
    }

    /// Reference row: the same strings measured by UIKit (`boundingRect`), no framework involved.
    func testTextMeasurementUIKit() {
        var iteration: UInt64 = 0
        let size = CGSize(width: BenchConfig.textWidth, height: .greatestFiniteMagnitude)
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let strings = BenchData.measurementStrings(
                count: BenchConfig.textCount,
                seed: BenchConfig.seed("testTextMeasurement()", iteration)
            )
            iteration += 1
            Bench.begin(self)
            for string in strings {
                _ = string.boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
            Bench.end(self)
        }
    }

    // MARK: 4. Display

    func testDisplay() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let nodes = makeTrees(count: BenchConfig.displayTreeCount, seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            for node in nodes {
                let layout = node.layoutThatFits(widthRange)
                node.frame = CGRect(origin: .zero, size: layout.size)
                node.view.layoutIfNeeded()
            }
            Bench.begin(self)
            for node in nodes {
                node.recursivelyEnsureDisplaySynchronously(true)
            }
            Bench.end(self)
            XCTAssertNotNil(nodes[0].body.layer.contents, "text was not rendered")
            XCTAssertNotNil(nodes[0].photo.layer.contents, "image was not rendered")
        }
    }

    // MARK: 5. Collection batch update

    func testCollectionBatchUpdate() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let source = TextureListSource(
                items: BenchData.feedItems(
                    count: BenchConfig.batchInsertCount,
                    seed: BenchConfig.seed(#function, iteration)
                ), count: 0
            )
            iteration += 1
            let collection = ASCollectionNode(collectionViewLayout: Bench.flowLayout())
            collection.dataSource = source
            collection.delegate = source
            collection.frame = host.bounds
            host.addSubview(collection.view)
            collection.view.layoutIfNeeded()
            collection.waitUntilAllUpdatesAreProcessed()
            Bench.settle(0.1)

            let indexPaths = (0..<BenchConfig.batchInsertCount).map { IndexPath(item: $0, section: 0) }
            Bench.begin(self)
            source.count = BenchConfig.batchInsertCount
            collection.performBatch(
                animated: false,
                updates: { collection.insertItems(at: indexPaths) },
                completion: nil
            )
            collection.waitUntilAllUpdatesAreProcessed()
            collection.view.layoutIfNeeded()
            Bench.end(self)

            XCTAssertEqual(collection.numberOfItems(inSection: 0), BenchConfig.batchInsertCount)
            XCTAssertFalse(collection.visibleNodes.isEmpty, "no visible cells")
            collection.view.removeFromSuperview()
            Bench.settle(0.1)
        }
    }

    // MARK: 6. Scrolling

    func testScrolling() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollMetrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let source = TextureListSource(
                items: BenchData.feedItems(
                    count: BenchConfig.scrollCellCount,
                    seed: BenchConfig.seed(#function, iteration)
                ),
                count: BenchConfig.scrollCellCount
            )
            iteration += 1
            let collection = ASCollectionNode(collectionViewLayout: Bench.flowLayout())
            collection.dataSource = source
            collection.delegate = source
            collection.frame = host.bounds
            host.addSubview(collection.view)
            collection.reloadData()
            collection.waitUntilAllUpdatesAreProcessed()
            collection.view.layoutIfNeeded()
            Bench.settle(0.5)
            XCTAssertGreaterThan(collection.view.contentSize.height, BenchConfig.scrollDistance + host.bounds.height)

            Bench.begin(self)
            ScrollDriver(scrollView: collection.view).run()
            Bench.end(self)

            collection.view.removeFromSuperview()
            Bench.settle(0.2)
        }
    }

    /// Scenario 6 again, looking at what is on screen instead of at the clock: on every frame, how
    /// much of the visible area is covered by layers whose contents have not arrived yet. Not timed
    /// (the sampling itself costs main-thread time).
    func testScrollingContent() {
        scrollSamplingContent(
            step: BenchConfig.scrollStepPerFrame,
            distance: BenchConfig.scrollDistance
        )
    }

    /// The same at five times the speed (a hard fling: 200 pt per frame, 24,000 pt/s), where the
    /// preload and display ranges can no longer be expected to keep ahead of the scroll.
    func testScrollingContentFling() {
        scrollSamplingContent(
            step: BenchConfig.scrollStepPerFrame * 5,
            distance: BenchConfig.scrollDistance * 3
        )
    }

    private func scrollSamplingContent(step: CGFloat, distance: CGFloat, function: String = #function) {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollContentMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let source = TextureListSource(
                items: BenchData.feedItems(
                    count: BenchConfig.scrollCellCount,
                    seed: BenchConfig.seed(function, iteration)
                ),
                count: BenchConfig.scrollCellCount
            )
            iteration += 1
            let collection = ASCollectionNode(collectionViewLayout: Bench.flowLayout())
            collection.dataSource = source
            collection.delegate = source
            collection.frame = host.bounds
            host.addSubview(collection.view)
            collection.reloadData()
            collection.waitUntilAllUpdatesAreProcessed()
            collection.view.layoutIfNeeded()
            Bench.settle(0.5)

            let driver = ScrollDriver(scrollView: collection.view, distance: distance, step: step)
            driver.samplesContent = true
            Bench.begin(self)
            driver.run()
            Bench.end(self)

            collection.view.removeFromSuperview()
            Bench.settle(0.2)
        }
    }

    // MARK: 8. Extended scenarios (complex layouts, network images, video, maps)

    private func makeComplexTrees(count: Int, seed: UInt64) -> [TextureComplexCardCell] {
        let items = BenchExtendedData.complexItems(count: count, seed: seed)
        var nodes: [TextureComplexCardCell] = []
        Bench.offMain { nodes = items.map { TextureComplexCardCell(item: $0) } }
        return nodes
    }

    func testComplexNodeCreation() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let items = BenchExtendedData.complexItems(
                count: BenchExtendedData.complexCellCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            var nodes: [TextureComplexCardCell] = []
            Bench.measureOffMain(self) { nodes = items.map { TextureComplexCardCell(item: $0) } }
            XCTAssertEqual(nodes.count, BenchExtendedData.complexCellCount)
        }
    }

    func testComplexLayoutConcurrent() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let nodes = makeComplexTrees(
                count: BenchExtendedData.complexCellCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let range = widthRange
            let slices = Bench.slices(nodes.count, parts: BenchConfig.concurrentLayoutTasks)
            Bench.begin(self)
            Bench.concurrently(slices.count) { part in
                for index in slices[part] {
                    _ = nodes[index].layoutThatFits(range)
                }
            }
            Bench.end(self)
            withExtendedLifetime(nodes) {}
        }
    }

    func testComplexDisplay() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let nodes = makeComplexTrees(
                count: BenchExtendedData.complexDisplayCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            for node in nodes {
                let layout = node.layoutThatFits(widthRange)
                node.frame = CGRect(origin: .zero, size: layout.size)
                node.view.layoutIfNeeded()
            }
            Bench.begin(self)
            for node in nodes {
                node.recursivelyEnsureDisplaySynchronously(true)
            }
            Bench.end(self)
            XCTAssertNotNil(nodes[0].body.layer.contents, "complex body was not rendered")
            XCTAssertNotNil(nodes[0].avatar.layer.contents, "complex avatar was not rendered")
        }
    }

    func testComplexScrolling() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let items = BenchExtendedData.complexItems(
                count: BenchExtendedData.complexCellCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let source = TextureBlockListSource(count: items.count) { index in
                let item = items[index]
                return { TextureComplexCardCell(item: item) }
            }
            scrollCollection(source: source, in: host, distance: BenchConfig.scrollDistance)
        }
    }

    func testNetworkImagesScrolling() {
        BenchImageStore.warmUp()
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let items = BenchExtendedData.networkItems(
                count: BenchExtendedData.networkScrollCellCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let pipeline = TextureBenchImagePipeline()
            let source = TextureBlockListSource(count: items.count) { index in
                let item = items[index]
                return { TextureNetworkFeedCell(item: item, pipeline: pipeline) }
            }
            scrollCollection(source: source, in: host, distance: BenchConfig.scrollDistance)
        }
    }

    func testVideoScrolling() {
        BenchImageStore.warmUp()
        _ = BenchVideoAsset.url
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let items = BenchExtendedData.videoItems(
                count: BenchExtendedData.videoScrollCellCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let pipeline = TextureBenchImagePipeline()
            let source = TextureBlockListSource(count: items.count) { index in
                let item = items[index]
                return { TextureVideoFeedCell(item: item, pipeline: pipeline) }
            }
            scrollCollection(source: source, in: host, distance: BenchExtendedData.mediaScrollDistance)
        }
    }

    func testMapScrolling() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let items = BenchExtendedData.mapItems(
                count: BenchExtendedData.mapScrollCellCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let source = TextureBlockListSource(count: items.count) { index in
                let item = items[index]
                return { TextureMapFeedCell(item: item) }
            }
            scrollCollection(source: source, in: host, distance: BenchExtendedData.mediaScrollDistance)
        }
    }

    private func scrollCollection(source: TextureBlockListSource, in host: UIView, distance: CGFloat) {
        let collection = ASCollectionNode(collectionViewLayout: Bench.flowLayout())
        collection.dataSource = source
        collection.delegate = source
        collection.frame = host.bounds
        host.addSubview(collection.view)
        collection.reloadData()
        collection.waitUntilAllUpdatesAreProcessed()
        collection.view.layoutIfNeeded()
        Bench.settle(0.5)
        XCTAssertGreaterThan(collection.view.contentSize.height, distance + host.bounds.height)

        Bench.begin(self)
        ScrollDriver(scrollView: collection.view, distance: distance).run()
        Bench.end(self)

        collection.view.removeFromSuperview()
        Bench.settle(0.2)
    }

    func testExtendedSanityChecksums() {
        let complexNodes = makeComplexTrees(count: 200, seed: BenchConfig.seed)
        let complexHeight = complexNodes.reduce(0) { $0 + $1.layoutThatFits(widthRange).size.height }
        XCTContext.runActivity(named: String(format: "checksum complexHeight=%.1f", complexHeight)) { _ in }
    }

    // MARK: Sanity (not measured)

    /// Logs the summed layout heights and text sizes so the two targets can be checked for
    /// identical work (the values should match closely between KimeBench and TextureBench).
    func testSanityChecksums() {
        let nodes = makeTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed)
        let feedHeight = nodes.reduce(0) { $0 + $1.layoutThatFits(widthRange).size.height }
        let strings = BenchData.measurementStrings(count: BenchConfig.textCount, seed: BenchConfig.seed)
        var textHeight: CGFloat = 0
        for string in strings {
            let node = ASTextNode2()
            node.attributedText = string
            textHeight += node.layoutThatFits(textRange).size.height
        }
        XCTContext.runActivity(named: String(
            format: "checksum feedHeight=%.1f textHeight=%.1f",
            feedHeight,
            textHeight
        )) { _ in }
    }
}
