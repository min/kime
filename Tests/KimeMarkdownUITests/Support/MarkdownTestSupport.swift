import Foundation
import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeText
import Synchronization
import UIKit

// Terse builders for hand-made documents (the parser is not available to these tests).

func doc(_ blocks: MarkdownBlock...) -> MarkdownDocument {
    MarkdownDocument(blocks: blocks)
}

func id(_ value: UInt64) -> MarkdownBlockID {
    MarkdownBlockID(value)
}

func text(_ string: String) -> MarkdownInline {
    .text(string)
}

func paragraph(_ identifier: UInt64, _ string: String) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .paragraph([.text(string)]))
}

func paragraph(_ identifier: UInt64, inlines: [MarkdownInline]) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .paragraph(inlines))
}

func heading(_ identifier: UInt64, level: Int, _ string: String) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .heading(level: level, content: [.text(string)]))
}

func code(_ identifier: UInt64, _ code: String, language: String = "") -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .codeBlock(MarkdownCodeBlock(info: language, code: code)))
}

func quote(_ identifier: UInt64, _ blocks: MarkdownBlock...) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .blockQuote(blocks))
}

func item(_ identifier: UInt64, task: MarkdownListItem.Task? = nil, _ blocks: MarkdownBlock...) -> MarkdownListItem {
    MarkdownListItem(id: id(identifier), task: task, blocks: blocks)
}

func list(
    _ identifier: UInt64,
    ordered: Bool = false,
    start: Int = 1,
    tight: Bool = true,
    _ items: MarkdownListItem...
) -> MarkdownBlock {
    MarkdownBlock(
        id: id(identifier),
        content: .list(MarkdownList(isOrdered: ordered, start: start, isTight: tight, items: items))
    )
}

func table(
    _ identifier: UInt64,
    alignments: [MarkdownTable.Alignment?]? = nil,
    header: [String],
    rows: [[String]]
) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .table(MarkdownTable(
        alignments: alignments ?? header.map { _ in nil },
        header: header.map { MarkdownTable.Cell([.text($0)]) },
        rows: rows.map { $0.map { MarkdownTable.Cell([.text($0)]) } }
    )))
}

func rule(_ identifier: UInt64) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .thematicBreak)
}

func math(_ identifier: UInt64, _ latex: String) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .mathBlock(latex))
}

func details(_ identifier: UInt64, summary: String, open: Bool = false, _ blocks: MarkdownBlock...) -> MarkdownBlock {
    MarkdownBlock(
        id: id(identifier),
        content: .details(MarkdownDetails(summary: [.text(summary)], blocks: blocks, isOpen: open))
    )
}

func html(_ identifier: UInt64, _ source: String) -> MarkdownBlock {
    MarkdownBlock(id: id(identifier), content: .html(source))
}

func image(_ identifier: UInt64, source: String, alt: String) -> MarkdownBlock {
    MarkdownBlock(
        id: id(identifier),
        content: .paragraph([.image(MarkdownImage(source: source, alternative: [.text(alt)]))])
    )
}

/// `count` paragraphs with identifiers 1...count.
func paragraphs(_ count: Int) -> MarkdownDocument {
    MarkdownDocument(blocks: (1...count).map { paragraph(
        UInt64($0),
        "Paragraph \($0) with some words to wrap across a line or two."
    ) })
}

// MARK: Layout

/// Measures `node` at `width` and gives it the measured size.
@discardableResult func layOut(_ node: Node, width: CGFloat) -> CGSize {
    let size = node.measure(sizeRange: SizeRange(
        min: CGSize(width: width, height: 0),
        max: CGSize(width: width, height: .greatestFiniteMagnitude)
    )).size
    node.bounds = CGRect(origin: .zero, size: size)
    return size
}

/// The frame of `target` in `root`'s coordinates after laying `root` out at `width`, found by walking
/// the computed layouts (no layout pass or main thread needed).
func frame(of target: Node, in root: Node, width: CGFloat) -> CGRect? {
    let layout = root.measure(sizeRange: SizeRange(
        min: CGSize(width: width, height: 0),
        max: CGSize(width: width, height: .greatestFiniteMagnitude)
    ))
    return frame(of: target, in: layout, origin: .zero)
}

