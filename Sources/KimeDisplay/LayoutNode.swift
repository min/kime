import KimeLayout

/// A node whose children are managed automatically. Build a fresh layout from stored nodes in `body`.
open class LayoutNode: Node, HasLayoutBody {
    nonisolated public override init() {
        super.init()
        managesSubnodes = true
    }

    /// Override to describe the layout. Measurement can run off the main actor.
    @LayoutBuilder nonisolated open var body: LayoutBody {
        WrapperLayout(elements: [])
    }

    nonisolated open override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }

    nonisolated open override var implementsLayoutMethod: Bool {
        true
    }
}
