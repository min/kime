import CoreGraphics
import KimeCore

struct StackPositionedLayout: Sendable {
    var sublayouts: [ComputedLayout]
    var size: CGSize

    static func compute(
        _ layout: StackUnpositionedLayout, style: StackLayoutStyle, sizeRange: SizeRange
    ) -> StackPositionedLayout {
        let lines = layout.lines
        if lines.isEmpty {
            return StackPositionedLayout(sublayouts: [], size: .zero)
        }

        let direction = style.direction
        let crossViolation = StackUnpositionedLayout.computeCrossViolation(
            crossDimensionSum: layout.crossDimensionSum, style: style, sizeRange: sizeRange
        )
        let (crossOffset, crossSpacing) = crossOffsetAndSpacingForEachLine(
            numberOfLines: lines.count, crossViolation: crossViolation, alignContent: style.alignContent
        )

        var sublayouts: [ComputedLayout] = []
        sublayouts.reserveCapacity(lines.reduce(0) { $0 + $1.items.count })
        var p = direction.point(stack: 0, cross: crossOffset)
        var first = true
        for line in lines {
            if !first {
                p += direction.point(stack: 0, cross: crossSpacing + style.lineSpacing)
            }
            first = false

            let stackViolation = StackUnpositionedLayout.computeStackViolation(
                stackDimensionSum: line.stackDimensionSum, style: style, sizeRange: sizeRange
            )
            let (stackOffset, stackSpacing) = stackOffsetAndSpacingForEachItem(
                numberOfItems: line.items.count, stackViolation: stackViolation, justifyContent: style.justifyContent
            )

            direction.setStackValue(stackOffset, in: &p)
            positionItems(of: line, style: style, startingPoint: p, stackSpacing: stackSpacing, into: &sublayouts)
            p += direction.point(stack: -stackOffset, cross: line.crossSize)
        }

        let finalSize = direction.size(stack: layout.stackDimensionSum, cross: layout.crossDimensionSum)
        return StackPositionedLayout(sublayouts: sublayouts, size: sizeRange.clamp(size: finalSize))
    }

    static func crossOffset(
        for item: StackLayoutItem, style: StackLayoutStyle, crossSize: CGFloat, baseline: CGFloat
    ) -> CGFloat {
        switch AlignItems(item.child.style.alignSelf, stackAlignment: style.alignItems) {
        case .end: crossSize - style.direction.crossDimension(item.size)
        case .center: ((crossSize - style.direction.crossDimension(item.size)) / 2).flooredToPixel()
        case .baselineFirst, .baselineLast: baseline - StackUnpositionedLayout.baseline(for: item, style: style)
        case .start, .stretch: 0
        }
    }

    private static func distributedOffsetAndSpacing(
        count: Int, violation: CGFloat, distribution: JustifyContent
    ) -> (offset: CGFloat, spacing: CGFloat) {
        assert(count > 0)
        var mode = distribution
        if mode == .spaceBetween, violation < violationEpsilon || count == 1 {
            mode = .start
        } else if mode == .spaceAround, violation < violationEpsilon || count == 1 {
            mode = .center
        }
        switch mode {
        case .center: return (violation / 2, 0)
        case .end: return (violation, 0)
        case .spaceBetween: return (0, violation / CGFloat(count - 1))
        case .spaceAround:
            let unit = violation / CGFloat(count * 2)
            return (unit, unit * 2)
        case .start: return (0, 0)
        }
    }

    static func crossOffsetAndSpacingForEachLine(
        numberOfLines: Int, crossViolation: CGFloat, alignContent: AlignContent
    ) -> (offset: CGFloat, spacing: CGFloat) {
        let distribution: JustifyContent = switch alignContent {
        case .start, .stretch: .start
        case .center: .center
        case .end: .end
        case .spaceBetween: .spaceBetween
        case .spaceAround: .spaceAround
        }
        return distributedOffsetAndSpacing(count: numberOfLines, violation: crossViolation, distribution: distribution)
    }

    static func stackOffsetAndSpacingForEachItem(
        numberOfItems: Int, stackViolation: CGFloat, justifyContent: JustifyContent
    ) -> (offset: CGFloat, spacing: CGFloat) {
        distributedOffsetAndSpacing(count: numberOfItems, violation: stackViolation, distribution: justifyContent)
    }

    static func positionItems(
        of line: StackUnpositionedLine, style: StackLayoutStyle, startingPoint: CGPoint, stackSpacing: CGFloat,
        into sublayouts: inout [ComputedLayout]
    ) {
        let direction = style.direction
        var p = startingPoint
        var first = true
        for item in line.items {
            p += direction.point(stack: item.child.style.spacingBefore, cross: 0)
            if !first {
                p += direction.point(stack: style.spacing + stackSpacing, cross: 0)
            }
            first = false
            let crossOffset = crossOffset(for: item, style: style, crossSize: line.crossSize, baseline: line.baseline)
            var sublayout = item.measuredLayout
            sublayout.position = p + direction.point(stack: 0, cross: crossOffset)
            p += direction.point(
                stack: direction.stackDimension(sublayout.size) + item.child.style.spacingAfter,
                cross: 0
            )
            sublayouts.append(sublayout)
        }
    }
}
