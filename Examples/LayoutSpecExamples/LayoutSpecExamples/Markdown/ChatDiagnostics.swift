import Kime
import UIKit

/// With `-chatDiagnostics YES`, the chat screen checks on every frame what is on screen and prints a
/// summary when the reply is complete: frames that came late, frames in which the reply's cell did not
/// yet have the height of its content (the reply overflows or leaves a gap), and frames in which the list
/// was meant to follow the bottom but the end of the content was below the screen.
struct ChatDiagnostics {
    private var frames = 0
    private var lateFrames = 0
    private var missedFrames = 0
    private var cellHeightLagFrames = 0
    private var largestCellHeightLag: CGFloat = 0
    private var notAtBottomFrames = 0
    private var largestBottomGap: CGFloat = 0
    private var lastTimestamp: CFTimeInterval = 0

    /// The cell's vertical padding around the reply (`ChatMessageCellNode`).
    private static let cellPadding: CGFloat = 24

    @MainActor mutating func record(
        link: CADisplayLink,
        cell: CellNode?,
        replyNode: MarkdownNode,
        scrollView: UIScrollView,
        isFollowingBottom: Bool
    ) {
        frames += 1
        let nominal = link.targetTimestamp - link.timestamp
        if lastTimestamp > 0, nominal > 0 {
            let gap = link.timestamp - lastTimestamp
            let missed = max(0, Int((gap / nominal).rounded()) - 1)
            if missed > 0 {
                lateFrames += 1
                missedFrames += missed
            }
        }
        lastTimestamp = link.timestamp
        if let cell {
            let lag = abs(cell.bounds.height - (replyNode.frame.height + Self.cellPadding))
            if lag > 0.5 {
                cellHeightLagFrames += 1
                largestCellHeightLag = max(largestCellHeightLag, lag)
            }
        }
        if isFollowingBottom {
            let insets = scrollView.adjustedContentInset
            let gap = scrollView.contentSize.height + insets.bottom - scrollView.bounds.height
                - scrollView.contentOffset.y
            if gap > 0.5 {
                notAtBottomFrames += 1
                largestBottomGap = max(largestBottomGap, gap)
            }
        }
    }

    func summary(speed: ReplyPacer.Speed) -> String {
        """
        chat diagnostics (\(speed.title)): \(frames) frames, \(lateFrames) late (\(missedFrames) missed), \
        cell height behind its content in \(cellHeightLagFrames) (largest \(Int(largestCellHeightLag)) pt), \
        end of content below the screen while following in \(notAtBottomFrames) (largest \(Int(largestBottomGap)) pt)
        """
    }
}
