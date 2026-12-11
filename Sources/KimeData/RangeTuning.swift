import CoreGraphics
import KimeCore

/// How far beyond the visible bounds a range extends, in screenfuls.
public struct RangeTuningParameters: Sendable, Hashable {
    public var leadingBufferScreenfuls: CGFloat
    public var trailingBufferScreenfuls: CGFloat

    public init(leadingBufferScreenfuls: CGFloat, trailingBufferScreenfuls: CGFloat) {
        self.leadingBufferScreenfuls = leadingBufferScreenfuls
        self.trailingBufferScreenfuls = trailingBufferScreenfuls
    }

    public static let zero = RangeTuningParameters(leadingBufferScreenfuls: 0, trailingBufferScreenfuls: 0)
}

/// A complete set of tuning parameters a range controller can switch between.
public enum LayoutRangeMode: Int8, Sendable, Hashable {
    case unspecified = -1
    case minimum = 0
    case full
    case visibleOnly
    case lowMemory

    public static let count = 4
}

/// The kind of work a range drives.
public enum LayoutRangeType: Int, Sendable, Hashable, CaseIterable {
    case display
    case preload

    public static let count = 2
}

package struct RangeTuningTable: Sendable, Hashable {
    private var storage: [[RangeTuningParameters]]

    package static var `default`: RangeTuningTable {
        var table = RangeTuningTable(
            storage: Array(
                repeating: Array(repeating: .zero, count: LayoutRangeType.count),
                count: LayoutRangeMode.count
            )
        )
        table[.full, .display] = RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5)
        table[.full, .preload] = RangeTuningParameters(leadingBufferScreenfuls: 2.5, trailingBufferScreenfuls: 1.5)
        table[.minimum, .display] = RangeTuningParameters(leadingBufferScreenfuls: 0.25, trailingBufferScreenfuls: 0.25)
        table[.minimum, .preload] = RangeTuningParameters(leadingBufferScreenfuls: 0.5, trailingBufferScreenfuls: 0.25)
        return table
    }

    package subscript(mode: LayoutRangeMode, type: LayoutRangeType) -> RangeTuningParameters {
        get {
            precondition(mode != .unspecified, "Requesting a range that is OOB for the configured tuning parameters")
            return storage[Int(mode.rawValue)][type.rawValue]
        }
        set {
            precondition(mode != .unspecified, "Setting a range that is OOB for the configured tuning parameters")
            storage[Int(mode.rawValue)][type.rawValue] = newValue
        }
    }
}

package struct DirectionalScreenfulBuffer: Sendable, Hashable {
    package var positiveDirection: CGFloat
    package var negativeDirection: CGFloat

    package init(positiveDirection: CGFloat, negativeDirection: CGFloat) {
        self.positiveDirection = positiveDirection
        self.negativeDirection = negativeDirection
    }

    private init(forward: Bool, tuningParameters: RangeTuningParameters) {
        positiveDirection = forward ? tuningParameters.leadingBufferScreenfuls : tuningParameters
            .trailingBufferScreenfuls
        negativeDirection = forward ? tuningParameters.trailingBufferScreenfuls : tuningParameters
            .leadingBufferScreenfuls
    }

    package static func horizontal(
        scrollDirection: ScrollDirection,
        tuningParameters: RangeTuningParameters
    ) -> DirectionalScreenfulBuffer {
        DirectionalScreenfulBuffer(forward: scrollDirection.contains(.right), tuningParameters: tuningParameters)
    }

    package static func vertical(
        scrollDirection: ScrollDirection,
        tuningParameters: RangeTuningParameters
    ) -> DirectionalScreenfulBuffer {
        DirectionalScreenfulBuffer(forward: scrollDirection.contains(.down), tuningParameters: tuningParameters)
    }
}

package extension CGRect {
    func expandedToRange(
        _ tuningParameters: RangeTuningParameters,
        scrollableDirections: ScrollDirection,
        scrollDirection: ScrollDirection
    ) -> CGRect {
        var rect = self
        if scrollableDirections.containsHorizontalDirection {
            rect = rect.expandedHorizontally(by: .horizontal(
                scrollDirection: scrollDirection,
                tuningParameters: tuningParameters
            ))
        }
        if scrollableDirections.containsVerticalDirection {
            rect = rect.expandedVertically(by: .vertical(
                scrollDirection: scrollDirection,
                tuningParameters: tuningParameters
            ))
        }
        return rect
    }

    func expandedHorizontally(by buffer: DirectionalScreenfulBuffer) -> CGRect {
        let negative = buffer.negativeDirection * size.width
        return CGRect(
            x: origin.x - negative,
            y: origin.y,
            width: negative + size.width + buffer.positiveDirection * size.width,
            height: size.height
        )
    }

    func expandedVertically(by buffer: DirectionalScreenfulBuffer) -> CGRect {
        let negative = buffer.negativeDirection * size.height
        return CGRect(
            x: origin.x,
            y: origin.y - negative,
            width: size.width,
            height: negative + size.height + buffer.positiveDirection * size.height
        )
    }
}
