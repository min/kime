import CoreGraphics

// Upstream: Source/Private/Layout/ASStackLayoutSpecUtilities.h

/// The configuration of one stack layout pass (upstream `ASStackLayoutSpecStyle`).
struct StackLayoutStyle: Sendable, Equatable {
    var direction: Axis = .horizontal
    var spacing: CGFloat = 0
    var justifyContent: JustifyContent = .start
    var alignItems: AlignItems = .stretch
    var flexWrap: FlexWrap = .noWrap
    var alignContent: AlignContent = .start
    var lineSpacing: CGFloat = 0
}

extension Axis {
    /// The length of `size` along the stacking axis.
    func stackDimension(_ size: CGSize) -> CGFloat {
        self == .vertical ? size.height : size.width
    }

    /// The length of `size` along the cross axis.
    func crossDimension(_ size: CGSize) -> CGFloat {
        self == .vertical ? size.width : size.height
    }

    /// Whether `a` is shorter than `b` along the cross axis.
    func compareCrossDimension(_ a: CGSize, _ b: CGSize) -> Bool {
        crossDimension(a) < crossDimension(b)
    }

    func point(stack: CGFloat, cross: CGFloat) -> CGPoint {
        self == .vertical ? CGPoint(x: cross, y: stack) : CGPoint(x: stack, y: cross)
    }

    func size(stack: CGFloat, cross: CGFloat) -> CGSize {
        self == .vertical ? CGSize(width: cross, height: stack) : CGSize(width: stack, height: cross)
    }

    /// Sets the stacking-axis component of `point` to `stack`.
    func setStackValue(_ stack: CGFloat, in point: inout CGPoint) {
        if self == .vertical {
            point.y = stack
        } else {
            point.x = stack
        }
    }

    func sizeRange(stackMin: CGFloat, stackMax: CGFloat, crossMin: CGFloat, crossMax: CGFloat) -> SizeRange {
        SizeRange(uncheckedMin: size(stack: stackMin, cross: crossMin), max: size(stack: stackMax, cross: crossMax))
    }
}

extension AlignItems {
    /// A child's effective alignment: its `alignSelf`, or the stack's alignment for `.auto`.
    init(_ childAlignment: AlignSelf, stackAlignment: AlignItems) {
        switch childAlignment {
        case .center: self = .center
        case .end: self = .end
        case .start: self = .start
        case .stretch: self = .stretch
        case .auto: self = stackAlignment
        }
    }

    init(_ alignment: StackHorizontalAlignment, default defaultAlignment: AlignItems) {
        switch alignment {
        case .left: self = .start
        case .middle: self = .center
        case .right: self = .end
        case .none: self = defaultAlignment
        }
    }

    init(_ alignment: StackVerticalAlignment, default defaultAlignment: AlignItems) {
        switch alignment {
        case .top: self = .start
        case .center: self = .center
        case .bottom: self = .end
        case .none: self = defaultAlignment
        }
    }
}

extension JustifyContent {
    init(_ alignment: StackHorizontalAlignment, default defaultJustifyContent: JustifyContent) {
        switch alignment {
        case .left: self = .start
        case .middle: self = .center
        case .right: self = .end
        case .none: self = defaultJustifyContent
        }
    }

    init(_ alignment: StackVerticalAlignment, default defaultJustifyContent: JustifyContent) {
        switch alignment {
        case .top: self = .start
        case .center: self = .center
        case .bottom: self = .end
        case .none: self = defaultJustifyContent
        }
    }
}
