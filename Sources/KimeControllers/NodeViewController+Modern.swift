import KimeDisplay
import KimeLayout

public extension NodeViewController where ManagedNode == Node {
    /// A controller whose root node is laid out by a `@LayoutBuilder` closure, with subnodes
    /// managed automatically: the subnodes named in the layout are added and removed as the layout
    /// changes.
    ///
    /// ```swift
    /// let title = TextNode(text: "Hello", font: .preferredFont(forTextStyle: .largeTitle))
    /// let button = ButtonNode(title: "Continue") { _ in proceed() }
    /// let controller = NodeViewController { _, range in
    ///     Column(spacing: 16) {
    ///         title
    ///         button
    ///     }
    ///     .padding(length: 24)
    ///     .centered()
    /// }
    /// ```
    ///
    /// The closure runs during layout, on any thread: capture nodes and immutable values, not
    /// main-actor state.
    convenience init(@LayoutBuilder layout: @escaping @Sendable (Node, SizeRange) -> any LayoutContainer) {
        let node = Node()
        node.managesSubnodes = true
        node.layoutProvider = layout
        self.init(node: node)
    }
}
