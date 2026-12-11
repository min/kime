import KimeCore
import KimeDisplay
import KimeLists
import KimeNodes
import UIKit

/// The on/off switches of Kime's debug tools.
@MainActor public enum DebugOverlays {
    /// Shows a label on image nodes whose image is drawn scaled, with the ratio of image pixels to
    /// drawn pixels (forwards to `ImageNode.showsImageScalingOverlay`). Default false.
    public static var showsImageScalingOverlay: Bool {
        get { ImageNode.showsImageScalingOverlay }
        set { ImageNode.showsImageScalingOverlay = newValue }
    }

    /// Draws a translucent overlay over each control node's tappable area, including
    /// `hitTestSlop` (forwards to `ControlNode.showsHitTestOverlay`). Default false.
    public static var showsHitTestOverlay: Bool {
        get { ControlNode.showsHitTestOverlay }
        set { ControlNode.showsHitTestOverlay = newValue }
    }

    /// Shows a draggable overlay in the key window with one bar per visible collection or table node, drawing
    /// its visible, display and preload ranges. Turning it off removes the overlay. Default false.
    public static var showsRangeOverlay = false {
        didSet {
            guard showsRangeOverlay != oldValue else { return }
            if showsRangeOverlay {
                RangeController.debugObserver = RangeDebugOverlayView.Observer()
            } else {
                RangeController.debugObserver = nil
                RangeDebugOverlayView.tearDown()
            }
        }
    }

    /// Enables the tips system: nodes that could be improved (for example made layer backed) get a tappable
    /// green overlay in a window above the app. Turning it off removes the tips window. Default false.
    public static var showsTips: Bool {
        get { DebugTipsController.shared.isRunning }
        set {
            if newValue {
                DebugTipsController.shared.start()
            } else {
                DebugTipsController.shared.stop()
            }
        }
    }
}
