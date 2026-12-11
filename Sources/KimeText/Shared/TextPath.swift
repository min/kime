import CoreGraphics
import UIKit

/// A value-typed path for text containers and exclusion regions. It stores path elements so it can cross
/// isolation boundaries and can be converted to a Core Graphics path for drawing.
public struct TextPath: Sendable, Hashable {
    /// One path element, in the path's own coordinate space.
    public enum Element: Sendable, Hashable {
        case move(to: CGPoint)
        case line(to: CGPoint)
        case quadCurve(to: CGPoint, control: CGPoint)
        case curve(to: CGPoint, control1: CGPoint, control2: CGPoint)
        case close
    }

    /// The elements, in drawing order.
    public var elements: [Element]

    /// Creates a path from elements.
    public init(elements: [Element] = []) {
        self.elements = elements
    }

    /// Captures the elements of `path`.
    public init(cgPath: CGPath) {
        var elements: [Element] = []
        cgPath.applyWithBlock { pointer in
            let element = pointer.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint: elements.append(.move(to: points[0]))
            case .addLineToPoint: elements.append(.line(to: points[0]))
            case .addQuadCurveToPoint: elements.append(.quadCurve(to: points[1], control: points[0]))
            case .addCurveToPoint: elements.append(.curve(to: points[2], control1: points[0], control2: points[1]))
            case .closeSubpath: elements.append(.close)
            @unknown default: break
            }
        }
        self.elements = elements
    }

    /// Captures the elements of a bezier path.
    public init(bezierPath: UIBezierPath) {
        self.init(cgPath: bezierPath.cgPath)
    }

    /// A closed rectangle.
    public init(rect: CGRect) {
        self.init(cgPath: CGPath(rect: rect, transform: nil))
    }

    /// A closed ellipse inscribed in `ellipseRect`.
    public init(ellipseRect: CGRect) {
        self.init(cgPath: CGPath(ellipseIn: ellipseRect, transform: nil))
    }

    /// An immutable `CGPath` with these elements.
    public var cgPath: CGPath {
        let path = CGMutablePath()
        for element in elements {
            switch element {
            case .move(let to): path.move(to: to)
            case .line(let to): path.addLine(to: to)
            case .quadCurve(let to, let control): path.addQuadCurve(to: to, control: control)
            case .curve(let to, let control1, let control2): path.addCurve(
                    to: to,
                    control1: control1,
                    control2: control2
                )
            case .close: path.closeSubpath()
            }
        }
        return path.copy() ?? path
    }

    /// Bounding box including control points (matches `UIBezierPath.bounds`).
    public var bounds: CGRect {
        cgPath.boundingBox
    }

    /// Whether the path has no elements.
    public var isEmpty: Bool {
        elements.isEmpty
    }
}
