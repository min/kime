import CoreGraphics
import KimeCore
import Synchronization

let violationEpsilon: CGFloat = 0.01

struct StackLayoutChild: Sendable {
    var element: any LayoutElement
    var style: LayoutStyle
}

struct StackLayoutItem: Sendable {
    var child: StackLayoutChild
    var layout: ComputedLayout?

    var measuredLayout: ComputedLayout {
        guard let layout else {
            preconditionFailure("Stack item used before it was measured: \(child.element)")
        }
        return layout
    }

    var size: CGSize {
        measuredLayout.size
    }
}

struct StackUnpositionedLine: Sendable {
    var items: [StackLayoutItem] = []
    var stackDimensionSum: CGFloat = 0
    var crossSize: CGFloat = 0
    var baseline: CGFloat = 0
}

struct StackUnpositionedLayout: Sendable {
    var lines: [StackUnpositionedLine] = []
    var stackDimensionSum: CGFloat = 0
    var crossDimensionSum: CGFloat = 0

    static func compute(
        children: [StackLayoutChild],
        style: StackLayoutStyle,
        sizeRange: SizeRange,
        concurrent: Bool
    ) -> StackUnpositionedLayout {
        if children.isEmpty {
            return StackUnpositionedLayout()
        }

        let parentSize = CGSize(
            width: sizeRange.min.width == sizeRange.max.width ? sizeRange.min.width : ParentSize.undefinedDimension,
            height: sizeRange.min.height == sizeRange.max.height ? sizeRange.min.height : ParentSize.undefinedDimension
        )
        let optimizedFlexing = useOptimizedFlexing(children: children, style: style, sizeRange: sizeRange)
        var items = children.map { StackLayoutItem(child: $0, layout: nil) }

        layoutItemsAlongUnconstrainedStackDimension(
            &items, style: style, concurrent: concurrent, sizeRange: sizeRange, parentSize: parentSize,
            useOptimizedFlexing: optimizedFlexing
        )
        var lines = collectChildrenIntoLines(consume items, style: style, sizeRange: sizeRange)
        flexLinesAlongStackDimension(
            &lines, style: style, concurrent: concurrent, sizeRange: sizeRange, parentSize: parentSize,
            useOptimizedFlexing: optimizedFlexing
        )
        computeLinesCrossSizeAndBaseline(&lines, style: style, sizeRange: sizeRange)
        stretchLinesAlongCrossDimension(
            &lines, style: style, concurrent: concurrent, sizeRange: sizeRange, parentSize: parentSize
        )

        var layoutStackDimensionSum: CGFloat = 0
        for index in lines.indices {
            lines[index].stackDimensionSum = computeItemsStackDimensionSum(lines[index].items, style: style)
            layoutStackDimensionSum = max(lines[index].stackDimensionSum, layoutStackDimensionSum)
        }
        let layoutCrossDimensionSum = computeLinesCrossDimensionSum(lines, style: style)

        return StackUnpositionedLayout(
            lines: lines, stackDimensionSum: layoutStackDimensionSum, crossDimensionSum: layoutCrossDimensionSum
        )
    }

    static func baseline(for item: StackLayoutItem, style: StackLayoutStyle) -> CGFloat {
        switch AlignItems(item.child.style.alignSelf, stackAlignment: style.alignItems) {
        case .baselineFirst: item.child.style.ascender
        case .baselineLast: style.direction.crossDimension(item.size) + item.child.style.descender
        default: 0
        }
    }

    static func computeViolation(sum: CGFloat, min: CGFloat, max: CGFloat) -> CGFloat {
        sum < min ? min - sum : (sum > max ? max - sum : 0)
    }

    static func computeStackViolation(
        stackDimensionSum: CGFloat, style: StackLayoutStyle, sizeRange: SizeRange
    ) -> CGFloat {
        computeViolation(
            sum: stackDimensionSum,
            min: style.direction.stackDimension(sizeRange.min),
            max: style.direction.stackDimension(sizeRange.max)
        )
    }

    static func computeCrossViolation(
        crossDimensionSum: CGFloat, style: StackLayoutStyle, sizeRange: SizeRange
    ) -> CGFloat {
        computeViolation(
            sum: crossDimensionSum,
            min: style.direction.crossDimension(sizeRange.min),
            max: style.direction.crossDimension(sizeRange.max)
        )
    }
}

// MARK: - Engine steps

