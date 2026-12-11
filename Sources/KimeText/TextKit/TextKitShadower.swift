import UIKit

// Upstream: TextKit/ASTextKitShadower.h/.mm

/// Shadow geometry for TextKit text: how much padding a shadow needs and how to convert between the
/// padded (external) and unpadded (internal) coordinate spaces.
package struct TextKitShadower: Sendable, Hashable {
    /// Offset from the top-left corner; positive width moves right, positive height moves down.
    package let shadowOffset: CGSize
    package let shadowColor: UIColor?
    package let shadowOpacity: CGFloat
    package let shadowRadius: CGFloat

    package init(shadowOffset: CGSize, shadowColor: UIColor?, shadowOpacity: CGFloat, shadowRadius: CGFloat) {
        self.shadowOffset = shadowOffset
        self.shadowColor = shadowColor
        self.shadowOpacity = shadowOpacity
        self.shadowRadius = shadowRadius
    }

    /// Whether a shadow is drawn at all.
    private var shouldDrawShadow: Bool {
        shadowOpacity != 0
            && (shadowRadius != 0 || shadowOffset != .zero)
            && (shadowColor?.cgColor.alpha ?? 0) > 0
    }

    /// Padding the shadow needs; every edge is `<= 0`. Zero when no shadow is drawn
    /// (no color, zero opacity, or zero radius and offset).
    package var shadowPadding: UIEdgeInsets {
        guard shouldDrawShadow else { return .zero }
        // Negative for typical offsets and blur radii.
        return UIEdgeInsets(
            top: min(0, shadowOffset.height - shadowRadius),
            left: min(0, shadowOffset.width - shadowRadius),
            bottom: min(0, -shadowOffset.height - shadowRadius),
            right: min(0, -shadowOffset.width - shadowRadius)
        )
    }

    /// `constrainedSize` shrunk by the padding.
    package func insetSize(constrainedSize: CGSize) -> CGSize {
        Self.inset(constrainedSize, by: Self.inverted(shadowPadding))
    }

    /// `constrainedRect` shrunk by the padding.
    package func insetRect(constrainedRect: CGRect) -> CGRect {
        constrainedRect.inset(by: Self.inverted(shadowPadding))
    }

    /// `insetSize` grown by the padding.
    package func outsetSize(insetSize: CGSize) -> CGSize {
        Self.inset(insetSize, by: shadowPadding)
    }

    /// `insetRect` grown by the padding.
    package func outsetRect(insetRect: CGRect) -> CGRect {
        insetRect.inset(by: shadowPadding)
    }

    /// An internal rect moved into the external space.
    package func offsetRect(internalRect: CGRect) -> CGRect {
        CGRect(origin: offsetPoint(internalPoint: internalRect.origin), size: internalRect.size)
    }

    /// An internal point moved into the external space.
    package func offsetPoint(internalPoint: CGPoint) -> CGPoint {
        let padding = shadowPadding
        return CGPoint(x: internalPoint.x + padding.left, y: internalPoint.y + padding.top)
    }

    /// An external point moved into the internal space.
    package func offsetPoint(externalPoint: CGPoint) -> CGPoint {
        let padding = shadowPadding
        return CGPoint(x: externalPoint.x - padding.left, y: externalPoint.y - padding.top)
    }

    /// Configures `context` to draw this shadow.
    package func setShadow(in context: CGContext) {
        guard shouldDrawShadow, let shadowColor else { return }
        var color = shadowColor.cgColor
        if shadowOpacity != 1 {
            color = color.copy(alpha: color.alpha * shadowOpacity) ?? color
        }
        context.setShadow(offset: shadowOffset, blur: shadowRadius, color: color)
    }

    // MARK: Private

    private static func inset(_ size: CGSize, by insets: UIEdgeInsets) -> CGSize {
        CGSize(width: size.width - (insets.left + insets.right), height: size.height - (insets.top + insets.bottom))
    }

    private static func inverted(_ insets: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: -insets.top, left: -insets.left, bottom: -insets.bottom, right: -insets.right)
    }
}
