import KimeCore
import KimeLayout
import UIKit

/// A cached layout together with the constraints it was computed for.
package struct DisplayNodeLayout: Sendable {
    package var layout: ComputedLayout?
    package var constrainedSize: SizeRange = .zero
    package var parentSize: CGSize = .zero
    package var requestedLayoutFromAbove = false
    /// Node's `layoutVersion` when calculated; 0 = invalid.
    package var version: UInt = 0

    package init() {}

    package init(layout: ComputedLayout?, constrainedSize: SizeRange, parentSize: CGSize, version: UInt) {
        self.layout = layout
        self.constrainedSize = constrainedSize
        self.parentSize = parentSize
        self.version = version
    }

    package func isValid(for constrainedSize: SizeRange, parentSize: CGSize, version: UInt) -> Bool {
        isValid(version: version)
            && Self.isSameDimension(self.parentSize.width, parentSize.width)
            && Self.isSameDimension(self.parentSize.height, parentSize.height)
            && self.constrainedSize == constrainedSize
    }

    /// Equal, or undefined (`ParentSize.undefinedDimension`, a NaN) on both sides: stacks pass an undefined
    /// parent dimension to their children, and NaN never compares equal to itself.
    private static func isSameDimension(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    package func isValid(version: UInt) -> Bool {
        hasLayout && self.version >= version
    }

    /// Pattern test avoiding `ComputedLayout`'s `Equatable` copy.
    package var hasLayout: Bool {
        if case .some = layout {
            return true
        }
        return false
    }

    /// Reads `layout?.size` without copying `ComputedLayout`.
    package var layoutSize: CGSize? {
        switch layout {
        case .some(let value): value.size
        case .none: nil
        }
    }

    package mutating func invalidate() {
        version = 0
    }
}

/// Which layout phases are timed.
public struct PerformanceMeasurementOptions: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let layoutProvider = PerformanceMeasurementOptions(rawValue: 1 << 0)
    public static let layoutComputation = PerformanceMeasurementOptions(rawValue: 1 << 1)
}

/// Accumulated timings.
public struct PerformanceMeasurements: Sendable, Equatable {
    public var layoutProviderTotalTime: TimeInterval = 0
    public var layoutProviderPassCount = 0
    public var layoutComputationTotalTime: TimeInterval = 0
    public var layoutComputationPassCount = 0
    public init() {}
}
