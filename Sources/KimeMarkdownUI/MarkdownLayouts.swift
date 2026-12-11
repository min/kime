import CoreGraphics
import KimeLayout

protocol MarkdownLayout: LayoutContainer {}

extension MarkdownLayout {
    func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: sizeRange.min)
    }
}

/// Vertical column passing a stable parent size so unchanged block children retain cached layouts.
final class MarkdownColumnLayout: MarkdownLayout {
    let core = LayoutContainerCore()

    init(children: [any LayoutElement]) {
        self.children = children
    }

    func computeLayout(sizeRange: SizeRange, size: ElementSize, parentSize: CGSize) -> ComputedLayout {
        let width = sizeRange.max.width
        let finiteWidth = width.isFinite
        let childMax = CGSize(width: width, height: .greatestFiniteMagnitude)
        let childRange = SizeRange(uncheckedMin: CGSize(width: finiteWidth ? width : 0, height: 0), max: childMax)
        var sublayouts: [ComputedLayout] = []
        sublayouts.reserveCapacity(children.count)
        var y: CGFloat = 0
        var maxWidth: CGFloat = 0
        for (index, child) in children.enumerated() {
            var sublayout = child.measure(sizeRange: childRange, parentSize: childMax)
            if index > 0 {
                y += child.style.spacingBefore
            }
            sublayout.position = CGPoint(x: 0, y: y)
            y += sublayout.size.height
            maxWidth = max(maxWidth, sublayout.size.width)
            sublayouts.append(sublayout)
        }
        let computed = sizeRange.clamp(size: CGSize(width: finiteWidth ? width : maxWidth, height: y))
        return ComputedLayout(element: self, size: computed, sublayouts: sublayouts)
    }
}

/// Fixed-width leading element beside flexible content (list markers and block quote bars).
final class MarkdownLeadingLayout: MarkdownLayout {
    let core = LayoutContainerCore()
    let leadingWidth: CGFloat
    let spacing: CGFloat
    let stretchesLeading: Bool

    init(
        leading: any LayoutElement,
        content: any LayoutElement,
        leadingWidth: CGFloat,
        spacing: CGFloat,
        stretchesLeading: Bool
    ) {
        self.leadingWidth = leadingWidth
        self.spacing = spacing
        self.stretchesLeading = stretchesLeading
        children = [leading, content]
    }

    func computeLayout(sizeRange: SizeRange, size: ElementSize, parentSize: CGSize) -> ComputedLayout {
        guard children.count == 2 else { return ComputedLayout(element: self, size: sizeRange.min) }
        let offset = leadingWidth + spacing
        let contentWidth = max(sizeRange.max.width - offset, 0)
        let contentRange = SizeRange(
            uncheckedMin: CGSize(width: sizeRange.max.width.isFinite ? contentWidth : 0, height: 0),
            max: CGSize(width: contentWidth, height: sizeRange.max.height)
        )
        var contentLayout = children[1].measure(sizeRange: contentRange, parentSize: contentRange.max)
        contentLayout.position = CGPoint(x: offset, y: 0)
        let height = contentLayout.size.height
        let leadingRange = stretchesLeading
            ? SizeRange(
                min: CGSize(width: leadingWidth, height: height),
                max: CGSize(width: leadingWidth, height: height)
            )
            : SizeRange(
                uncheckedMin: CGSize(width: leadingWidth, height: 0),
                max: CGSize(width: leadingWidth, height: .greatestFiniteMagnitude)
            )
        var leadingLayout = children[0].measure(sizeRange: leadingRange, parentSize: leadingRange.max)
        leadingLayout.position = .zero
        let width = sizeRange.max.width.isFinite ? sizeRange.max.width : offset + contentLayout.size.width
        let computed = sizeRange.clamp(size: CGSize(width: width, height: max(height, leadingLayout.size.height)))
        return ComputedLayout(element: self, size: computed, sublayouts: [leadingLayout, contentLayout])
    }
}
