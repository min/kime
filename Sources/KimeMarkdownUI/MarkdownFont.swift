import KimeLayout
import UIKit

/// A font that scales with Dynamic Type when `textStyle` is non-nil.
public struct MarkdownFont: Sendable, Hashable {
    public var font: UIFont
    public var textStyle: UIFont.TextStyle?

    public init(font: UIFont, relativeTo textStyle: UIFont.TextStyle?) {
        self.font = font
        self.textStyle = textStyle
    }

    public static func system(
        size: CGFloat,
        weight: UIFont.Weight = .regular,
        design: UIFontDescriptor.SystemDesign = .default,
        relativeTo textStyle: UIFont.TextStyle? = .body
    ) -> MarkdownFont {
        var font = UIFont.systemFont(ofSize: size, weight: weight)
        if design != .default, let descriptor = font.fontDescriptor.withDesign(design) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        return MarkdownFont(font: font, relativeTo: textStyle)
    }

    public static func monospaced(
        size: CGFloat,
        weight: UIFont.Weight = .regular,
        relativeTo textStyle: UIFont.TextStyle? = .body
    ) -> MarkdownFont {
        MarkdownFont(font: UIFont.monospacedSystemFont(ofSize: size, weight: weight), relativeTo: textStyle)
    }

    public func resolved(contentSizeCategory: TraitCollection.ContentSizeCategory) -> UIFont {
        guard let textStyle else { return font }
        let category = UIContentSizeCategory(rawValue: contentSizeCategory.rawValue)
        guard category != .unspecified, category != .large else { return font }
        return UIFontMetrics(forTextStyle: textStyle).scaledFont(
            for: font,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
        )
    }

    public func with(size: CGFloat) -> MarkdownFont {
        MarkdownFont(font: font.withSize(size), relativeTo: textStyle)
    }
}
