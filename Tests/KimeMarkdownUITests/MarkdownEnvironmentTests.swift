import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeText
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// Traits and restyling, right-to-left layout, accessibility, links and the text-segment hook.
@Suite struct MarkdownEnvironmentTests {
    @Test func resolvesImagesBeforeCheckingPolicy() {
        let environment = MarkdownEnvironment(baseURL: URL(fileURLWithPath: "/documents/"))
        #expect(environment.imageURL(destination: "cat.png") == nil)
        #expect(environment.imageURL(destination: "file:///documents/cat.png") == nil)
        #expect(environment.imageURL(destination: "http://example.org/cat.png") == nil)
        #expect(environment.imageURL(destination: "https://example.org/cat.png") != nil)
        environment.baseURL = URL(string: "https://example.org/docs/")
        environment.imagePolicy = .httpsHosts(["EXAMPLE.ORG"])
        #expect(environment.imageURL(destination: "../cat.png")?.host == "example.org")
        #expect(environment.imageURL(destination: "//other.example.org/cat.png") == nil)
        environment.imagePolicy = .disabled
        #expect(environment.imageURL(destination: "cat.png") == nil)
        #expect(environment.url(destination: "cat.png") != nil)
        environment.imagePolicy = .schemes(["sample"])
        #expect(environment.imageURL(destination: "sample://cat") != nil)
    }

    @Test @MainActor func blockedImagesNeverReachBlockOrInlineLoaders() throws {
        let environment = MarkdownEnvironment(imagePolicy: .disabled, imageLoader: FakeImageLoader())
        let source = "https://example.org/cat.png"
        let node = MarkdownNode(document: doc(image(1, source: source, alt: "Cat")), environment: environment)
        let block = try #require(node.blockNodes.first as? MarkdownImageBlockNode)
        #expect(block.imageNode.url == nil)
        let url = try #require(URL(string: source))
        environment.loadInlineImage(url: url) { Issue.record("Unexpected image callback") }
        #expect(environment.shared.withLock { $0.inlineImageWaiters.isEmpty && $0.tasks.isEmpty })
        node.imagePolicy = .https
        let allowed = try #require(node.blockNodes.first as? MarkdownImageBlockNode)
        #expect(allowed.imageNode.url == url)
    }

    func traits(
        category: UIContentSizeCategory = .large,
        style: UIUserInterfaceStyle = .light,
        rtl: Bool = false
    ) -> TraitCollection {
        var traits = TraitCollection()
        traits.preferredContentSizeCategory = TraitCollection.ContentSizeCategory(rawValue: category.rawValue)
        traits.userInterfaceStyle = style == .dark ? .dark : .light
        traits.layoutDirection = rtl ? .rightToLeft : .leftToRight
        traits.displayScale = 3
        return traits
    }

    // new: a larger Dynamic Type size rebuilds every block with bigger fonts and a taller layout
    @Test func contentSizeChangeRestyles() throws {
        let node = MarkdownNode(document: doc(
            heading(1, level: 1, "Title"),
            paragraph(2, "Body text that wraps over a few lines at this width.")
        ))
        node.traitCollection = traits(category: .large)
        let before = layOut(node, width: 300)
        let bodyBefore = try #require(font(in: attributedText(node.blockNodes[1]), of: "Body"))
        let nodesBefore = node.blockNodes
        node.traitCollection = traits(category: .accessibilityExtraLarge)
        let after = layOut(node, width: 300)
        let bodyAfter = try #require(font(in: attributedText(node.blockNodes[1]), of: "Body"))
        #expect(bodyAfter.pointSize > bodyBefore.pointSize * 1.5)
        #expect(after.height > before.height * 1.5)
        #expect(zip(nodesBefore, node.blockNodes).allSatisfy { $0 === $1 })
    }

    // new: dark mode restyles: colours resolve dark and SF Symbol bitmaps are redrawn
    @Test func darkModeRestyles() throws {
        let node = MarkdownNode(document: doc(list(1, item(2, task: .checked, paragraph(3, "done")))))
        node.traitCollection = traits(style: .light)
        let listNode = try #require(node.blockNodes[0] as? MarkdownListBlockNode)
        let lightMarker = try #require(listNode.canvasNode?.rows.first?.markerText)
        node.traitCollection = traits(style: .dark)
        #expect(node.environment.traits.userInterfaceStyle == .dark)
        let darkMarker = try #require(listNode.canvasNode?.rows.first?.markerText)
        #expect(darkMarker != lightMarker)
    }

