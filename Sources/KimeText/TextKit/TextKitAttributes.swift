import UIKit

public extension NSAttributedString.Key {
    /// Marks the tappable part of a truncation string (for example "Continue Reading" in
    /// "… Continue Reading"). Any non-nil value.
    static let textKitTruncation = NSAttributedString.Key("ck_truncation")
    /// Value: `TextKitEntityAttribute`. Embeds a link or other interactive entity in the text.
    static let textKitEntity = NSAttributedString.Key("ck_entity")
    /// Value: number (or numeric string). Extra width added to each space (word kerning).
    static let textNodeWordKerning = NSAttributedString.Key("ASAttributedStringWordKerning")
}

/// The text, layout constraints, and drawing attributes for the TextKit renderer.
public struct TextKitAttributes: Sendable, Hashable {
    /// The string to draw. It is not augmented with default colors etc., so it must be complete.
    public var attributedString: AttributedText?
    /// The truncation string, usually "…". Mark a tappable part with `.textKitTruncation`.
    public var truncationAttributedString: AttributedText?
    /// Characters to avoid leaving right before the truncation string. `nil` means the default
    /// (whitespace, newlines and ".,!?:;"); an empty set gives plain truncation.
    public var avoidTailTruncationSet: CharacterSet?
    /// Only `.byWordWrapping` and `.byCharWrapping` are supported for truncation.
    public var lineBreakMode: NSLineBreakMode = .byWordWrapping
    /// Maximum lines to draw; 0 means no maximum.
    public var maximumNumberOfLines: Int = 0
    /// Paths text flows around, in the renderer's coordinate space.
    public var exclusionPaths: [TextPath] = []
    /// Shadow offset in UIKit coordinates (positive height moves the shadow down).
    public var shadowOffset: CGSize = .zero
    public var shadowColor: UIColor?
    /// Shadow opacity, 0...1.
    public var shadowOpacity: CGFloat = 0
    public var shadowRadius: CGFloat = 0
    /// Scale factors in descending order to try when the text does not fit.
    public var pointSizeScaleFactors: [CGFloat] = []
    /// Foreground color applied when the string defines none.
    public var tintColor: UIColor?

    public init(
        attributedString: AttributedText? = nil,
        truncationAttributedString: AttributedText? = nil,
        avoidTailTruncationSet: CharacterSet? = nil,
        lineBreakMode: NSLineBreakMode = .byWordWrapping,
        maximumNumberOfLines: Int = 0,
        exclusionPaths: [TextPath] = [],
        shadowOffset: CGSize = .zero,
        shadowColor: UIColor? = nil,
        shadowOpacity: CGFloat = 0,
        shadowRadius: CGFloat = 0,
        pointSizeScaleFactors: [CGFloat] = [],
        tintColor: UIColor? = nil
    ) {
        self.attributedString = attributedString
        self.truncationAttributedString = truncationAttributedString
        self.avoidTailTruncationSet = avoidTailTruncationSet
        self.lineBreakMode = lineBreakMode
        self.maximumNumberOfLines = maximumNumberOfLines
        self.exclusionPaths = exclusionPaths
        self.shadowOffset = shadowOffset
        self.shadowColor = shadowColor
        self.shadowOpacity = shadowOpacity
        self.shadowRadius = shadowRadius
        self.pointSizeScaleFactors = pointSizeScaleFactors
        self.tintColor = tintColor
    }

    /// The avoid set used when `avoidTailTruncationSet` is `nil`.
    public static let defaultAvoidTailTruncationSet: CharacterSet =
        .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?:;"))
}