private func frame(of target: Node, in layout: ComputedLayout, origin: CGPoint) -> CGRect? {
    for sublayout in layout.sublayouts {
        let position = sublayout.position ?? .zero
        let rect = CGRect(origin: CGPoint(x: origin.x + position.x, y: origin.y + position.y), size: sublayout.size)
        guard let node = sublayout.element as? Node else { continue }
        if node === target {
            return rect
        }
        let inner = node.measure(sizeRange: SizeRange(min: sublayout.size, max: sublayout.size))
        if let found = frame(of: target, in: inner, origin: rect.origin) {
            return found
        }
    }
    return nil
}

/// Every node in `node`'s subtree (managed subnodes only appear after a layout pass).
@MainActor func allNodes(_ node: Node) -> [Node] {
    [node] + node.subnodes.flatMap { allNodes($0) }
}

/// The attributed string of a block's (first) text node.
func attributedText(_ node: MarkdownBlockNode) -> NSAttributedString {
    node.textSegments.first { $0.role == .content }?.target.text.attributedString ?? NSAttributedString()
}

func attribute<T>(_ key: NSAttributedString.Key, in string: NSAttributedString, of substring: String) -> T? {
    let range = (string.string as NSString).range(of: substring)
    guard range.location != NSNotFound else { return nil }
    return string.attribute(key, at: range.location, effectiveRange: nil) as? T
}

func font(in string: NSAttributedString, of substring: String) -> UIFont? {
    attribute(.font, in: string, of: substring)
}

// MARK: Fakes

/// A highlighter that marks every occurrence of the given words, and records the threads it ran on.
final class WordHighlighter: CodeHighlighter {
    let words: [String: CodeTokenKind]
    let calls = Mutex<[(language: String?, isMainThread: Bool)]>([])

    init(words: [String: CodeTokenKind] = ["let": .keyword, "func": .keyword, "\"hi\"": .string]) {
        self.words = words
    }

    func tokens(code: String, language: String?) -> [CodeToken]? {
        calls.withLock { $0.append((language, Thread.isMainThread)) }
        guard language == "swift" else { return nil }
        let string = code as NSString
        var tokens: [CodeToken] = []
        for (word, kind) in words {
            var searchRange = NSRange(location: 0, length: string.length)
            while true {
                let found = string.range(of: word, options: [], range: searchRange)
                guard found.location != NSNotFound else { break }
                tokens.append(CodeToken(kind: kind, range: found.location..<(found.location + found.length)))
                searchRange = NSRange(location: NSMaxRange(found), length: string.length - NSMaxRange(found))
            }
        }
        return tokens.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

/// Serves a solid-colour image of `size` for every request and counts requests.
final class FakeImageLoader: ImageLoader {
    let size: CGSize
    let requests = Mutex<[URL]>([])

    init(size: CGSize = CGSize(width: 200, height: 100)) {
        self.size = size
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        requests.withLock { $0.append(request.url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            context.fill(CGRect(x: size.width / 4, y: size.height / 4, width: size.width / 2, height: size.height / 2))
        }
        return ImageResponse(image: image, source: .network)
    }
}

/// Renders math as a box whose width grows with the source, with a fixed depth.
final class BoxMathRenderer: MarkdownMathRenderer {
    let calls = Mutex<Int>(0)

    func image(
        latex: String,
        isDisplay: Bool,
        fontSize: CGFloat,
        color: UIColor,
        scale: CGFloat
    ) async -> MarkdownMathImage? {
        calls.withLock { $0 += 1 }
        let size = CGSize(width: CGFloat(latex.count) * fontSize * 0.5, height: fontSize * (isDisplay ? 2 : 1.2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setStroke()
            context.cgContext.setLineWidth(1)
            context.cgContext.stroke(CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5))
            context.cgContext.move(to: CGPoint(x: 0, y: size.height * 0.75))
            context.cgContext.addLine(to: CGPoint(x: size.width, y: size.height * 0.75))
            context.cgContext.strokePath()
        }
        return MarkdownMathImage(image: image, descent: size.height * 0.25)
    }
}
