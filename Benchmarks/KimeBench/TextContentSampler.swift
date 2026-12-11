import Kime
import QuartzCore
import UIKit

/// What the content on screen looked like over one pass of a Markdown content scenario.
struct TextContentResult {
    /// Frames sampled (one per display-link callback after the first).
    var frames = 0
    /// Frames in which at least one visible text node had no contents.
    var framesWithBlankContent = 0
    /// Frames in which at least one visible text node showed contents drawn before its latest text.
    var framesWithStaleContent = 0
    /// Frames in which at least one visible layer showed a bitmap scaled to a size it was not drawn for.
    var framesWithStretchedContent = 0
    /// Sums over the frames of the number of such nodes.
    var blankNodeFrames = 0
    var staleNodeFrames = 0
    var stretchedNodeFrames = 0
    /// The most blank, stale and stretched nodes in one frame.
    var peakBlankNodes = 0
    var peakStaleNodes = 0
    var peakStretchedNodes = 0
    /// Frames in which a visible cell had no node mounted (counted in the blank frames too).
    var framesWithUnmountedCells = 0
    var missedFrames = 0
}

/// Looks at the nodes on screen once per frame (the Markdown streaming and document content scenarios),
/// like `ScrollDriver.samplesContent` but for text, with notions of staleness and stretching.
///
/// `sample(in:)` walks the layer tree under the scroll view and considers every layer that is not
/// hidden, has a non-empty size and intersects the scroll view's visible bounds:
/// - **blank**: a layer of a `TextNode` with non-empty text has no contents (a new node whose
///   asynchronous display has not finished). A visible collection-view cell whose content view has no
///   sublayers (a cell whose node is not mounted) counts as blank too.
/// - **stale**: a `TextNode`'s text changed (a new `attributedText` object) and its layer still holds the
///   contents it had when the change was first seen, i.e. the new text has not been drawn yet.
/// - **stretched**: any node layer whose contents are a bitmap that Core Animation scales (the layer's
///   `contentsGravity` is `resize`, `resizeAspect` or `resizeAspectFill` and `contentsCenter` is the
///   whole image) and whose size in points (pixels / `contentsScale`) differs from the layer's bounds by
///   more than one point in either direction: an old drawing squashed or stretched to new bounds.
///
/// Called at the start of a display-link callback, before that frame's change, it sees what the previous
/// frame's change has become by the next vsync: a node whose new text is drawn and applied within one
/// frame is neither blank nor stale. Work that ran after the last commit (another display link's pass) is
/// not on screen yet: a node it left needing a synchronous display is drawn before it is shown, so it is
/// not counted. Display cancels a drawing in flight when the text changes again,
/// so contents that change after a text change were drawn for that text or a newer one.
///
/// Costs main-thread time: used by the untimed content scenarios only.
@MainActor final class TextContentSampler {
    private struct Record {
        weak var node: TextNode?
        var text: NSAttributedString?
        var contents: AnyObject?
        /// Contents when the latest text change was seen, while that text has not been drawn.
        var staleContents: AnyObject?
        var isStale = false
    }

    private struct Counts {
        var blank = 0
        var unmounted = 0
        var stale = 0
        var stretched = 0
    }

    private static let scalingGravities: Set<CALayerContentsGravity> = [.resize, .resizeAspect, .resizeAspectFill]

    private var records: [ObjectIdentifier: Record] = [:]
    private var samples: [Counts] = []

    /// Samples the visible content under `scrollView`.
    func sample(in scrollView: UIScrollView) {
        var counts = Counts()
        visit(scrollView.layer, root: scrollView.layer, visible: scrollView.bounds, counts: &counts)
        samples.append(counts)
    }

