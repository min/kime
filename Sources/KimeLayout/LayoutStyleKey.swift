/// A typed key for a third-party layout option stored on `LayoutElementStyle`.
///
/// Declare a key and expose it as a property, the way SwiftUI environment values are extended:
///
///     private enum ExtendedWidthKey: LayoutStyleKey {
///         static let defaultValue: CGFloat = 0
///     }
///
///     extension LayoutElementStyle {
///         var extendedWidth: CGFloat {
///             get { self[ExtendedWidthKey.self] }
///             set { self[ExtendedWidthKey.self] = newValue }
///         }
///     }
///
/// A custom layout container then reads `child.style.extendedWidth`. Values are stored under the style's
/// lock, so they must be `Sendable`.
public protocol LayoutStyleKey {
    associatedtype Value: Sendable
    /// The value read when the key has not been set.
    static var defaultValue: Value { get }
}
