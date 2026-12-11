import KimeCore
import KimeLayout
import UIKit

extension NodeLayer {
    /// Asks `asyncDelegate` to display (asynchronously if allowed); no-op while suspended.
    open override func display() {
        assertMainThread()
        super.contents = super.contents
        guard !isDisplaySuspended else { return }
        display(asynchronously: displaysAsynchronously)
    }

    /// Displays now, synchronously.
    public func displayImmediately() {
        assertMainThread()
        display(asynchronously: false)
    }

    private func display(asynchronously: Bool) {
        if bounds.isEmpty {
            attemptedDisplayWhileZeroSized = true
        }
        asyncDelegate?.displayAsyncLayer(self, asynchronously: asynchronously)
    }

    /// Cancels in-flight async display.
    public func cancelAsyncDisplay() {
        assertMainThread()
        asyncDelegate?.cancelDisplayAsyncLayer(self)
    }

    /// Ignored while display is suspended.
    open override func setNeedsDisplay() {
        assertMainThread()
        cancelAsyncDisplay()
        if !isDisplaySuspended {
            super.setNeedsDisplay()
        }
    }

    /// Whether this layer currently needs display.
    package var displayIsPending: Bool {
        needsDisplay()
    }

    /// The concurrent queue display operations run on.
    package static var displayQueue: DispatchQueue {
        sharedDisplayQueue
    }

    private static let sharedDisplayQueue = DispatchQueue(
        label: "org.Kime.NodeLayer.displayQueue", qos: .userInitiated, attributes: .concurrent
    )

    /// Rejects a position with a NaN or infinite component.
    open override var position: CGPoint {
        get { super.position }
        set {
            guard NonFatalAssertion.check(
                newValue.isValidForLayout,
                "Caught attempt to set invalid position \(newValue) on \(self)."
            ) else { return }
            super.position = newValue
        }
    }

    /// Rejects a transform with a NaN or infinite component.
    open override var transform: CATransform3D {
        get { super.transform }
        set {
            guard NonFatalAssertion.check(
                newValue.isValidForLayout,
                "Caught attempt to set invalid transform on \(self)."
            ) else { return }
            super.transform = newValue
        }
    }
}
