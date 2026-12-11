import UIKit

extension UIScrollView {
    /// Scrolls down `offset` points (the `-markdownScroll` launch argument) once the content is laid out.
    func scroll(toLaunchOffset offset: CGFloat?) {
        guard let offset else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            let maximum = max(0, contentSize.height + adjustedContentInset.bottom - bounds.height)
            contentOffset.y = min(offset - adjustedContentInset.top, maximum)
        }
    }
}
