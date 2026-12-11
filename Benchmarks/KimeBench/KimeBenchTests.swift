import Kime
import UIKit
import XCTest

// Kime side of the side-by-side benchmarks. TextureBench/TextureBenchTests.swift runs the same
// scenarios, with the same names, parameters and data, against upstream Texture. Keep them in step.

@MainActor final class KimeBench: XCTestCase {
    private let widthRange = SizeRange(
        min: CGSize(width: BenchConfig.layoutWidth, height: 0),
        max: CGSize(width: BenchConfig.layoutWidth, height: .infinity)
    )
    private let textRange = SizeRange(min: .zero, max: CGSize(width: BenchConfig.textWidth, height: .infinity))

    private func makeTrees(count: Int, seed: UInt64) -> [KimeFeedCell] {
        let items = BenchData.feedItems(count: count, seed: seed)
        var nodes: [KimeFeedCell] = []
        Bench.offMain { nodes = items.map { KimeFeedCell(item: $0) } }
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
            var nodes: [KimeFeedCell] = []
            Bench.measureOffMain(self) { nodes = items.map { KimeFeedCell(item: $0) } }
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
                    _ = node.measure(sizeRange: range)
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
                    _ = nodes[index].measure(sizeRange: range)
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
            let nodes = strings.map { _ in TextNode() }
            Bench.begin(self)
            for (node, string) in zip(nodes, strings) {
                node.attributedText = AttributedText(attributedString: string)
                _ = node.measure(sizeRange: textRange)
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
                let layout = node.measure(sizeRange: widthRange)
                node.frame = CGRect(origin: .zero, size: layout.size)
                node.view.layoutIfNeeded()
            }
            Bench.begin(self)
            for node in nodes {
                node.ensureDisplay(synchronously: true)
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
            let source = KimeListSource(
                items: BenchData.feedItems(
                    count: BenchConfig.batchInsertCount,
                    seed: BenchConfig.seed(#function, iteration)
                ), count: 0
            )
            iteration += 1
            let collection = CollectionNode(layout: Bench.flowLayout())
            collection.dataSource = source
            collection.itemSizeRange = { _ in SizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max) }
            collection.frame = host.bounds
            host.addSubview(collection.view)
            collection.view.layoutIfNeeded()
            collection.waitForUpdates()
            Bench.settle(0.1)

            let indexPaths = (0..<BenchConfig.batchInsertCount).map { IndexPath(item: $0, section: 0) }
            Bench.begin(self)
            source.count = BenchConfig.batchInsertCount
            collection.performBatchUpdates(
                animated: false,
                updates: { collection.insert(items: indexPaths) },
                completion: nil
            )
            collection.waitForUpdates()
            collection.view.layoutIfNeeded()
            Bench.end(self)

            XCTAssertEqual(collection.itemCount(section: 0), BenchConfig.batchInsertCount)
            XCTAssertFalse(collection.visibleNodes.isEmpty, "no visible cells")
            collection.view.removeFromSuperview()
            Bench.settle(0.1)
        }
    }

    // MARK: 7. Declarative API (Kime only; "Declarative API" in the report)

    private func makeBuilderTrees(count: Int, seed: UInt64) -> [KimeFeedCellBuilder] {
        let items = BenchData.feedItems(count: count, seed: seed)
        var nodes: [KimeFeedCellBuilder] = []
        Bench.offMain { nodes = items.map { KimeFeedCellBuilder(item: $0) } }
        return nodes
    }