extension StackUnpositionedLayout {
    static func crossChildLayout(
        child: StackLayoutChild, style: StackLayoutStyle,
        stackMin: CGFloat, stackMax: CGFloat, crossMin: CGFloat, crossMax: CGFloat, parentSize: CGSize
    ) -> ComputedLayout {
        let alignItems = AlignItems(child.style.alignSelf, stackAlignment: style.alignItems)
        var childCrossMin: CGFloat = 0
        var childCrossMax = crossMax
        if alignItems == .stretch {
            let resolved = child.style.size.resolve(parentSize: ParentSize.undefined)
            let isVertical = style.direction == .vertical
            let computedMin = isVertical ? resolved.min.width : resolved.min.height
            let computedMax = isVertical ? resolved.max.width : resolved.max.height
            childCrossMin = computedMin != 0 ? computedMin : crossMin
            childCrossMax = computedMax == .infinity ? crossMax : computedMax
        }
        let childSizeRange = style.direction.sizeRange(
            stackMin: stackMin, stackMax: stackMax, crossMin: childCrossMin, crossMax: childCrossMax
        )
        return child.element.measure(sizeRange: childSizeRange, parentSize: parentSize)
    }

    static func forEachIndex(_ count: Int, concurrent: Bool, _ work: @Sendable (Int) -> Void) {
        if count == 0 {
            return
        }
        if count == 1 {
            work(0)
            return
        }
        if !concurrent {
            for index in 0..<count {
                work(index)
            }
            return
        }
        let scale = ScreenScale.current
        ParallelDispatch.apply(iterations: count) { index in
            ScreenScale.withValue(scale) { work(index) }
        }
    }

    static func relayoutItems(
        _ items: inout [StackLayoutItem], concurrent: Bool,
        _ relayout: @Sendable (Int, StackLayoutItem) -> ComputedLayout?
    ) {
        guard concurrent, items.count > 1 else {
            for index in items.indices {
                if let layout = relayout(index, items[index]) {
                    items[index].layout = layout
                }
            }
            return
        }
        let snapshot = items
        let results = Mutex([ComputedLayout?](repeating: nil, count: snapshot.count))
        forEachIndex(snapshot.count, concurrent: true) { index in
            if let layout = relayout(index, snapshot[index]) {
                results.withLock { $0[index] = layout }
            }
        }
        for (index, layout) in results.withLock({ $0 }).enumerated() {
            if let layout {
                items[index].layout = layout
            }
        }
    }

    static func computeLinesCrossDimensionSum(_ lines: [StackUnpositionedLine], style: StackLayoutStyle) -> CGFloat {
        let spacing = lines.isEmpty ? 0 : style.lineSpacing * CGFloat(lines.count - 1)
        return lines.reduce(spacing) { $0 + $1.crossSize }
    }

    static func stretchItemsAlongCrossDimension(
        _ items: inout [StackLayoutItem], style: StackLayoutStyle, concurrent: Bool,
        parentSize: CGSize, crossSize: CGFloat
    ) {
        relayoutItems(&items, concurrent: concurrent) { _, item in
            let alignItems = AlignItems(item.child.style.alignSelf, stackAlignment: style.alignItems)
            guard alignItems == .stretch else { return nil }
            let cross = style.direction.crossDimension(item.size)
            let stack = style.direction.stackDimension(item.size)
            guard crossSize - cross > violationEpsilon else { return nil }
            return crossChildLayout(
                child: item.child, style: style, stackMin: stack, stackMax: stack,
                crossMin: crossSize, crossMax: crossSize, parentSize: parentSize
            )
        }
    }

    static func stretchLinesAlongCrossDimension(
        _ lines: inout [StackUnpositionedLine], style: StackLayoutStyle, concurrent: Bool,
        sizeRange: SizeRange, parentSize: CGSize
    ) {
        assert(!lines.isEmpty)
        let numOfLines = lines.count
        let violation = computeCrossViolation(
            crossDimensionSum: computeLinesCrossDimensionSum(lines, style: style), style: style, sizeRange: sizeRange
        )
        let shouldStretchLines = numOfLines > 1 && style.alignContent == .stretch && violation > violationEpsilon
        let extraCrossSizePerLine = violation / CGFloat(numOfLines)
        for index in lines.indices {
            if shouldStretchLines {
                lines[index].crossSize += extraCrossSizePerLine
            }
            stretchItemsAlongCrossDimension(
                &lines[index].items, style: style, concurrent: concurrent, parentSize: parentSize,
                crossSize: lines[index].crossSize
            )
        }
    }

    static func isBaselineAligned(_ item: StackLayoutItem, style: StackLayoutStyle) -> Bool {
        let alignItems = AlignItems(item.child.style.alignSelf, stackAlignment: style.alignItems)
        return alignItems == .baselineFirst || alignItems == .baselineLast
    }

