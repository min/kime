import Foundation
import KimeCore
import KimeDisplay
import KimeLayout
import KimeTestSupport
import UIKit

// Upstream: Tests/ASSnapshotTestCase.h / .mm (`hackilySynchronouslyRecursivelyRenderNode:`,
// `ASSnapshotVerifyNode/Layer/View` with FBSnapshotTestCase pixel tolerances 0.02 / 0.02).

/// Synchronous rendering and pixel comparison against upstream reference images.
@MainActor public enum SnapshotSupport {
    /// Upstream per-pixel tolerance (`perPixelTolerance`).
    public static let perPixelTolerance: CGFloat = 0.02
    /// Upstream overall tolerance (fraction of differing pixels).
    public static let overallTolerance: CGFloat = 0.02
    /// Upstream reference images were recorded at @3x.
    public static let scale: CGFloat = 3

    /// Renders `node` and its subtree synchronously (upstream `hackilySynchronouslyRecursivelyRenderNode:`):
    /// propagates the current trait collection, turns asynchronous display off, marks every layer as
    /// needing display and ensures display.
    public static func renderSynchronously(_ node: Node) {
        let traits = TraitCollection(uiTraitCollection: UITraitCollection.current)
        DisplayNodeExtras.performOnEveryNode(node) { $0.traitCollection = traits }
        node.displaysAsynchronously = false
        DisplayNodeExtras.performOnEveryNode(node, traverseSublayers: true) { $0.layer.setNeedsDisplay() }
        node.ensureDisplay(synchronously: true)
    }

    /// Draws `layer` into an image at `scale` (FBSnapshotTestCase `imageForLayer:`).
    public static func image(of layer: CALayer, scale: CGFloat = SnapshotSupport.scale) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let size = layer.bounds.size
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            layer.layoutIfNeeded()
            layer.render(in: context.cgContext)
        }
    }

    /// Draws `view` into an image at `scale` (upstream drew the view's layer).
    public static func image(of view: UIView, scale: CGFloat = SnapshotSupport.scale) -> UIImage {
        view.layoutIfNeeded()
        return image(of: view.layer, scale: scale)
    }

    /// Renders `node` synchronously and draws its layer (upstream `ASSnapshotVerifyNode` rendering half).
    public static func image(of node: Node, scale: CGFloat = SnapshotSupport.scale) -> UIImage {
        renderSynchronously(node)
        return image(of: node.layer, scale: scale)
    }

    /// Renders and compares `node` with the reference image.
    public static func verify(_ node: Node, _ reference: SnapshotReference) -> SnapshotComparison {
        compare(image(of: node), with: reference)
    }

    /// Compares `layer` with the reference image.
    public static func verify(_ layer: CALayer, _ reference: SnapshotReference) -> SnapshotComparison {
        compare(image(of: layer), with: reference)
    }

    /// Compares `view` with the reference image.
    public static func verify(_ view: UIView, _ reference: SnapshotReference) -> SnapshotComparison {
        compare(image(of: view), with: reference)
    }

    /// Compares `image` with the reference using the upstream tolerances. On failure, writes the
    /// actual image and a diff image to a temporary directory, named in the result.
    public static func compare(
        _ image: UIImage,
        with reference: SnapshotReference,
        perPixelTolerance: CGFloat = SnapshotSupport.perPixelTolerance,
        overallTolerance: CGFloat = SnapshotSupport.overallTolerance
    ) -> SnapshotComparison {
        guard let url = reference.imageURL, let referenceImage = UIImage(contentsOfFile: url.path) else {
            return SnapshotComparison(
                reference: reference,
                matches: false,
                differingPixelFraction: 1,
                failureDirectory: writeFailure(actual: image, reference: nil, diff: nil, for: reference),
                message: "missing reference image"
            )
        }
        guard let actualPixels = PixelBuffer(image), let referencePixels = PixelBuffer(referenceImage) else {
            return SnapshotComparison(
                reference: reference,
                matches: false,
                differingPixelFraction: 1,
                failureDirectory: nil,
                message: "could not decode images"
            )
        }
        guard actualPixels.width == referencePixels.width, actualPixels.height == referencePixels.height else {
            let directory = writeFailure(actual: image, reference: referenceImage, diff: nil, for: reference)
            return SnapshotComparison(
                reference: reference,
                matches: false,
                differingPixelFraction: 1,
                failureDirectory: directory,
                message: "size mismatch: \(actualPixels.width)x\(actualPixels.height) vs reference \(referencePixels.width)x\(referencePixels.height)"
            )
        }
        var diff = PixelBuffer(width: actualPixels.width, height: actualPixels.height)
        let total = actualPixels.width * actualPixels.height
        // Raw buffer access: the tests run unoptimised, where per-pixel array subscripts made a
        // 3000 x 3000 comparison take ~10 s of main-actor time and starved concurrent suites.
        let differing = actualPixels
            .countDifferingPixels(from: referencePixels, perPixelTolerance: perPixelTolerance) { index in
                diff.setRed(at: index)
            }
        let fraction = total == 0 ? 0 : CGFloat(differing) / CGFloat(total)
        if fraction <= overallTolerance {
            return SnapshotComparison(
                reference: reference,
                matches: true,
                differingPixelFraction: fraction,
                failureDirectory: nil,
                message: nil
            )
        }
        let directory = writeFailure(
            actual: image,
            reference: referenceImage,
            diff: diff.makeImage(scale: image.scale),
            for: reference
        )
        return SnapshotComparison(
            reference: reference,
            matches: false,
            differingPixelFraction: fraction,
            failureDirectory: directory,
            message: "\(differing) of \(total) pixels differ"
        )
    }

    private static func writeFailure(
        actual: UIImage,
        reference: UIImage?,
        diff: UIImage?,
        for snapshot: SnapshotReference
    ) -> URL? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KimeSnapshotFailures", isDirectory: true)
            .appendingPathComponent(snapshot.suite, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try actual.pngData()?.write(to: directory.appendingPathComponent("\(snapshot.imageName)_actual.png"))
            try reference?.pngData()?.write(to: directory.appendingPathComponent("\(snapshot.imageName)_reference.png"))
            try diff?.pngData()?.write(to: directory.appendingPathComponent("\(snapshot.imageName)_diff.png"))
            return directory
        } catch {
            return nil
        }
    }
}

