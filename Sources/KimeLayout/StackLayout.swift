import CoreGraphics
import KimeCore
import Synchronization

/// Stacks children vertically or horizontally.
public final class StackLayout: LayoutContainer {
    struct Configuration: Sendable {
        var direction: Axis
        var spacing: CGFloat
        var horizontalAlignment: StackHorizontalAlignment = .none
        var verticalAlignment: StackVerticalAlignment = .none
        var justifyContent: JustifyContent
        var alignItems: AlignItems
        var flexWrap: FlexWrap
        var alignContent: AlignContent
        var lineSpacing: CGFloat
        var isConcurrent = false

        mutating func resolveHorizontalAlignment() {
            if direction == .horizontal {
                justifyContent = JustifyContent(horizontalAlignment, default: justifyContent)
            } else {
                alignItems = AlignItems(horizontalAlignment, default: alignItems)
            }
        }

        mutating func resolveVerticalAlignment() {
            if direction == .horizontal {
                alignItems = AlignItems(verticalAlignment, default: alignItems)
            } else {
                justifyContent = JustifyContent(verticalAlignment, default: justifyContent)
            }
        }

        func assertNoAlignmentOverride() {
            assert(
                horizontalAlignment == .none,
                "Cannot set this property directly because horizontalAlignment is being used"
            )
            assert(
                verticalAlignment == .none,
                "Cannot set this property directly because verticalAlignment is being used"
            )
        }
    }

    public let core = LayoutContainerCore()
    let configuration: Mutex<Configuration>

    public init(
        direction: Axis = .horizontal,
        spacing: CGFloat = 0,
        justifyContent: JustifyContent = .start,
        alignItems: AlignItems = .stretch,
        flexWrap: FlexWrap = .noWrap,
        alignContent: AlignContent = .start,
        lineSpacing: CGFloat = 0,
        children: [any LayoutElement] = []
    ) {
        configuration = Mutex(Configuration(
            direction: direction, spacing: spacing, justifyContent: justifyContent, alignItems: alignItems,
            flexWrap: flexWrap, alignContent: alignContent, lineSpacing: lineSpacing
        ))
        self.children = children
    }

    public static func vertical() -> StackLayout {
        StackLayout(direction: .vertical)
    }

    public static func horizontal() -> StackLayout {
        StackLayout(direction: .horizontal)
    }

    private func mutate(_ body: (inout Configuration) -> Void) {
        assert(isMutable, "Cannot set properties when layout spec is not mutable")
        configuration.withLock { body(&$0) }
    }

    public var direction: Axis {
        get { configuration.withLock { $0.direction } }
        set {
            mutate { c in
                guard c.direction != newValue else { return }
                c.direction = newValue
                c.resolveHorizontalAlignment()
                c.resolveVerticalAlignment()
            }
        }
    }

    public var spacing: CGFloat {
        get { configuration.withLock { $0.spacing } }
        set { mutate { $0.spacing = newValue } }
    }

    public var horizontalAlignment: StackHorizontalAlignment {
        get { configuration.withLock { $0.horizontalAlignment } }
        set {
            mutate { c in
                guard c.horizontalAlignment != newValue else { return }
                c.horizontalAlignment = newValue
                c.resolveHorizontalAlignment()
            }
        }
    }

    public var verticalAlignment: StackVerticalAlignment {
        get { configuration.withLock { $0.verticalAlignment } }
        set {
            mutate { c in
                guard c.verticalAlignment != newValue else { return }
                c.verticalAlignment = newValue
                c.resolveVerticalAlignment()
            }
        }
    }

    public var justifyContent: JustifyContent {
        get { configuration.withLock { $0.justifyContent } }
        set { mutate { $0.assertNoAlignmentOverride(); $0.justifyContent = newValue } }
    }

    public var alignItems: AlignItems {
        get { configuration.withLock { $0.alignItems } }
        set { mutate { $0.assertNoAlignmentOverride(); $0.alignItems = newValue } }
    }

    public var flexWrap: FlexWrap {
        get { configuration.withLock { $0.flexWrap } }
        set { configuration.withLock { $0.flexWrap = newValue } }
    }

    public var alignContent: AlignContent {
        get { configuration.withLock { $0.alignContent } }
        set { configuration.withLock { $0.alignContent = newValue } }
    }

    public var lineSpacing: CGFloat {
        get { configuration.withLock { $0.lineSpacing } }
        set { configuration.withLock { $0.lineSpacing = newValue } }
    }

    public var isConcurrent: Bool {
        get { configuration.withLock { $0.isConcurrent } }
        set { configuration.withLock { $0.isConcurrent = newValue } }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let children = children
        if children.isEmpty {
            return ComputedLayout(element: self, size: sizeRange.min)
        }

        let stackChildren = children.map { StackLayoutChild(element: $0, style: $0.style) }
        let config = configuration.withLock { $0 }
        let style = StackLayoutStyle(
            direction: config.direction, spacing: config.spacing, justifyContent: config.justifyContent,
            alignItems: config.alignItems, flexWrap: config.flexWrap, alignContent: config.alignContent,
            lineSpacing: config.lineSpacing
        )

        let unpositionedLayout = StackUnpositionedLayout.compute(
            children: stackChildren, style: style, sizeRange: sizeRange, concurrent: config.isConcurrent
        )
        let positionedLayout = StackPositionedLayout.compute(
            unpositionedLayout, style: style, sizeRange: sizeRange
        )

        if style.direction == .vertical, let first = stackChildren.first, let last = stackChildren.last {
            self.style.ascender = first.style.ascender
            self.style.descender = last.style.descender
        }

        return ComputedLayout(element: self, size: positionedLayout.size, sublayouts: positionedLayout.sublayouts)
    }

    public var asciiArtString: String {
        LayoutContainerAsciiArt.string(children: children, parentName: asciiArtName, direction: direction)
    }
}