    static func computeLinesCrossSizeAndBaseline(
        _ lines: inout [StackUnpositionedLine], style: StackLayoutStyle, sizeRange: SizeRange
    ) {
        assert(!lines.isEmpty)
        let isSingleLine = lines.count == 1
        let minCrossSize = style.direction.crossDimension(sizeRange.min)
        let maxCrossSize = style.direction.crossDimension(sizeRange.max)

        if isSingleLine, minCrossSize == maxCrossSize {
            lines[0].crossSize = minCrossSize
            for item in lines[0].items where isBaselineAligned(item, style: style) {
                lines[0].baseline = max(lines[0].baseline, baseline(for: item, style: style))
            }
            return
        }

        for index in lines.indices {
            var maxStartToBaseline: CGFloat = 0
            var maxBaselineToEnd: CGFloat = 0
            var maxItemCrossSize: CGFloat = 0

            for item in lines[index].items {
                let itemCross = style.direction.crossDimension(item.size)
                if isBaselineAligned(item, style: style) {
                    let itemBaseline = baseline(for: item, style: style)
                    maxStartToBaseline = max(maxStartToBaseline, itemBaseline)
                    maxBaselineToEnd = max(maxBaselineToEnd, itemCross - itemBaseline)
                } else {
                    maxItemCrossSize = max(maxItemCrossSize, itemCross)
                }
            }

            lines[index].crossSize = max(maxStartToBaseline + maxBaselineToEnd, maxItemCrossSize)
            if isSingleLine {
                lines[index].crossSize = min(max(minCrossSize, lines[index].crossSize), maxCrossSize)
            }
            lines[index].baseline = maxStartToBaseline
        }
    }

    static func flexFactor(of item: StackLayoutItem, violation: CGFloat) -> CGFloat {
        abs(violation) < violationEpsilon ? 0 :
            (violation > 0 ? item.child.style.flexGrow : item.child.style.flexShrink)
    }

    static func scaledFlexShrinkFactor(
        of item: StackLayoutItem, style: StackLayoutStyle, flexFactorSum: CGFloat
    ) -> CGFloat {
        style.direction.stackDimension(item.size) * (item.child.style.flexShrink / flexFactorSum)
    }

    static func flexAdjustments(
        for items: [StackLayoutItem], style: StackLayoutStyle, violation: CGFloat, flexFactorSum: CGFloat
    ) -> [CGFloat] {
        if violation > 0 {
            return items.map { (violation * ($0.child.style.flexGrow / flexFactorSum)).rounded(.down) }
        }
        let scaledSum = items.reduce(CGFloat(0)) {
            $0 + scaledFlexShrinkFactor(of: $1, style: style, flexFactorSum: flexFactorSum)
        }
        return items.map { item in
            guard scaledSum != 0 else { return 0 }
            let ratio = scaledFlexShrinkFactor(of: item, style: style, flexFactorSum: flexFactorSum) / scaledSum
            return -abs(ratio * violation)
        }
    }

    static func isFlexibleInBothDirections(_ child: StackLayoutChild) -> Bool {
        child.style.flexGrow > 0 && child.style.flexShrink > 0
    }

    static func layoutFlexibleChildrenAtZeroSize(
        _ items: inout [StackLayoutItem], style: StackLayoutStyle, concurrent: Bool,
        sizeRange: SizeRange, parentSize: CGSize
    ) {
        relayoutItems(&items, concurrent: concurrent) { _, item in
            guard isFlexibleInBothDirections(item.child) else { return nil }
            return crossChildLayout(
                child: item.child, style: style, stackMin: 0, stackMax: 0,
                crossMin: style.direction.crossDimension(sizeRange.min),
                crossMax: style.direction.crossDimension(sizeRange.max), parentSize: parentSize
            )
        }
    }

    static func computeItemsStackDimensionSum(_ items: [StackLayoutItem], style: StackLayoutStyle) -> CGFloat {
        let childSpacingSum = items.reduce(items.isEmpty ? 0 : style.spacing * CGFloat(items.count - 1)) {
            $0 + $1.child.style.spacingBefore + $1.child.style.spacingAfter
        }
        return items.reduce(childSpacingSum) { $0 + style.direction.stackDimension($1.size) }
    }

    static func useOptimizedFlexing(
        children: [StackLayoutChild], style: StackLayoutStyle, sizeRange: SizeRange
    ) -> Bool {
        let flexibleChildren = children.reduce(0) { $0 + (isFlexibleInBothDirections($1) ? 1 : 0) }
        return flexibleChildren == 1
            && style.direction.stackDimension(sizeRange.min) == style.direction.stackDimension(sizeRange.max)
    }