/// The result of a snapshot comparison.
public struct SnapshotComparison: Sendable, CustomStringConvertible {
    public let reference: SnapshotReference
    public let matches: Bool
    public let differingPixelFraction: CGFloat
    /// Where actual / reference / diff images were written on failure.
    public let failureDirectory: URL?
    public let message: String?

    public var description: String {
        matches ? "\(reference) matches" : "\(reference) differs: \(message ?? "") (images in \(failureDirectory?.path ?? "n/a"))"
    }
}

/// RGBA8 pixels of an image.
struct PixelBuffer {
    let width: Int
    let height: Int
    var bytes: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
    }

    init?(_ image: UIImage) {
        guard let cgImage = image.cgImage else { return nil }
        self.init(width: cgImage.width, height: cgImage.height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !drawn {
            return nil
        }
    }

    func maxChannelDifference(at index: Int, from other: PixelBuffer) -> CGFloat {
        var maximum = 0
        for channel in 0..<4 {
            maximum = max(maximum, abs(Int(bytes[index * 4 + channel]) - Int(other.bytes[index * 4 + channel])))
        }
        return CGFloat(maximum) / 255
    }

    /// The number of pixels whose largest channel difference from `other` (same size) exceeds
    /// `perPixelTolerance` (as a fraction of 255), as `maxChannelDifference(at:from:)` computes it;
    /// calls `onDiffering` with the index of each.
    func countDifferingPixels(from other: PixelBuffer, perPixelTolerance: CGFloat, onDiffering: (Int) -> Void) -> Int {
        var differing = 0
        let rowBytes = width * 4
        bytes.withUnsafeBufferPointer { lhs in
            other.bytes.withUnsafeBufferPointer { rhs in
                guard let lhsBase = lhs.baseAddress, let rhsBase = rhs.baseAddress else { return }
                for row in 0..<height {
                    // Identical rows (most of them) are skipped in one memcmp.
                    if memcmp(lhsBase + row * rowBytes, rhsBase + row * rowBytes, rowBytes) == 0 {
                        continue
                    }
                    var offset = row * rowBytes
                    for index in (row * width)..<((row + 1) * width) {
                        let maximum = max(
                            max(
                                abs(Int(lhs[offset]) - Int(rhs[offset])),
                                abs(Int(lhs[offset + 1]) - Int(rhs[offset + 1]))
                            ),
                            max(
                                abs(Int(lhs[offset + 2]) - Int(rhs[offset + 2])),
                                abs(Int(lhs[offset + 3]) - Int(rhs[offset + 3]))
                            )
                        )
                        if CGFloat(maximum) / 255 > perPixelTolerance {
                            differing += 1
                            onDiffering(index)
                        }
                        offset += 4
                    }
                }
            }
        }
        return differing
    }

    mutating func setRed(at index: Int) {
        bytes[index * 4] = 255
        bytes[index * 4 + 3] = 255
    }

    func makeImage(scale: CGFloat) -> UIImage? {
        var copy = bytes
        return copy.withUnsafeMutableBytes { buffer -> UIImage? in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let cgImage = context.makeImage() else { return nil }
            return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        }
    }
}
