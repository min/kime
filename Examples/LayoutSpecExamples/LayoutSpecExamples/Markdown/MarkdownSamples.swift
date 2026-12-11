import Foundation

/// The Markdown the example screens show.
enum MarkdownSamples {
    /// A long document with every element the renderer knows.
    static let document = #"""
    # Kime Markdown

    A `MarkdownNode` shows this whole page. It is parsed once, laid out off the main thread, and drawn
    asynchronously like every other Kime node. Tap the **Style** menu to switch to a custom
    `MarkdownStyle`, or tap a [link](https://commonmark.org) to see the link handler.

    ## Inline formatting

    Text can be *emphasised*, **strong**, ***both***, ~~struck through~~ or `inline code`. Links come in
    three forms: [inline](https://spec.commonmark.org "CommonMark spec"), [relative](guide/markdown.html)
    (resolved against the node's `baseURL`) and bare autolinks such as https://swift.org or
    www.example.com. HTML elements: H<sub>2</sub>O, x<sup>2</sup>, <kbd>⌘</kbd> + <kbd>C</kbd>,
    <mark>highlighted</mark> and <u>underlined</u> text.<br>
    A `<br>` breaks the line, and so does a trailing backslash:\
    like this. An inline image ![badge](sample://badge) sits on the baseline.

    ## Lists

    1. Ordered lists count from their start number
    2. Items can hold several paragraphs

       This one does, and a nested list:

       - Bullets change with depth
         - second level
           - third level
    3. The marker column is as wide as the widest marker

    9) A list can start at nine (a new list: `)` instead of `.`)
    10) and keep its markers aligned
    11) at two digits

    ### Task list

    - [x] Parse CommonMark and GitHub extensions
    - [x] Stream replies without re-parsing everything
    - [ ] Typeset math (plug in a `MarkdownMathRenderer`)
    - [ ] Write the next feature

    ## Quotes

    > Design is not just what it looks like and feels like.
    > Design is how it works.
    >
    > > Quotes nest, and keep their bar on the leading edge.

    ## Code

    ```swift
    import Kime

    /// A node that shows a reply while it is generated.
    final class ReplyCellNode: CellNode {
        let markdownNode = MarkdownNode()

        func append(_ piece: String) {
            markdownNode.append(markdown: piece) // only changed blocks are rebuilt
        }
    }
    ```

    ```python
    from dataclasses import dataclass

    @dataclass(frozen=True)
    class Token:
        kind: str
        text: str

    def tokens(source: str) -> list[Token]:
        return [Token("word", w) for w in source.split() if w]  # one per word
    ```

    ```json
    { "name": "kime", "platforms": ["iOS", "tvOS"], "swift": 6.0, "dependencies": null }
    ```

    ```diff
    - let height = node.measure(width: 390)
    + let height = node.measure(sizeRange: range).size.height
    ```

        An indented code block has no language and no highlighting.

    ## Tables

    | Element | Rendering | Updates in place |
    | :--- | :---: | ---: |
    | Paragraph | `TextNode` | yes |
    | List | marker column + blocks | yes |
    | Code block | highlighted, scrolls | yes |
    | Table | grid of cells | yes |

    A wide table scrolls sideways once its columns cannot shrink any further:

    | Language | Paradigm | Typing | First appeared | Memory model | Concurrency |
    | --- | --- | --- | --- | --- | --- |
    | Swift | multi-paradigm | static, inferred | 2014 | ARC | actors, async/await |
    | Rust | multi-paradigm | static, inferred | 2015 | ownership | threads, async |
    | Kotlin | multi-paradigm | static, inferred | 2011 | GC | coroutines |

    ## Math

    Inline math such as $E = mc^2$ or $\sqrt{a^2 + b^2}$ shows its source until a renderer is set.
    Display math gets a line of its own:

    $$
    \int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}
    $$

    ## Images

