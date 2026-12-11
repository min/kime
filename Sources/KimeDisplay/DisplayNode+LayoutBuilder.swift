import KimeLayout

/// Describes a node’s layout with a computed body. Return `bodyContainer` from
/// `layout(sizeRange:)` and enable `managesSubnodes` to install its children.
///
/// The body inherits `@LayoutBuilder` from this protocol. Measurement can run off the
/// main actor, so the body may read stored child nodes and synchronized state.
public protocol HasLayoutBody: AnyObject, Sendable {
    /// The children and layout container to measure for this node.
    @LayoutBuilder nonisolated var body: LayoutBody { get }
}

public extension HasLayoutBody {
    /// The body converted to the layout container expected by `layout(sizeRange:)`.
    nonisolated var bodyContainer: any LayoutContainer {
        LayoutBuilder.container(body: body)
    }
}

public extension Node {
    /// Sets `layoutProvider` from a `@LayoutBuilder` closure, which receives the node and the
    /// constrained size and can run on any thread during measurement.
    ///
    ///     row.set { _, _ in
    ///         Row(spacing: 8) { for badge in badges { badge } }
    ///     }
    nonisolated func set(
        @LayoutBuilder layoutProvider: @escaping @Sendable (Node, SizeRange) -> any LayoutContainer
    ) {
        self.layoutProvider = layoutProvider
    }
}