    // new: right-to-left puts list markers and the quote bar on the right, text naturally aligned
    @Test func rightToLeft() throws {
        let node = MarkdownNode(document: doc(
            list(1, item(2, paragraph(3, "שלום"))),
            quote(4, paragraph(5, "ציטוט"))
        ))
        node.traitCollection = traits(rtl: true)
        layOut(node, width: 300)
        let listNode = try #require(node.blockNodes[0] as? MarkdownListBlockNode)
        let quoteNode = try #require(node.blockNodes[1] as? MarkdownQuoteBlockNode)
        let canvas = try #require(listNode.canvasNode)
        let drawn = try #require(canvas.drawnRows.first)
        let marker = drawn.markerFrame
        let content = drawn.contentFrame
        #expect(marker.maxX == 300)
        #expect(content.maxX <= marker.minX)
        let bar = try #require(frame(of: quoteNode.bar, in: node, width: 300))
        #expect(bar.maxX == 300)
        let paragraphStyle = try #require(canvas.rows.first?.content.attributedText.attributedString).attribute(
            .paragraphStyle,
            at: 0,
            effectiveRange: nil
        ) as? NSParagraphStyle
        #expect(paragraphStyle?.alignment == .right)
        #expect(paragraphStyle?.baseWritingDirection == .natural)
    }

    // new: headings are headers to VoiceOver; links are reachable as link traits and custom actions
    @Test @MainActor func headingAndLinkAccessibility() throws {
        let node = MarkdownNode(document: doc(
            heading(1, level: 2, "Section"),
            paragraph(
                2,
                inlines: [
                    text("Read "),
                    .link(MarkdownLink(destination: "https://kime.dev", content: [text("the docs")])),
                    text("."),
                ]
            )
        ))
        let heading = try #require(node.blockNodes[0] as? MarkdownTextBlockNode)
        let paragraph = try #require(node.blockNodes[1] as? MarkdownTextBlockNode)
        #expect(heading.textNode.defaultAccessibilityTraits.contains(.header))
        #expect(heading.textNode.defaultAccessibilityLabel == "Section")
        #expect(paragraph.textNode.defaultAccessibilityTraits.contains(.link))
        #expect(paragraph.textNode.links.map(\.label) == ["the docs"])
        _ = paragraph.textNode.view
        let window = makeTestWindow()
        node.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        window.addSubview(node.view)
        node.layoutIfNeeded()
        #expect(paragraph.textNode.accessibilityCustomActions?.map(\.name) == ["the docs"])
        node.view.removeFromSuperview()
    }

    // new: link taps go to `onLinkTap`; relative destinations resolve against the base URL
    @Test @MainActor func linkTaps() {
        let opened = Mutex<[URL]>([])
        let node = MarkdownNode(document: doc(paragraph(1, "x")))
        node.baseURL = URL(string: "https://example.com/a/")
        node.onLinkTap = { url in opened.withLock { $0.append(url) } }
        node.environment.activate(url: node.environment.url(destination: "../b.md")!)
        #expect(opened.withLock { $0 }.map(\.absoluteString) == ["https://example.com/b.md"])
        #expect(node.environment.url(destination: "has space.md")?
            .absoluteString == "https://example.com/a/has%20space.md")
    }

    // new: the text-segment hook lists text nodes in reading order with separators
    @Test func textSegments() {
        let node = MarkdownNode(document: doc(
            heading(1, level: 1, "Title"),
            list(2, item(3, paragraph(4, "one")), item(5, paragraph(6, "two"))),
            table(7, header: ["A", "B"], rows: [["1", "2"]]),
            code(8, "x = 1", language: "py")
        ))
        let segments = node.textSegments
        let rendered = segments.map { segment -> String in
            let text = segment.target.text.attributedString.string
            let separator = switch segment.separator {
            case .none: ""
            case .newline: "\n"
            case .paragraph: "\n\n"
            case .tab: "\t"
            }
            return text + separator
        }.joined()
        #expect(rendered == "Title\n\n•\tone\n•\ttwo\n\nA\tB\n1\t2\n\npy\nx = 1")
        #expect(segments.count(where: { $0.role == .listMarker }) == 2)
        #expect(segments.count(where: { $0.role == .codeHeader }) == 1)
    }

    // new: a style change rebuilds in place
    @Test func styleChange() {
        let node = MarkdownNode(document: doc(paragraph(1, "hello")))
        let first = node.blockNodes[0]
        var style = MarkdownStyle.default
        style.body.color = .systemPink
        node.markdownStyle = style
        #expect(node.blockNodes[0] === first)
        let color: UIColor? = attribute(.foregroundColor, in: attributedText(first), of: "hello")
        #expect(color == .systemPink)
    }
}
