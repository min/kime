import UIKit

public extension NSMutableAttributedString {
    /// Sets a minimum line height on the paragraph style of `range`.
    func set(range: NSRange, minimumLineHeight: CGFloat) {
        guard range.length > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = minimumLineHeight
        set(range: range, paragraphStyle: style)
    }

    /// Sets minimum and maximum line height on the paragraph style of `range`.
    func set(
        range: NSRange,
        minimumLineHeight: CGFloat,
        maximumLineHeight: CGFloat
    ) {
        guard range.length > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = minimumLineHeight
        style.maximumLineHeight = maximumLineHeight
        set(range: range, paragraphStyle: style)
    }

    /// Sets a fixed line height (minimum = maximum) on the paragraph style of `range`.
    func set(range: NSRange, lineHeight: CGFloat) {
        set(range: range, minimumLineHeight: lineHeight, maximumLineHeight: lineHeight)
    }

    /// Sets `paragraphStyle` over `range`.
    func set(range: NSRange, paragraphStyle: NSParagraphStyle) {
        guard range.length > 0 else { return }
        addAttribute(.paragraphStyle, value: paragraphStyle, range: range)
    }
}