    /// The result so far; the first sample (before any change) is not counted.
    func result(frames: FrameResult) -> TextContentResult {
        var result = TextContentResult()
        let counted = samples.dropFirst()
        result.frames = counted.count
        result.framesWithBlankContent = counted.count(where: { $0.blank > 0 })
        result.framesWithStaleContent = counted.count(where: { $0.stale > 0 })
        result.framesWithStretchedContent = counted.count(where: { $0.stretched > 0 })
        result.blankNodeFrames = counted.reduce(0) { $0 + $1.blank }
        result.staleNodeFrames = counted.reduce(0) { $0 + $1.stale }
        result.stretchedNodeFrames = counted.reduce(0) { $0 + $1.stretched }
        result.peakBlankNodes = counted.map(\.blank).max() ?? 0
        result.peakStaleNodes = counted.map(\.stale).max() ?? 0
        result.peakStretchedNodes = counted.map(\.stretched).max() ?? 0
        result.framesWithUnmountedCells = counted.count(where: { $0.unmounted > 0 })
        result.missedFrames = frames.missedFrames
        return result
    }

    private func visit(_ layer: CALayer, root: CALayer, visible: CGRect, counts: inout Counts) {
        guard !layer.isHidden else { return }
        let sublayers = layer.sublayers ?? []
        let node = layer.node
        if let textNode = node as? TextNode {
            check(textNode, layer: layer, root: root, visible: visible, counts: &counts)
        } else if sublayers.isEmpty, let view = layer.delegate as? UIView,
                  let cell = view.superview as? UICollectionViewCell, cell.contentView === view,
                  isVisible(layer, root: root, visible: visible) {
            counts.blank += 1
            counts.unmounted += 1
        }
        if let node, isStretched(layer, node: node), isVisible(layer, root: root, visible: visible) {
            counts.stretched += 1
        }
        for sublayer in sublayers {
            visit(sublayer, root: root, visible: visible, counts: &counts)
        }
    }

    private func isVisible(_ layer: CALayer, root: CALayer, visible: CGRect) -> Bool {
        guard !layer.bounds.isEmpty else { return false }
        let frame = layer.convert(layer.bounds, to: root).intersection(visible)
        return !frame.isNull && !frame.isEmpty
    }

    /// Whether Core Animation shows the layer's bitmap at a size it was not drawn for: the size the node
    /// drew it at (pixels / `contentsScaleForDisplay`) against the size on screen (the bounds for a
    /// scaling gravity, pixels / `contentsScale` otherwise).
    private func isStretched(_ layer: CALayer, node: Node) -> Bool {
        guard let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID,
              layer.contentsCenter == CGRect(x: 0, y: 0, width: 1, height: 1),
              layer.contentsRect == CGRect(x: 0, y: 0, width: 1, height: 1) else { return false }
        let image = contents as! CGImage // swiftlint:disable:this force_cast
        let pixels = CGSize(width: image.width, height: image.height)
        let drawScale = max(node.contentsScaleForDisplay, 1)
        let drawn = CGSize(width: pixels.width / drawScale, height: pixels.height / drawScale)
        let shown: CGSize
        if Self.scalingGravities.contains(layer.contentsGravity) {
            shown = layer.bounds.size
        } else {
            let scale = max(layer.contentsScale, 1)
            shown = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        }
        return abs(drawn.width - shown.width) > 1 || abs(drawn.height - shown.height) > 1
    }

    private func check(_ node: TextNode, layer: CALayer, root: CALayer, visible: CGRect, counts: inout Counts) {
        let text = node.attributedText?.attributedString
        let contents = layer.contents as AnyObject?
        let key = ObjectIdentifier(node)
        var record = records[key].flatMap { $0.node === node ? $0 : nil }
            ?? Record(node: node, text: text, contents: contents)
        if record.text !== text {
            record.text = text
            // Contents replaced since the last sample were drawn after the change (a drawing in flight
            // when the text changes is cancelled), so only unchanged contents are stale.
            record.isStale = contents != nil && contents === record.contents
            record.staleContents = contents
        } else if record.isStale, contents !== record.staleContents {
            record.isStale = false
        }
        record.contents = contents
        records[key] = record
        guard let text, text.length > 0, isVisible(layer, root: root, visible: visible) else { return }
        // A layer that needs display and displays synchronously is drawn in the next commit, before it is
        // first shown with that text: it was added or changed after the last commit (an update that ran
        // between that commit and this callback, such as a document node's own pass), not shown blank or
        // stale.
        if layer.needsDisplay(), !node.displaysAsynchronously {
            return
        }
        if contents == nil {
            counts.blank += 1
        } else if record.isStale {
            counts.stale += 1
        }
    }
}
