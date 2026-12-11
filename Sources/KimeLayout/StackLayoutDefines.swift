/// The direction children are stacked in.
public enum Axis: Sendable, Equatable {
    /// Children are stacked vertically.
    case vertical
    /// Children are stacked horizontally.
    case horizontal
}

/// How a stack distributes its children along the stacking axis when none of them flex.
public enum JustifyContent: Sendable, Equatable {
    /// On overflow, children overflow on the right/bottom; on underflow they are left/top-aligned.
    case start
    /// On overflow, children overflow on both sides; on underflow they are centered.
    case center
    /// On overflow, children overflow on the left/top; on underflow they are right/bottom-aligned.
    case end
    /// Like `start` on overflow or with one child; otherwise equal spacing between children, the
    /// first and last touching the edges. Leftover space after the division joins the last gap.
    case spaceBetween
    /// Like `center` on overflow or with one child; otherwise equal spacing between children and
    /// half that spacing at the edges. Leftover space joins the last gap (child to end edge).
    case spaceAround
}

/// Orientation of children along the cross axis.
public enum AlignItems: Sendable, Equatable {
    /// Align children to the start of the cross axis.
    case start
    /// Align children to the end of the cross axis.
    case end
    /// Center children on the cross axis.
    case center
    /// Expand children to fill the cross axis.
    case stretch
    /// Align children to their first baseline. Horizontal stacks only.
    case baselineFirst
    /// Align children to their last baseline. Horizontal stacks only.
    case baselineLast
}

/// A child's override of its stack's cross-axis alignment.
public enum AlignSelf: Sendable, Equatable {
    /// Inherit the stack's alignment.
    case auto
    case start
    case end
    case center
    case stretch
}

/// Whether children are stacked into one line or several.
public enum FlexWrap: Sendable, Equatable {
    case noWrap
    case wrap
}

/// Orientation of lines along the cross axis when there are several.
public enum AlignContent: Sendable, Equatable {
    case start
    case center
    case end
    case spaceBetween
    case spaceAround
    case stretch
}

/// Horizontal alignment of stack children, independent of the stacking direction.
public enum StackHorizontalAlignment: Sendable, Equatable {
    /// No alignment specified. Default.
    case none
    case left
    case middle
    case right
}

/// Vertical alignment of stack children, independent of the stacking direction.
public enum StackVerticalAlignment: Sendable, Equatable {
    /// No alignment specified. Default.
    case none
    case top
    case center
    case bottom
}
