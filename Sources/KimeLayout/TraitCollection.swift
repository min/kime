import CoreGraphics
import Foundation
import KimeCore

// A UIKit-free value; KimeDisplay bridges it to and from `UITraitCollection`. Raw values match the
// corresponding UIKit enums so the bridge is a raw-value conversion.

/// The display traits propagated through a layout element tree.
public struct TraitCollection: Sendable, Equatable, CustomStringConvertible {
    /// The space available along a horizontal or vertical axis.
    public enum SizeClass: Int, Sendable {
        case unspecified = 0, compact = 1, regular = 2
    }

    /// The range of colours the display can represent.
    public enum DisplayGamut: Int, Sendable {
        case unspecified = -1, sRGB = 0, p3 = 1
    }

    /// The device interface family.
    public enum UserInterfaceIdiom: Int, Sendable {
        case unspecified = -1, phone = 0, pad = 1, tv = 2, carPlay = 3, mac = 5, vision = 6
    }

    /// Whether the device can sense changes in touch pressure.
    public enum ForceTouchCapability: Int, Sendable {
        case unknown = 0, unavailable = 1, available = 2
    }

    /// The direction in which content is laid out.
    public enum LayoutDirection: Int, Sendable {
        case unspecified = -1, leftToRight = 0, rightToLeft = 1
    }

    /// The interface’s light or dark appearance.
    public enum UserInterfaceStyle: Int, Sendable {
        case unspecified = 0, light = 1, dark = 2
    }

    /// The visual level of the interface.
    public enum UserInterfaceLevel: Int, Sendable {
        case unspecified = -1, base = 0, elevated = 1
    }

    /// The preferred contrast of the interface.
    public enum AccessibilityContrast: Int, Sendable {
        case unspecified = -1, normal = 0, high = 1
    }

    /// The preferred font weight for legibility.
    public enum LegibilityWeight: Int, Sendable {
        case unspecified = -1, regular = 0, bold = 1
    }

    /// The preferred Dynamic Type category, stored as UIKit’s raw string value.
    public struct ContentSizeCategory: RawRepresentable, Sendable, Hashable {
        public let rawValue: String
        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// `UIContentSizeCategoryUnspecified`.
        public static let unspecified = ContentSizeCategory(rawValue: "_UICTContentSizeCategoryUnspecified")
    }

    public var horizontalSizeClass: SizeClass = .unspecified
    public var verticalSizeClass: SizeClass = .unspecified
    public var displayScale: CGFloat = 0
    public var displayGamut: DisplayGamut = .unspecified
    public var userInterfaceIdiom: UserInterfaceIdiom = .unspecified
    public var forceTouchCapability: ForceTouchCapability = .unknown
    public var layoutDirection: LayoutDirection = .unspecified
    public var userInterfaceStyle: UserInterfaceStyle = .unspecified
    public var preferredContentSizeCategory: ContentSizeCategory = .unspecified
    public var containerSize: CGSize = .zero
    public var userInterfaceLevel: UserInterfaceLevel = .unspecified
    public var accessibilityContrast: AccessibilityContrast = .unspecified
    public var legibilityWeight: LegibilityWeight = .unspecified

    /// Every trait unspecified, scale 0, container size zero.
    public init() {}

    /// Default traits for an element that has yet to inherit its environment.
    public static let `default` = TraitCollection()

    /// A description of the traits for debugging.
    public var description: String {
        func sizeClass(_ value: SizeClass) -> String {
            switch value {
            case .compact: "Compact"
            case .regular: "Regular"
            case .unspecified: "Unspecified"
            }
        }
        let idiom = switch userInterfaceIdiom {
        case .tv: "TV"
        case .pad: "Pad"
        case .phone: "Phone"
        case .carPlay: "CarPlay"
        default: "Unspecified"
        }
        let forceTouch = switch forceTouchCapability {
        case .available: "Available"
        case .unavailable: "Unavailable"
        case .unknown: "Unknown"
        }
        let style = switch userInterfaceStyle {
        case .light: "Light"
        case .dark: "Dark"
        case .unspecified: "Unspecified"
        }
        let direction = switch layoutDirection {
        case .leftToRight: "LeftToRight"
        case .rightToLeft: "RightToLeft"
        case .unspecified: "Unspecified"
        }
        let gamut = switch displayGamut {
        case .sRGB: "sRGB"
        case .p3: "P3"
        case .unspecified: "Unspecified"
        }
        let level = switch userInterfaceLevel {
        case .base: "Base"
        case .elevated: "Elevated"
        case .unspecified: "Unspecified"
        }
        let contrast = switch accessibilityContrast {
        case .normal: "Normal"
        case .high: "High"
        case .unspecified: "Unspecified"
        }
        let weight = switch legibilityWeight {
        case .regular: "Regular"
        case .bold: "Bold"
        case .unspecified: "Unspecified"
        }
        let properties = [
            "verticalSizeClass = \(sizeClass(verticalSizeClass))",
            "horizontalSizeClass = \(sizeClass(horizontalSizeClass))",
            "displayScale = \(String(format: "%.0lf", Double(displayScale)))",
            "userInterfaceIdiom = \(idiom)",
            "forceTouchCapability = \(forceTouch)",
            "userInterfaceStyle = \(style)",
            "layoutDirection = \(direction)",
            "preferredContentSizeCategory = \(preferredContentSizeCategory.rawValue)",
            "displayGamut = \(gamut)",
            "userInterfaceLevel = \(level)",
            "accessibilityContrast = \(contrast)",
            "legibilityWeight = \(weight)",
            "containerSize = \(String(format: "{%.17g, %.17g}", Double(containerSize.width), Double(containerSize.height)))",
        ]
        return "{ \(properties.joined(separator: "; ")) }"
    }
}
