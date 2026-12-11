import CoreGraphics
import KimeCore
import UIKit

/// The region available for text layout. Specify a size and insets or a custom path, and supply exclusion
/// paths for areas the text should flow around.
public struct TextContainer: Sendable {
    /// The largest usable container size; larger sizes are clipped to it.
    public static let maxSize = CGSize(width: 0x100000, height: 0x100000)

    private var _size: CGSize = .zero
    private var _insets: UIEdgeInsets = .zero
    private var _path: TextPath?

    /// An empty container. Its size must be set before layout.
    public init() {}

    /// A container with `size` (clipped to `maxSize`) and `insets`.
    public init(size: CGSize, insets: UIEdgeInsets = .zero) {
        self.size = size
        self.insets = insets
    }

    /// A container shaped by `path`; size and insets are derived from the path's bounds.
    public init(path: TextPath?) {
        self.path = path
    }

    /// The constrained size, clipped to `maxSize`. Ignored while `path` is set.
    public var size: CGSize {
        get { _size }
        set {
            guard _path == nil else { return }
            _size = CGSize(
                width: min(newValue.width, Self.maxSize.width),
                height: min(newValue.height, Self.maxSize.height)
            )
        }
    }

    /// Insets inside `size`; negative values become 0. Ignored while `path` is set.
    public var insets: UIEdgeInsets {
        get { _insets }
        set {
            guard _path == nil else { return }
            _insets = UIEdgeInsets(
                top: max(newValue.top, 0),
                left: max(newValue.left, 0),
                bottom: max(newValue.bottom, 0),
                right: max(newValue.right, 0)
            )
        }
    }

    /// A custom shape. Setting it overrides `size` and `insets` with values derived from its bounds.
    public var path: TextPath? {
        get { _path }
        set {
            _path = newValue
            guard let newValue else { return }
            let bounds = newValue.bounds
            var size = bounds.size
            var insets = UIEdgeInsets.zero
            if bounds.origin.x < 0 {
                size.width += bounds.origin.x
            }
            if bounds.origin.x > 0 {
                insets.left = bounds.origin.x
            }
            if bounds.origin.y < 0 {
                size.height += bounds.origin.y
            }
            if bounds.origin.y > 0 {
                insets.top = bounds.origin.y
            }
            _size = size
            _insets = insets
        }
    }

    /// Paths text flows around.
    public var exclusionPaths: [TextPath] = []
    /// Stroke width of `path`; the bounding size grows by half of it on each side.
    public var pathLineWidth: CGFloat = 0
    /// `true`: even-odd fill rule for `path`; `false`: winding number.
    public var isPathFillEvenOdd: Bool = true
    /// Vertical (CJK) layout.
    public var isVerticalForm: Bool = false
    /// Maximum number of rows; 0 means no limit.
    public var maximumNumberOfRows: Int = 0
    /// How truncated text is shortened.
    public var truncationType: TextTruncationType = .none
    /// The token shown where text is truncated; `nil` means "…" styled like the truncated text.
    public var truncationToken: AttributedText?
    /// Adjusts line positions before the layout is finished.
    public var linePositionModifier: (any TextLinePositionModifier)?

    /// Whether a layout made for `other` can be reused for `self` (same insets, exclusion paths,
    /// row limit, truncation type and token). Size compatibility is checked separately by the cache.
    package func hasSameLayoutParameters(as other: TextContainer) -> Bool {
        insets == other.insets
            && exclusionPaths == other.exclusionPaths
            && maximumNumberOfRows == other.maximumNumberOfRows
            && truncationType == other.truncationType
            && truncationToken == other.truncationToken
    }
}

/// Adjusts line positions before a layout is finished. Implementations must be thread-safe values.
public protocol TextLinePositionModifier: Sendable {
    /// Changes the `position` of `lines` (row and index are already assigned).
    func modify(lines: inout [TextLine], text: AttributedText, container: TextContainer)
}

/// Places every line at a fixed baseline-to-baseline distance.
public struct TextLinePositionSimpleModifier: TextLinePositionModifier, Hashable {
    /// The fixed line height (distance between two baselines).
    public var fixedLineHeight: CGFloat

    public init(fixedLineHeight: CGFloat) {
        self.fixedLineHeight = fixedLineHeight
    }

    /// Horizontal: `y = row * h + 0.9 * h + insets.top`.
    /// Vertical: `x = size.width - insets.right - row * h - 0.9 * h`.
    public func modify(lines: inout [TextLine], text: AttributedText, container: TextContainer) {
        for i in lines.indices {
            let row = CGFloat(lines[i].row)
            if container.isVerticalForm {
                lines[i].position.x = container.size.width - container.insets
                    .right - row * fixedLineHeight - fixedLineHeight * 0.9
            } else {
                lines[i].position.y = row * fixedLineHeight + fixedLineHeight * 0.9 + container.insets.top
            }
        }
    }
}
