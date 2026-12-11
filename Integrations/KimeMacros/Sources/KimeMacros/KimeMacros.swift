@_exported import KimeDisplay
@_exported import KimeLayout

/// Derives a node’s layout from its children in a computed `body`.
///
/// ```swift
/// @NodeLayout
/// final class ProfileCellNode: CellNode {
///     let avatar = ImageNode()
///     let name = TextNode()
///
///     var body: LayoutBody {
///         Row(spacing: 8) {
///             avatar.frame(width: 40, height: 40)
///             name.flex(shrink: 1)
///         }
///         .padding(length: 12)
///     }
/// }
/// ```
///
/// The generated layout override evaluates the body with `@LayoutBuilder`. The macro
/// enables `managesSubnodes` after superclass initialization, so Kime installs
/// the children returned by the body. Declare a `body` property for a fixed arrangement
/// or `func body(_ size: SizeRange) -> LayoutBody` for an adaptive one.
///
/// Measurement can run on any thread. The body may read stored child nodes, immutable
/// `Sendable` values, and synchronized state. Access the loaded view in `didLoad()`.
@attached(member, names: named(layout(sizeRange:)), named(init), named(_nodeLayoutBody))
@attached(memberAttribute)
public macro NodeLayout() = #externalMacro(module: "KimeMacrosPlugin", type: "NodeLayoutMacro")

/// Implementation detail of `NodeLayout()` that enables subnode management in designated initializers.
@attached(body)
public macro _NodeLayoutManagesSubnodes() = #externalMacro(module: "KimeMacrosPlugin", type: "ManagesSubnodesMacro")