    /// Scenario 1 with the cell written with the convenience initialisers and the layout builder.
    func testNodeCreationBuilder() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let items = BenchData.feedItems(
                count: BenchConfig.feedTreeCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            var nodes: [KimeFeedCellBuilder] = []
            Bench.measureOffMain(self) { nodes = items.map { KimeFeedCellBuilder(item: $0) } }
            XCTAssertEqual(nodes.count, BenchConfig.feedTreeCount)
        }
    }

    /// Scenario 2a with the builder cell.
    func testLayoutSerialBuilder() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let nodes = makeBuilderTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            let range = widthRange
            Bench.begin(self)
            Bench.offMain {
                for node in nodes {
                    _ = node.measure(sizeRange: range)
                }
            }
            Bench.end(self)
            withExtendedLifetime(nodes) {}
        }
    }

    /// Scenario 2b with the builder cell.
    func testLayoutConcurrentBuilder() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let nodes = makeBuilderTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            let range = widthRange
            let slices = Bench.slices(nodes.count, parts: BenchConfig.concurrentLayoutTasks)
            Bench.begin(self)
            Bench.concurrently(slices.count) { part in
                for index in slices[part] {
                    _ = nodes[index].measure(sizeRange: range)
                }
            }
            Bench.end(self)
            withExtendedLifetime(nodes) {}
        }
    }

    /// Scenario 5 through `CollectionDiffableDataSource`: the same 1,000 inserts, worked out by diffing
    /// a snapshot with one empty section against one with 1,000 items in it.
    func testCollectionDiffableApply() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let items = BenchData.feedItems(
                count: BenchConfig.batchInsertCount,
                seed: BenchConfig.seed(#function, iteration)
            )
            iteration += 1
            let (collection, dataSource) = makeDiffableCollection(items: items, in: host)

            var snapshot = ListSnapshot<Int, Int>()
            snapshot.append(sections: [0])
            apply(snapshot, to: dataSource, collection)
            Bench.settle(0.1)

            snapshot.append(items: Array(0..<BenchConfig.batchInsertCount))
            Bench.begin(self)
            apply(snapshot, to: dataSource, collection, endingMeasurement: true)

            XCTAssertEqual(collection.itemCount(section: 0), BenchConfig.batchInsertCount)
            XCTAssertFalse(collection.visibleNodes.isEmpty, "no visible cells")
            collection.view.removeFromSuperview()
            Bench.settle(0.1)
        }
    }

    /// 1,000 items on screen; measured: one apply that deletes 100 of them, inserts 100 new ones and
    /// moves 100 (in every run of ten: the fourth is deleted, the eighth moves to the front, a new
    /// item is added at the end). Moved items keep their cell nodes. No Texture or hand-written
    /// counterpart: the absolute cost of a typical diffed update.
    func testCollectionDiffableUpdate() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        let count = BenchConfig.batchInsertCount
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let items = BenchData.feedItems(count: count + count / 10, seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            let (collection, dataSource) = makeDiffableCollection(items: items, in: host)

            var snapshot = ListSnapshot<Int, Int>()
            snapshot.append(sections: [0])
            snapshot.append(items: Array(0..<count))
            apply(snapshot, to: dataSource, collection)
            Bench.settle(0.3)

            var order: [Int] = []
            order.reserveCapacity(count)
            for start in stride(from: 0, to: count, by: 10) {
                order.append(start + 7)
                order.append(contentsOf: [0, 1, 2, 4, 5, 6, 8, 9].map { start + $0 })
                order.append(count + start / 10)
            }
            var next = ListSnapshot<Int, Int>()
            next.append(sections: [0])
            next.append(items: order)
            Bench.begin(self)
            apply(next, to: dataSource, collection, endingMeasurement: true)

            XCTAssertEqual(collection.itemCount(section: 0), count)
            XCTAssertEqual(dataSource.itemIdentifier(indexPath: IndexPath(item: 0, section: 0)), 7)
            XCTAssertEqual(dataSource.itemIdentifier(indexPath: IndexPath(item: 9, section: 0)), count)
            collection.view.removeFromSuperview()
            Bench.settle(0.1)
        }
    }

    private func makeDiffableCollection(items: [FeedItem], in host: UIView)
        -> (CollectionNode, CollectionDiffableDataSource<Int, Int>) {
        let collection = CollectionNode(layout: Bench.flowLayout())
        let dataSource = CollectionDiffableDataSource<Int, Int>(collectionNode: collection) { _, _, id in
            let item = items[id]
            return { KimeFeedCell(item: item) }
        }
        collection.itemSizeRange = { _ in SizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max) }
        collection.frame = host.bounds
        host.addSubview(collection.view)
        collection.view.layoutIfNeeded()
        collection.waitForUpdates()
        return (collection, dataSource)
    }

    /// Applies `snapshot` without animation and returns when it is on screen.
    ///
    /// With `endingMeasurement`, the measured interval ends where scenario 5's does: once the batch is
    /// submitted, all updates are processed and the visible cells are laid out and mounted. `apply`'s
    /// own completion comes later, after UIKit's batch completion, which UIKit delivers only after a
    /// Core Animation commit that scenario 5 does not wait for either.
    private func apply(
        _ snapshot: ListSnapshot<Int, Int>,
        to dataSource: CollectionDiffableDataSource<Int, Int>,
        _ collection: CollectionNode,
        endingMeasurement: Bool = false
    ) {
        var applied = false
        let batches = dataSource.batchUpdateCount
        dataSource.apply(snapshot: snapshot, animatingDifferences: false) { applied = true }
        Bench.spin { applied || dataSource.batchUpdateCount != batches } // the diff ran and the batch is submitted
        collection.waitForUpdates()
        collection.view.layoutIfNeeded()
        if endingMeasurement {
            Bench.end(self)
        }
        Bench.spin { applied }
    }

    // MARK: 6. Scrolling

    func testScrolling() {
        var iteration: UInt64 = 0
        let host = Bench.hostView
        measure(metrics: Bench.scrollMetrics, options: Bench.options()) {
            Bench.settle(0.05) // let the previous iteration's objects deallocate (not measured)
            let source = KimeListSource(
                items: BenchData.feedItems(
                    count: BenchConfig.scrollCellCount,
                    seed: BenchConfig.seed(#function, iteration)
                ),
                count: BenchConfig.scrollCellCount
            )
            iteration += 1
            let collection = CollectionNode(layout: Bench.flowLayout())
            collection.dataSource = source
            collection.itemSizeRange = { _ in SizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max) }
            collection.frame = host.bounds
            host.addSubview(collection.view)
            collection.reloadData()
            collection.waitForUpdates()
            collection.view.layoutIfNeeded()
            Bench.settle(0.5)
            XCTAssertGreaterThan(
                collection.collectionView.contentSize.height,
                BenchConfig.scrollDistance + host.bounds.height
            )

            Bench.begin(self)
            ScrollDriver(scrollView: collection.collectionView).run()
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
            let source = KimeListSource(
                items: BenchData.feedItems(
                    count: BenchConfig.scrollCellCount,
                    seed: BenchConfig.seed(function, iteration)
                ),
                count: BenchConfig.scrollCellCount
            )
            iteration += 1
            let collection = CollectionNode(layout: Bench.flowLayout())
            collection.dataSource = source
            collection.itemSizeRange = { _ in SizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max) }
            collection.frame = host.bounds
            host.addSubview(collection.view)
            collection.reloadData()
            collection.waitForUpdates()
            collection.view.layoutIfNeeded()
            Bench.settle(0.5)

            let driver = ScrollDriver(scrollView: collection.collectionView, distance: distance, step: step)
            driver.samplesContent = true
            Bench.begin(self)
            driver.run()
            Bench.end(self)

            collection.view.removeFromSuperview()
            Bench.settle(0.2)
        }
    }

    // MARK: 8. Extended scenarios (complex layouts, network images, video, maps)

    private func makeComplexTrees(count: Int, seed: UInt64) -> [KimeComplexCardCell] {
        let items = BenchExtendedData.complexItems(count: count, seed: seed)
        var nodes: [KimeComplexCardCell] = []
        Bench.offMain { nodes = items.map { KimeComplexCardCell(item: $0) } }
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
            var nodes: [KimeComplexCardCell] = []
            Bench.measureOffMain(self) { nodes = items.map { KimeComplexCardCell(item: $0) } }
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
                    _ = nodes[index].measure(sizeRange: range)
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
                let layout = node.measure(sizeRange: widthRange)
                node.frame = CGRect(origin: .zero, size: layout.size)
                node.view.layoutIfNeeded()
            }
            Bench.begin(self)
            for node in nodes {
                node.ensureDisplay(synchronously: true)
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
            let source = KimeBlockListSource(count: items.count) { index in
                let item = items[index]
                return { KimeComplexCardCell(item: item) }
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
            let pipeline = KimeBenchImagePipeline()
            let source = KimeBlockListSource(count: items.count) { index in
                let item = items[index]
                return { KimeNetworkFeedCell(item: item, pipeline: pipeline) }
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
            let pipeline = KimeBenchImagePipeline()
            let source = KimeBlockListSource(count: items.count) { index in
                let item = items[index]
                return { KimeVideoFeedCell(item: item, pipeline: pipeline) }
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
            let source = KimeBlockListSource(count: items.count) { index in
                let item = items[index]
                return { KimeMapFeedCell(item: item) }
            }
            scrollCollection(source: source, in: host, distance: BenchExtendedData.mediaScrollDistance)
        }
    }

    private func scrollCollection(source: KimeBlockListSource, in host: UIView, distance: CGFloat) {
        let collection = CollectionNode(layout: Bench.flowLayout())
        collection.dataSource = source
        collection.itemSizeRange = { _ in SizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max) }
        collection.frame = host.bounds
        host.addSubview(collection.view)
        collection.reloadData()
        collection.waitForUpdates()
        collection.view.layoutIfNeeded()
        Bench.settle(0.5)
        XCTAssertGreaterThan(collection.collectionView.contentSize.height, distance + host.bounds.height)

        Bench.begin(self)
        ScrollDriver(scrollView: collection.collectionView, distance: distance).run()
        Bench.end(self)

        collection.view.removeFromSuperview()
        Bench.settle(0.2)
    }

    func testExtendedSanityChecksums() {
        let complexNodes = makeComplexTrees(count: 200, seed: BenchConfig.seed)
        let complexHeight = complexNodes.reduce(0) { $0 + $1.measure(sizeRange: widthRange).size.height }
        XCTContext.runActivity(named: String(format: "checksum complexHeight=%.1f", complexHeight)) { _ in }
    }

    // MARK: Sanity (not measured)

    /// Logs the summed layout heights and text sizes so the two targets can be checked for
    /// identical work (the values should match closely between KimeBench and TextureBench).
    func testSanityChecksums() {
        let nodes = makeTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed)
        let feedHeight = nodes.reduce(0) { $0 + $1.measure(sizeRange: widthRange).size.height }
        // The builder cell must lay out exactly as the hand-written one, tree by tree.
        let builderNodes = makeBuilderTrees(count: BenchConfig.feedTreeCount, seed: BenchConfig.seed)
        for (node, builderNode) in zip(nodes, builderNodes) {
            XCTAssertEqual(builderNode.measure(sizeRange: widthRange).size, node.measure(sizeRange: widthRange).size)
        }
        let strings = BenchData.measurementStrings(count: BenchConfig.textCount, seed: BenchConfig.seed)
        var textHeight: CGFloat = 0
        for string in strings {
            let node = TextNode()
            node.attributedText = AttributedText(attributedString: string)
            textHeight += node.measure(sizeRange: textRange).size.height
        }
        XCTContext.runActivity(named: String(
            format: "checksum feedHeight=%.1f textHeight=%.1f",
            feedHeight,
            textHeight
        )) { _ in }
    }
}
