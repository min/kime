import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images). New tests: image nodes are measured and configured from several tasks at once
// while the main actor loads their views and layers. Expected sizes come from upstream
// `-[ASImageNode calculateSizeThatFits:]`, which returns `image.size` (points: pixels / scale);
// a network image node without a loaded image shows its `defaultImage` (upstream
// `_locked_setDefaultImage:`), so it measures as the default image.

private let unconstrained = SizeRange(min: .zero, max: CGSize(width: 1000, height: 1000))

/// 50 x 40 pt at 2x (100 x 80 px).
private let imageA = ImageTestImages.solid(.red, size: CGSize(width: 50, height: 40), scale: 2)
/// 20 x 30 pt at 3x.
private let imageB = ImageTestImages.solid(.blue, size: CGSize(width: 20, height: 30), scale: 3)

private let nodeCount = 8
private let iterations = 200

@Suite(.timeLimit(.minutes(1))) @MainActor struct ImageNodeConcurrentMeasurementTests {
    // new: concurrent `layoutThatFits` / `calculateSizeThatFits` while main loads views and layers
    @Test func concurrentMeasurementWhileLoadingViews() async {
        let nodes = (0..<nodeCount).map { index in
            let node = ImageNode()
            node.image = imageA
            node.isLayerBacked = index.isMultiple(of: 2)
            return node
        }

        let measurers = nodes.map { node in
            Task.detached { () -> [CGSize] in
                var sizes: [CGSize] = []
                for _ in 0..<iterations {
                    sizes.append(node.measure(sizeRange: unconstrained).size)
                    sizes.append(node.size(fitting: unconstrained.max))
                }
                return sizes
            }
        }

        for node in nodes {
            if node.isLayerBacked {
                _ = node.layer
            } else {
                _ = node.view
            }
            await Task.yield()
        }

        for measurer in measurers {
            let sizes = await measurer.value
            #expect(sizes.allSatisfy { $0 == imageA.size }, "every measurement is the image size in points")
        }
        for node in nodes {
            #expect(node.isLoaded)
            #expect(node.measure(sizeRange: unconstrained).size == CGSize(width: 50, height: 40))
        }
    }

    // new: concurrent image writes and measurements always see one of the images, never a torn state
    @Test func concurrentImageWritesAndMeasurement() async {
        let nodes = (0..<nodeCount).map { _ in
            let node = ImageNode()
            node.image = imageA
            return node
        }
        let validSizes = [imageA.size, imageB.size]

        let writers = nodes.map { node in
            Task.detached {
                for iteration in 0..<iterations {
                    let image = iteration.isMultiple(of: 2) ? imageB : imageA
                    node.image = image
                    _ = node.image
                    node.placeholderColor = iteration.isMultiple(of: 3) ? .gray : nil
                    node.forceUpscaling = iteration.isMultiple(of: 5)
                    _ = node.cropRect
                }
                node.image = imageB
            }
        }
        let measurers = nodes.map { node in
            Task.detached { () -> [CGSize] in
                (0..<iterations).map { _ in node.measure(sizeRange: unconstrained).size }
            }
        }

        for node in nodes {
            _ = node.view
            await Task.yield()
        }

        for writer in writers {
            await writer.value
        }
        for measurer in measurers {
            let sizes = await measurer.value
            #expect(sizes.allSatisfy { validSizes.contains($0) }, "measurements are always one image's size")
        }
        for node in nodes {
            #expect(node.image === imageB)
            #expect(node.measure(sizeRange: unconstrained).size == CGSize(width: 20, height: 30))
        }
    }

    // new: network image nodes measured and configured concurrently while main loads their views
    @Test func concurrentNetworkImageNodeMeasurement() async {
        let loader = ImageFakeLoader(.hang)
        let cache = ImageFakeCache()
        let nodes = (0..<nodeCount).map { _ in
            let node = AsyncImageNode(cache: cache, loader: loader)
            node.defaultImage = imageA
            return node
        }

        let workers = nodes.map { node in
            Task.detached { () -> [CGSize] in
                var sizes: [CGSize] = []
                for iteration in 0..<iterations {
                    sizes.append(node.measure(sizeRange: unconstrained).size)
                    node.retryPolicy = iteration.isMultiple(of: 2) ? .exponentialBackoff() : .none
                    _ = node.defaultImage
                    _ = node.currentImageQuality
                    _ = node.downloadProgress
                }
                return sizes
            }
        }

        for node in nodes {
            _ = node.view
            await Task.yield()
        }

        for worker in workers {
            let sizes = await worker.value
            #expect(
                sizes.allSatisfy { $0 == imageA.size },
                "an unloaded network image node measures as its default image"
            )
        }
        for node in nodes {
            #expect(node.defaultImage === imageA)
            #expect(node.image === imageA)
        }
        #expect(loader.requests.isEmpty, "no URL was set, so nothing loads")
    }

    // new: changing the default image concurrently with measurement converges on the last write
    @Test func concurrentDefaultImageWrites() async {
        let node = AsyncImageNode(cache: ImageFakeCache(), loader: ImageFakeLoader(.hang))
        node.defaultImage = imageA
        let validSizes = [imageA.size, imageB.size]

        let writer = Task.detached {
            for iteration in 0..<iterations {
                node.defaultImage = iteration.isMultiple(of: 2) ? imageB : imageA
            }
            node.defaultImage = imageB
        }
        let measurers = (0..<4).map { _ in
            Task.detached { () -> [CGSize] in
                (0..<iterations).map { _ in node.measure(sizeRange: unconstrained).size }
            }
        }
        _ = node.view

        await writer.value
        for measurer in measurers {
            let sizes = await measurer.value
            #expect(sizes.allSatisfy { validSizes.contains($0) })
        }
        #expect(node.defaultImage === imageB)
        #expect(node.measure(sizeRange: unconstrained).size == imageB.size)
    }
}
