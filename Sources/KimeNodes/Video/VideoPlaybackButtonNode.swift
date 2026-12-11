import KimeCore
import KimeDisplay
import Synchronization
import UIKit

/// The small play/pause control of a video player's control bar.
public final class VideoPlaybackButtonNode: ControlNode {
    /// What the button shows.
    public enum ButtonType: Sendable, Hashable {
        case play
        case pause
    }

    struct State: Sendable {
        var buttonType: ButtonType = .play
    }

    nonisolated let playbackStorage = Mutex(State())

    /// Creates the button: not opaque, `.draw` display.
    nonisolated public override init() {
        super.init()
        isOpaque = false
    }

    /// The symbol shown. Changing it redraws.
    nonisolated public var buttonType: ButtonType {
        get { playbackStorage.withLock { $0.buttonType } }
        set {
            let changed = playbackStorage.withLock { state -> Bool in
                guard state.buttonType != newValue else { return false }
                state.buttonType = newValue
                return true
            }
            if changed {
                setNeedsDisplay()
            }
        }
    }

    /// Draws a triangle (play) or two bars (pause) in the tint colour.
    nonisolated public override class var displayFunction: DisplayFunction? {
        .draw { context in
            VideoPlaybackButtonNode.draw(context)
        }
    }

    /// The button type, bounds and tint colour.
    nonisolated public override func drawParameters() -> (any Sendable)? {
        let bounds = threadSafeBounds
        let color: UIColor = tintColor ?? .white
        let buttonType = playbackStorage.withLock { $0.buttonType }
        return DrawParameters(buttonType: buttonType, bounds: bounds, color: color)
    }

    struct DrawParameters: Sendable {
        var buttonType: ButtonType
        var bounds: CGRect
        var color: UIColor
    }

    nonisolated static func draw(_ context: DrawingContext) {
        guard let parameters = context.parameters as? DrawParameters else { return }
        let size = context.bounds.size
        let path = CGMutablePath()
        switch parameters.buttonType {
        case .play:
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            path.closeSubpath()
        case .pause:
            let lineWidth = size.width / 3
            path.addRect(CGRect(x: 0, y: 0, width: lineWidth, height: size.height))
            path.addRect(CGRect(x: lineWidth * 2, y: 0, width: size.width - lineWidth * 2, height: size.height))
        }
        let cgContext = context.cgContext
        cgContext.saveGState()
        cgContext.addPath(path)
        cgContext.setFillColor(parameters.color.cgColor)
        cgContext.fillPath()
        cgContext.restoreGState()
    }
}
