import SwiftUI
import UIKit

/// Controls programmatic scrolling of an attached `KimeCollectionView`.
@MainActor public final class KimeScrollProxy<ItemID: Hashable & Sendable> {
    private weak var target: (any KimeScrollTarget)?
    private var scrollToItemHandler: ((ItemID, UnitPoint?, Bool) -> Void)?

    /// Creates a proxy that can be passed to `KimeCollectionView(..., scrollProxy:)`.
    public init() {}

    /// Scrolls the attached collection so `item` is positioned at `anchor`.
    public func scrollTo(_ item: ItemID, anchor: UnitPoint? = nil, animated: Bool = true) {
        scrollToItemHandler?(item, anchor, animated)
    }

    /// Scrolls the attached collection to the top edge.
    public func scrollToTop(animated: Bool = true) {
        target?.scrollToTop(animated: animated)
    }

    /// Scrolls the attached collection to the bottom edge.
    public func scrollToBottom(animated: Bool = true) {
        target?.scrollToBottom(animated: animated)
    }

    package func attach(
        target: any KimeScrollTarget,
        scrollToItem: @escaping (ItemID, UnitPoint?, Bool) -> Void
    ) {
        self.target = target
        scrollToItemHandler = scrollToItem
    }

    package func detach(target: any KimeScrollTarget) {
        guard self.target === target else { return }
        self.target = nil
        scrollToItemHandler = nil
    }
}

@MainActor package protocol KimeScrollTarget: AnyObject {
    func scrollToTop(animated: Bool)
    func scrollToBottom(animated: Bool)
}

package extension UnitPoint {
    func collectionScrollPosition(isHorizontal: Bool) -> UICollectionView.ScrollPosition {
        if isHorizontal {
            if x <= 0.25 { return .left }
            if x >= 0.75 { return .right }
            return .centeredHorizontally
        }
        if y <= 0.25 { return .top }
        if y >= 0.75 { return .bottom }
        return .centeredVertically
    }
}
