@testable import KimeMacrosImplementation
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let macros: [String: MacroSpec] = [
    "NodeLayout": MacroSpec(type: NodeLayoutMacro.self),
    "_NodeLayoutManagesSubnodes": MacroSpec(type: ManagesSubnodesMacro.self),
]

private func expect(
    _ source: String,
    expands expanded: String,
    diagnostics: [DiagnosticSpec] = [],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    assertMacroExpansion(
        source,
        expandedSource: expanded,
        diagnostics: diagnostics,
        macroSpecs: macros,
        indentationWidth: .spaces(4)
    ) { failure in
        Issue.record(Comment(rawValue: failure.message), sourceLocation: sourceLocation)
    }
}

@Suite struct NodeLayoutExpansionTests {
    /// The QuickLayout spelling: `var body` (main-actor isolated), no initialiser.
    @Test func isolatedBodyWithoutInit() {
        expect(
            """
            @NodeLayout
            final class Cell: CellNode {
                let title = TextNode()
                var body: LayoutBody {
                    Row { title }
                }
            }
            """,
            expands: """
            final class Cell: CellNode {
                let title = TextNode()
                @LayoutBuilder
                var body: LayoutBody {
                    Row { title }
                }

                @LayoutBuilder
                nonisolated private func _nodeLayoutBody(_ sizeRange: SizeRange) -> LayoutBody {
                    Row {
                        title
                    }
                }

                nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
                    LayoutBuilder.container(body: _nodeLayoutBody(sizeRange))
                }

                nonisolated override init() {
                    super.init()
                    self.managesSubnodes = true
                }
            }
            """
        )
    }

    /// A `nonisolated` body is called directly; `@LayoutBuilder` is not added twice; an explicit
    /// initialiser gets the flag after `super.init`.
    @Test func nonisolatedBodyWithInit() {
        expect(
            """
            @NodeLayout
            public final class Cell: CellNode {
                let title: TextNode
                @LayoutBuilder nonisolated var body: LayoutBody {
                    title
                }
                nonisolated init(text: String) {
                    title = TextNode(text: text)
                    super.init()
                    selectionStyle = .none
                }
            }
            """,
            expands: """
            public final class Cell: CellNode {
                let title: TextNode
                @LayoutBuilder nonisolated var body: LayoutBody {
                    title
                }
                nonisolated init(text: String) {
                    title = TextNode(text: text)
                    super.init()
                    self.managesSubnodes = true
                    selectionStyle = .none
                }

                public nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
                    LayoutBuilder.container(body: body)
                }
            }
            """
        )
    }

    /// `func body(_:)` reads the constrained size; an implicit `super.init()` is spelled out;
    /// a convenience initialiser is left alone.
    @Test func sizeDependentBody() {
        expect(
            """
            @NodeLayout
            open class Header: Node {
                let title = TextNode()
                nonisolated func body(_ range: SizeRange) -> LayoutBody {
                    if range.max.width > 600 { Row { title } } else { Column { title } }
                }
                nonisolated init(flag: Bool) {
                    print(flag)
                }
                convenience init() {
                    self.init(flag: true)
                }
            }
            """,
            expands: """
            open class Header: Node {
                let title = TextNode()
                @LayoutBuilder
                nonisolated func body(_ range: SizeRange) -> LayoutBody {
                    if range.max.width > 600 { Row { title } } else { Column { title } }
                }
                nonisolated init(flag: Bool) {
                    print(flag)
                    super.init()
                    self.managesSubnodes = true
                }
                convenience init() {
                    self.init(flag: true)
                }

                open nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
                    LayoutBuilder.container(body: body(sizeRange))
                }
            }
            """
        )
    }

    /// An isolated `func body(size:)` is copied with its parameter name.
    @Test func isolatedFunctionBody() {
        expect(
            """
            @NodeLayout
            final class Row: CellNode {
                let a = TextNode()
                func body(size: SizeRange) -> LayoutBody {
                    a.flex(grow: size.max.width > 100 ? 1 : 0)
                }
                nonisolated override init() {
                    try? super.init()
                }
            }
            """,
            expands: """
            final class Row: CellNode {
                let a = TextNode()
                @LayoutBuilder
                func body(size: SizeRange) -> LayoutBody {
                    a.flex(grow: size.max.width > 100 ? 1 : 0)
                }
                nonisolated override init() {
                    try? super.init()
                    self.managesSubnodes = true
                }

                @LayoutBuilder
                nonisolated private func _nodeLayoutBody(_ size: SizeRange) -> LayoutBody {
                    a.flex(grow: size.max.width > 100 ? 1 : 0)
                }

                nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
                    LayoutBuilder.container(body: _nodeLayoutBody(sizeRange))
                }
            }
            """
        )
    }

    @Test func diagnostics() {
        expect(
            """
            @NodeLayout
            struct NotANode {
                var body: LayoutBody { EmptyLayout() }
            }
            """,
            expands: """
            struct NotANode {
                var body: LayoutBody { EmptyLayout() }
            }
            """,
            diagnostics: [DiagnosticSpec(message: KimeMacroDiagnostic.notAClass.message, line: 1, column: 1)]
        )
        expect(
            """
            @NodeLayout
            final class NoBody: Node {
            }
            """,
            expands: """
            final class NoBody: Node {
            }
            """,
            diagnostics: [DiagnosticSpec(message: KimeMacroDiagnostic.noBody.message, line: 1, column: 1)]
        )
        expect(
            """
            @NodeLayout
            final class Both: Node {
                var body: LayoutBody { EmptyLayout() }
                nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? { nil }
            }
            """,
            expands: """
            final class Both: Node {
                @LayoutBuilder
                var body: LayoutBody { EmptyLayout() }
                nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? { nil }
            }
            """,
            diagnostics: [DiagnosticSpec(
                message: KimeMacroDiagnostic.ownLayout.message,
                line: 4,
                column: 5
            )]
        )
    }
}