    static func flexLinesAlongStackDimension(
        _ lines: inout [StackUnpositionedLine], style: StackLayoutStyle, concurrent: Bool,
        sizeRange: SizeRange, parentSize: CGSize, useOptimizedFlexing: Bool
    ) {
        for lineIndex in lines.indices {
            let violation = computeStackViolation(
                stackDimensionSum: computeItemsStackDimensionSum(lines[lineIndex].items, style: style),
                style: style, sizeRange: sizeRange
            )
            let flexFactorSum = lines[lineIndex].items
                .reduce(CGFloat(0)) { $0 + flexFactor(of: $1, violation: violation) }

            if flexFactorSum == 0 {
                if useOptimizedFlexing {
                    layoutFlexibleChildrenAtZeroSize(
                        &lines[lineIndex].items, style: style, concurrent: concurrent,
                        sizeRange: sizeRange, parentSize: parentSize
                    )
                }
                continue
            }

            let flexAdjustment = flexAdjustments(
                for: lines[lineIndex].items, style: style, violation: violation, flexFactorSum: flexFactorSum
            )
            let remainingViolation = flexAdjustment.reduce(violation) { $0 - $1 }
            guard let firstFlexItem = flexAdjustment.firstIndex(where: { $0 != 0 }) else { continue }

            relayoutItems(&lines[lineIndex].items, concurrent: concurrent) { index, item in
                let adjustment = flexAdjustment[index]
                guard adjustment != 0 else { return nil }
                let flexed = max(
                    style.direction.stackDimension(item.size) + adjustment
                        + (index == firstFlexItem && item.child.style.flexGrow > 0 ? remainingViolation : 0),
                    0
                )
                return crossChildLayout(
                    child: item.child, style: style, stackMin: flexed, stackMax: flexed,
                    crossMin: style.direction.crossDimension(sizeRange.min),
                    crossMax: style.direction.crossDimension(sizeRange.max), parentSize: parentSize
                )
            }
        }
    }

    static func collectChildrenIntoLines(
        _ items: consuming [StackLayoutItem], style: StackLayoutStyle, sizeRange: SizeRange
    ) -> [StackUnpositionedLine] {
        if style.flexWrap == .noWrap {
            return [StackUnpositionedLine(items: items)]
        }

        var lines: [StackUnpositionedLine] = []
        var lineItems: [StackLayoutItem] = []
        var lineStackDimensionSum: CGFloat = 0
        var interitemSpacing: CGFloat = 0

        for item in items {
            let itemAndSpacing =
                item.child.style.spacingBefore + style.direction.stackDimension(item.size) + item.child.style
                    .spacingAfter
            let overflows = computeStackViolation(
                stackDimensionSum: lineStackDimensionSum + interitemSpacing + itemAndSpacing,
                style: style, sizeRange: sizeRange
            ) < 0

            if overflows, !lineItems.isEmpty {
                lines.append(StackUnpositionedLine(items: lineItems))
                lineItems.removeAll()
                lineStackDimensionSum = 0
                interitemSpacing = 0
            }

            lineItems.append(item)
            lineStackDimensionSum += interitemSpacing + itemAndSpacing
            interitemSpacing = style.spacing
        }

        lines.append(StackUnpositionedLine(items: lineItems))
        return lines
    }

    static func layoutItemsAlongUnconstrainedStackDimension(
        _ items: inout [StackLayoutItem], style: StackLayoutStyle, concurrent: Bool,
        sizeRange: SizeRange, parentSize: CGSize, useOptimizedFlexing: Bool
    ) {
        let minCross = style.direction.crossDimension(sizeRange.min)
        let maxCross = style.direction.crossDimension(sizeRange.max)
        let parentStack = style.direction.stackDimension(parentSize)

        relayoutItems(&items, concurrent: concurrent) { _, item in
            if useOptimizedFlexing, isFlexibleInBothDirections(item.child) {
                return ComputedLayout(element: item.child.element, size: .zero)
            }
            let flexBasis = item.child.style.flexBasis
            return crossChildLayout(
                child: item.child, style: style,
                stackMin: flexBasis.resolve(parentSize: parentStack, autoSize: 0),
                stackMax: flexBasis.resolve(parentSize: parentStack, autoSize: .infinity),
                crossMin: minCross, crossMax: maxCross, parentSize: parentSize
            )
        }
    }
}
