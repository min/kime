import KimeCore
import UIKit

/// How a node draws its contents. Both closures can run off the main thread and must use only their
/// arguments.
public enum DisplayFunction: Sendable {
    /// Draw into a bitmap context of the node's bounds size.
    case draw(renderer: @Sendable (_ context: DrawingContext) -> Void)
    /// Return an image to use as contents.
    case image(renderer: @Sendable (_ parameters: (any Sendable)?, _ isCancelled: @Sendable () -> Bool) -> UIImage?)
}

/// What a `.draw` display function receives.
public struct DrawingContext {
    /// The current graphics context (the bitmap being drawn).
    public let cgContext: CGContext
    /// The node's bounds at the time display started.
    public let bounds: CGRect
    /// The value returned by the node's `drawParameters()`.
    public let parameters: (any Sendable)?
    /// Whether the node is being drawn as part of a rasterized ancestor (no background fill wanted).
    public let isRasterizing: Bool
    /// Returns true once the display has been cancelled; check it in long drawing loops.
    public let isCancelled: @Sendable () -> Bool

    package init(
        cgContext: CGContext,
        bounds: CGRect,
        parameters: (any Sendable)?,
        isRasterizing: Bool,
        isCancelled: @escaping @Sendable () -> Bool
    ) {
        self.cgContext = cgContext
        self.bounds = bounds
        self.parameters = parameters
        self.isRasterizing = isRasterizing
        self.isCancelled = isCancelled
    }
}

/// A hook that adjusts the drawing context before or after a node's content is drawn. Runs off the main
/// thread.
public typealias ContextModifier = @Sendable (CGContext, (any Sendable)?) -> Void

/// How corners are rounded.
public enum CornerRoundingType: Sendable, Equatable {
    /// `CALayer.cornerRadius`; triggers offscreen rendering.
    case defaultSlowCALayer
    /// Rounding drawn into the contents during display; requires an opaque background colour.
    case precomposited
    /// Four overlay layers drawn with the background colour of the supernode.
    case clipping

    /// All four corners.
    public static let allCorners: CACornerMask = [
        .layerMinXMinYCorner,
        .layerMaxXMinYCorner,
        .layerMinXMaxYCorner,
        .layerMaxXMaxYCorner,
    ]
}