    ![A landscape drawn by the sample image loader](sample://landscape "Generated landscape")

    [![A linked image opens its link](sample://sunset)](https://example.com/sunset)

    ## A custom block

    The block below is a ` ```chart ` code block. The screen's `blockNodeProvider` returns its own node
    for it, so it shows bars instead of code:

    ```chart
    Mon 3
    Tue 7
    Wed 5
    Thu 9
    Fri 6
    ```

    ## Details

    <details>
    <summary>Tap to expand</summary>

    The body of a `<details>` element is ordinary Markdown: **formatting**, lists and code.

    - It stays open across document updates.
    - `<details open>` starts expanded.
    </details>

    <details open>
    <summary>Open from the start</summary>

    Tap the summary to collapse it.
    </details>

    ---

    Raw HTML that Kime does not interpret, such as <span title="a span">a span</span>, shows as source by
    default (`style.html.display = .hidden` hides it).

    <div align="center">An HTML block</div>

    The end.
    """#

    /// The earlier messages of the chat screen: (from the user, Markdown).
    static let chatHistory: [(Bool, String)] = [
        (true, "What is a `MarkdownStream`?"),
        (false, """
        A `MarkdownStream` parses text that **arrives in pieces**. After every `append`, its `document` \
        equals a full parse of everything so far, but it only re-parses the last open block:

        - blocks that can no longer change keep their identifiers,
        - so a renderer rebuilds only what changed.
        """),
        (true, "Show me how to stream a reply into a list cell, with a table of the costs."),
    ]

    /// The reply that streams in on the chat screen.
    static let chatReply = #"""
    Here is the whole flow, from the network to the screen.

    ## 1. Keep one node for the reply

    The view controller owns the `MarkdownNode` of the reply being generated, and the cell for the last
    row hosts it. Every piece goes straight to the node:

    ```swift
    for try await piece in reply {
        replyNode.append(markdown: piece)
    }
    ```

    The node keeps a `MarkdownStream`, so each `append` costs time in proportion to the **open block**,
    not to the whole reply.

    ## 2. What gets rebuilt

    | Change | Work done |
    | :--- | :--- |
    | Text added to the last paragraph | that paragraph's text node |
    | A new list item | one new row in the list |
    | A closed block | nothing: same node, same layout |
    | A code block grows | new tokens for the new lines |

    ## 3. Keep the list at the bottom

    1. After a piece is appended, the cell measures itself again.
    2. The collection view moves the rows below it.
    3. If the reader has not scrolled up, scroll to the end.

    > Stop following the bottom as soon as the reader drags, and start again when they come back down.

    The cost of a piece is roughly $O(n)$ in the size $n$ of the open block, and

    $$
    \sum_{i=1}^{k} n_i \approx \text{size of the reply}
    $$

    when blocks close often.

    - [x] Parse incrementally
    - [x] Rebuild only changed blocks
    - [ ] Your turn: tap **Restart** to watch it again, or pick a speed in the menu.
    """#

    /// The highlighter and math screen.
    static let highlighting = #"""
    # Highlighters and math

    The node's `highlighter` is `LogHighlighter().fallingBack(to: BuiltInCodeHighlighter(aliases:))`:
    the custom one colours `log` blocks and returns `nil` for everything else, which the built-in
    highlighter then handles.

    ```log
    INFO  server started on :8080
    WARN  slow request: GET /feed took 812 ms
    INFO  request finished
    ERROR database connection lost
    INFO  retrying in 5 s
    ```

    `swiftui` is not a language the built-in highlighter knows; the alias maps it to Swift:

    ```swiftui
    struct ContentView: View {
        @State private var count = 0
        var body: some View {
            Button("Tapped \(count) times") { count += 1 }
        }
    }
    ```

    Languages the custom highlighter does not know fall back to the built-in one:

    ```ruby
    def greet(name) = puts "Hello, #{name}!"
    ```

    And an unknown language is shown as plain text, never guessed:

    ```brainfuck
    ++++++++[>++++[>++>+++>+++>+<<<<-]>+>+>->>+[<]<-]>>.
    ```

    ## Math

    The `ItalicMathRenderer` draws the LaTeX source in an italic serif font. It is not a typesetter;
    it shows where one plugs in. Inline: $a^2 + b^2 = c^2$, $\alpha \to \beta$ and
    $f(x) = \frac{1}{x}$ sit on the baseline of the text.

    Display math is centred:

    $$
    e^{i\pi} + 1 = 0
    $$

    $$
    \nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}
    $$

    Switch the renderer off in the menu to see the source shown in the code font instead.
    """#
}
