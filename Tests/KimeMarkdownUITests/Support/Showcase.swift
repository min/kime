import Foundation
import KimeMarkdown

/// A document with every element the renderer draws, for the showcase snapshots.
enum Showcase {
    static func document() -> MarkdownDocument {
        var next: UInt64 = 0
        func nextID() -> MarkdownBlockID {
            next += 1
            return MarkdownBlockID(next)
        }
        func block(_ content: MarkdownBlock.Content) -> MarkdownBlock {
            MarkdownBlock(id: nextID(), content: content)
        }
        func para(_ inlines: MarkdownInline...) -> MarkdownBlock {
            block(.paragraph(inlines))
        }
        func listItem(_ task: MarkdownListItem.Task? = nil, _ blocks: MarkdownBlock...) -> MarkdownListItem {
            MarkdownListItem(id: nextID(), task: task, blocks: blocks)
        }
        func cell(_ inlines: MarkdownInline...) -> MarkdownTable.Cell {
            MarkdownTable.Cell(inlines)
        }

        return MarkdownDocument(blocks: [
            block(.heading(level: 1, content: [.text("Kime Markdown")])),
            para(
                .text("Text can be "), .emphasis([.text("emphasised")]), .text(", "), .strong([.text("strong")]),
                .text(", "), .strong([.emphasis([.text("both")])]), .text(", "), .strikethrough([.text("struck")]),
                .text(", "), .span(.underline, [.text("underlined")]), .text(" or "), .span(
                    .highlight,
                    [.text("marked")]
                ),
                .text(". Inline "), .code("code()"), .text(" sits on a background; press "), .span(
                    .keyboard,
                    [.text("⌘K")]
                ),
                .text(". Water is H"), .span(.subscript, [.text("2")]), .text("O and e = mc"), .span(
                    .superscript,
                    [.text("2")]
                ),
                .text(". A "), .link(MarkdownLink(destination: "https://example.com", content: [.text("link")])),
                .text(", inline math "), .math("\\alpha + \\beta"), .text(", a soft"), .softBreak,
                .text("break and a hard"),
                .lineBreak, .text("break.")
            ),
            block(.heading(level: 2, content: [.text("Lists")])),
            block(.list(MarkdownList(isOrdered: false, start: 1, isTight: true, items: [
                listItem(nil, para(.text("A bullet item"))),
                listItem(
                    nil,
                    para(.text("Another, with a nested list that wraps across more than one line")),
                    block(.list(MarkdownList(isOrdered: false, start: 1, isTight: true, items: [
                        listItem(nil, para(.text("Second level"))),
                        listItem(
                            nil,
                            para(.text("Still second")),
                            block(.list(MarkdownList(isOrdered: false, start: 1, isTight: true, items: [
                                listItem(nil, para(.text("Third level"))),
                            ])))
                        ),
                    ])))
                ),
            ]))),
            block(.list(MarkdownList(isOrdered: true, start: 8, isTight: true, items: [
                listItem(nil, para(.text("Eighth"))),
                listItem(nil, para(.text("Ninth"))),
                listItem(nil, para(.text("Tenth: numbers align on the right"))),
            ]))),
            block(.list(MarkdownList(isOrdered: false, start: 1, isTight: true, items: [
                listItem(.checked, para(.text("Done task"))),
                listItem(.unchecked, para(.text("Open task"))),
            ]))),
            block(.list(MarkdownList(isOrdered: false, start: 1, isTight: false, items: [
                listItem(nil, para(.text("A loose list"))),
                listItem(nil, para(.text("has more space between items"))),
            ]))),
            block(.heading(level: 3, content: [.text("Quotes")])),
            block(.blockQuote([
                para(.text("A quotation, with a bar on the leading edge.")),
                block(.blockQuote([para(.text("And a nested one."))])),
            ])),
            block(.heading(level: 3, content: [.text("Code")])),
            block(.codeBlock(MarkdownCodeBlock(info: "swift", code: """
            func greet(name: String) -> String {
                let greeting = "hi"
                return greeting + ", " + name // a long line that scrolls sideways when it does not fit
            }
            """))),
            block(.codeBlock(MarkdownCodeBlock(info: "", code: "plain text without a language"))),
            block(.heading(level: 3, content: [.text("Table")])),
            block(.table(MarkdownTable(
                alignments: [.left, .center, .right],
                header: [cell(.text("Fruit")), cell(.text("Count")), cell(.text("Price"))],
                rows: [
                    [cell(.text("Apple")), cell(.text("3")), cell(.text("1.20"))],
                    [cell(.text("Banana, which has a longer name")), cell(.text("12")), cell(.code("0.50"))],
                    [cell(.text("Cherry")), cell(.text("100")), cell(.strong([.text("9.99")]))],
                ]
            ))),
            block(.thematicBreak),
            block(.heading(level: 3, content: [.text("Math, image, details")])),
            block(.mathBlock("\\int_0^1 x^2 \\, dx = \\frac{1}{3}")),
            block(.paragraph([.image(MarkdownImage(
                source: "https://example.com/picture.png",
                alternative: [.text("A picture")]
            ))])),
            block(.details(MarkdownDetails(
                summary: [.text("Closed details")],
                blocks: [para(.text("Hidden"))],
                isOpen: false
            ))),
            block(.details(MarkdownDetails(
                summary: [.text("Open details")],
                blocks: [para(.text("Shown body text."))],
                isOpen: true
            ))),
            block(.html("<div align=\"center\">raw HTML</div>")),
            block(.html("<!-- comments show nothing -->")),
            block(.heading(level: 4, content: [.text("Heading 4")])),
            block(.heading(level: 5, content: [.text("Heading 5")])),
            block(.heading(level: 6, content: [.text("Heading 6")])),
            para(.text("The end.")),
        ])
    }
}
