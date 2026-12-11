import CoreGraphics
import KimeCore
import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import KimeText
import Synchronization
import UIKit

/// Fenced or indented code block: highlighted monospaced chunks with optional header and Copy button.
final class MarkdownCodeBlockNode: MarkdownBlockNode {
    struct Highlight: Sendable {
        var code = ""
        var language: String?
        var tokens: [CodeToken] = []
        var complete: CompleteTokens?
        var chunks = MarkdownCodeChunks()
        var generation = 0
        var shownCompleteUpTo = 0
        var headerStyle: ResolvedMarkdownStyle?
    }

    struct CompleteTokens: Sendable {
        var code: String
        var tokens: [CodeToken]
        var generation: Int
    }

    struct Work: Sendable, Equatable {
        var highlightedLength = 0
        var incrementalHighlights = 0
        var fullHighlightFallbacks = 0
        var headerUpdates = 0
    }

    nonisolated static let synchronousHighlightLength = 4000

    nonisolated let codeLines: MarkdownCodeLinesNode
    nonisolated let scrollNode: MarkdownHorizontalScrollNode
    nonisolated let languageNode: MarkdownTextNode
    nonisolated let copyButton = ButtonNode()
    nonisolated let headerBackground = Node()
    nonisolated let highlight = Mutex(Highlight())
    nonisolated let work = Mutex(Work())
    @MainActor private var copyResetTask: Task<Void, Never>?

    nonisolated var codeNode: MarkdownTextNode {
        codeLines.chunks[0]
    }

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        codeLines = MarkdownCodeLinesNode(environment: environment)
        scrollNode = MarkdownHorizontalScrollNode(content: codeLines)
        languageNode = MarkdownTextNode(environment: environment)
        super.init(
            block: block, kind: .code, environment: environment, context: context,
            keepsSubtreeViewsDuringStreaming: false
        )
        copyButton.onTap { [weak self] _ in self?.copyCode() }
        copyButton.hitTestSlop = UIEdgeInsets(top: -8, left: -8, bottom: -8, right: -8)
        clipsToBounds = true
        languageNode.style.flexGrow = 1
        languageNode.style.flexShrink = 1
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .codeBlock(let codeBlock) = block.content else { return }
        let resolved = environment.resolvedStyle
        let style = resolved.style.codeBlock
        let code = Self.displayedCode(codeBlock.code)
        let language = codeBlock.language
        let highlighter = environment.highlighter
        let isStreaming = MarkdownStreamingUpdate.isActive

        let old = highlight.withLock { $0 }
        let isContinuation = previous != nil && old.language == language
        let prefix = isContinuation ? Self.commonPrefixLength(old.code, code) : 0
        let chunks = MarkdownCodeChunks(
            code: code, linesPerChunk: MarkdownCodeLinesNode.linesPerChunk,
            previous: isContinuation ? old.chunks : nil, unchangedPrefix: prefix
        )

        var incremental: MarkdownCodeChunks.Highlighted?
        let complete = isContinuation ? old.complete : nil
        if isStreaming, let complete, let highlighter,
           code.utf16.count - (chunks.starts.dropLast().last ?? 0) <= Self.synchronousHighlightLength {
            let completePrefix = complete.code == old.code ? prefix : Self.commonPrefixLength(complete.code, code)
            incremental = chunks.incrementalTokens(
                code: code, language: language, highlighter: highlighter,
                previousTokens: complete.tokens, previousLength: complete.code.utf16.count,
                unchangedPrefix: completePrefix
            )
        }
        let needsHeaderUpdate = !isContinuation || old.headerStyle !== resolved
        let syncOffMain = incremental == nil && highlighter != nil && !code.isEmpty && !MainThread.isCurrent

        backgroundColor = style.backgroundColor
        cornerRadius = style.cornerRadius
        headerBackground.backgroundColor = style.headerBackgroundColor
        scrollNode.contentInsets = style.padding

        let tokens: [CodeToken]
        let isCompleteNow: Bool
        let unchanged: (MarkdownCodeChunks, Int)?
        let countFallback = isStreaming && complete != nil && chunks.count >= 3
        if syncOffMain, let highlighter {
            tokens = highlighter.tokens(code: code, language: language) ?? []
            isCompleteNow = true
            unchanged = nil
            work.withLock {
                if countFallback {
                    $0.fullHighlightFallbacks += 1
                }
                $0.highlightedLength += code.utf16.count
            }
        } else if let incremental {
            tokens = incremental.tokens
            isCompleteNow = true
            unchanged = isContinuation ? (
                old.chunks,
                min(prefix, min(old.shownCompleteUpTo, incremental.unchangedBefore))
            ) : nil
            work.withLock {
                $0.highlightedLength += incremental.highlightedLength
                $0.incrementalHighlights += 1
            }
        } else {
            tokens = isContinuation ? Self.prefixTokens(old.tokens, before: prefix) : []
            isCompleteNow = false
            unchanged = isContinuation ? (old.chunks, prefix) : nil
            if countFallback {
                work.withLock { $0.fullHighlightFallbacks += 1 }
            }
        }

        let current = highlight.withLock { state -> Highlight in
            state.generation += 1
            state.code = code
            state.language = language
            state.tokens = tokens
            state
                .complete = isCompleteNow ? CompleteTokens(code: code, tokens: tokens, generation: state.generation) :
                (isContinuation ? state.complete : nil)
            state.shownCompleteUpTo = isCompleteNow ? code.utf16.count : (isContinuation ? min(
                state.shownCompleteUpTo,
                prefix
            ) : 0)
            state.chunks = chunks
            state.headerStyle = resolved
            return state
        }

        showChunks(current, unchanged: unchanged, resolved: resolved)
        if needsHeaderUpdate {
            work.withLock { $0.headerUpdates += 1 }
            updateHeader(language: language, resolved: resolved)
        }
        guard !isCompleteNow, let highlighter, !code.isEmpty else { return }
        let generation = current.generation
        environment.run { [weak self] in
            let tokens = highlighter.tokens(code: code, language: language) ?? []
            self?.applyTokens(tokens, code: code, generation: generation)
        }
    }

    @discardableResult nonisolated private func showChunks(
        _ state: Highlight,
        unchanged: (chunks: MarkdownCodeChunks, before: Int)?,
        resolved: ResolvedMarkdownStyle
    ) -> Bool {
        let prefix = resolved.style.codeBlock.showsHeader ? nil : Self.spokenLanguage(state.language)
        return codeLines.update(
            chunkCount: state.chunks.count, resolved: resolved, accessibility: (state.code, prefix)
        ) { index in
            let range = state.chunks.range(index)
            guard !(unchanged
                .map { index < $0.chunks.count && $0.chunks.range(index) == range && range.upperBound < $0.before } ??
                false) else {
                return nil
            }
            return Self.text(
                code: Self.substring(state.code, range), tokens: Self.tokens(state.tokens, in: range),
                resolved: resolved, environment: environment
            )
        }
    }

    nonisolated private func applyTokens(_ tokens: [CodeToken], code highlighted: String, generation: Int) {
        work.withLock { $0.highlightedLength += highlighted.utf16.count }
        applyLock.withLock { _ in
            let current = highlight.withLock { state -> Highlight? in
                if state.complete.map({ $0.generation < generation }) ?? true {
                    state.complete = CompleteTokens(code: highlighted, tokens: tokens, generation: generation)
                }
                guard state.generation == generation else { return nil }
                state.tokens = tokens
                state.shownCompleteUpTo = highlighted.utf16.count
                return state
            }
            guard let current else { return }
            _ = showChunks(current, unchanged: nil, resolved: environment.resolvedStyle)
        }
    }

    nonisolated private static func prefixTokens(_ tokens: [CodeToken], before offset: Int) -> [CodeToken] {
        guard offset > 0, !tokens.isEmpty else { return [] }
        let split = tokens.partitionPoint { $0.range.upperBound > offset }
        return split > 0 ? Array(tokens[..<split]) : []
    }

    nonisolated static func substring(_ code: String, _ range: Range<Int>) -> String {
        let utf16 = code.utf16
        let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound)
        return String(code[lower..<utf16.index(lower, offsetBy: range.count)])
    }

    nonisolated static func tokens(_ tokens: [CodeToken], in range: Range<Int>) -> [CodeToken] {
        var index = tokens.partitionPoint { $0.range.upperBound > range.lowerBound }
        var result: [CodeToken] = []
        while index < tokens.count, tokens[index].range.lowerBound < range.upperBound {
            let token = tokens[index]
            let lower = max(token.range.lowerBound, range.lowerBound) - range.lowerBound
            let upper = min(token.range.upperBound, range.upperBound) - range.lowerBound
            if upper > lower {
                result.append(CodeToken(kind: token.kind, range: lower..<upper))
            }
            index += 1
        }
        return result
    }

    nonisolated private func updateHeader(language: String?, resolved: ResolvedMarkdownStyle) {
        let style = resolved.style.codeBlock
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        builder.append(
            text: language ?? "",
            format: InlineFormat(baseFont: resolved.codeHeader, color: style.headerColor)
        )
        languageNode.set(text: builder.finish(paragraph: ParagraphOptions(isRightToLeft: environment.isRightToLeft)))
        languageNode.updateAccessibility { $0.label = Self.spokenLanguage(language) }
        setCopyButton(copied: false, resolved: resolved)
        let copyLabel = "\(style.copyTitle) code"
        copyButton.performOnMainIfLoaded { [weak copyButton] in copyButton?.accessibilityLabel = copyLabel }
    }

    nonisolated private func setCopyButton(copied: Bool, resolved: ResolvedMarkdownStyle) {
        let codeStyle = resolved.style.codeBlock
        copyButton.set(
            title: copied ? codeStyle.copiedTitle : codeStyle.copyTitle, font: resolved.codeHeader,
            color: copied ? .secondaryLabel : resolved.style.link.color, state: .normal
        )
    }

    nonisolated var showsCopyButton: Bool {
        #if os(tvOS)
            environment.onCopyCode != nil
        #else
            true
        #endif
    }

    nonisolated static func spokenLanguage(_ language: String?) -> String {
        if let language, !language.isEmpty {
            "Code block, \(language)"
        } else {
            "Code block"
        }
    }

    nonisolated static func displayedCode(_ code: String) -> String {
        code.hasSuffix("\n") ? String(code.dropLast()) : code
    }

    nonisolated static func commonPrefixLength(_ lhs: String, _ rhs: String) -> Int {
        zip(lhs.utf16, rhs.utf16).prefix { $0 == $1 }.count
    }

    nonisolated static func text(
        code: String,
        tokens: [CodeToken],
        resolved: ResolvedMarkdownStyle,
        environment: MarkdownEnvironment
    ) -> MarkdownText {
        let style = resolved.style
        let string = NSMutableAttributedString(string: code, attributes: [
            .font: resolved.code, .foregroundColor: style.codeBlock.color,
        ])
        let length = string.length
        for token in tokens {
            guard let color = style.codeTheme[token.kind] else { continue }
            let lower = min(max(token.range.lowerBound, 0), length)
            let upper = min(max(token.range.upperBound, lower), length)
            if upper > lower {
                string.addAttribute(
                    .foregroundColor,
                    value: color,
                    range: NSRange(location: lower, length: upper - lower)
                )
            }
        }
        if length > 0 {
            string.addAttribute(
                .paragraphStyle,
                value: resolved.codeParagraphStyle,
                range: NSRange(location: 0, length: length)
            )
        }
        return MarkdownText(attributedText: AttributedText(attributedString: string))
    }

    @MainActor func copyCode() {
        let (code, language) = highlight.withLock { ($0.code, $0.language) }
        #if !os(tvOS)
            if environment.copiesToPasteboard.load(ordering: .relaxed) {
                UIPasteboard.general.string = code
            }
        #endif
        environment.onCopyCode?(code, language)
        setCopyButton(copied: true, resolved: environment.resolvedStyle)
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled else { return }
            setCopyButton(copied: false, resolved: environment.resolvedStyle)
        }
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let style = highlight.withLock { $0.headerStyle }?.style.codeBlock ?? environment.style.codeBlock
        let body: any LayoutElement = style.wrapsLines
            ? InsetLayout(insets: LayoutInsets(style.padding), child: codeLines) : scrollNode
        guard style.showsHeader else { return InsetLayout(insets: .zero, child: body) }
        let headerChildren: [any LayoutElement] = showsCopyButton ? [languageNode, copyButton] : [languageNode]
        let insets = LayoutInsets(top: 6, left: style.padding.left, bottom: 6, right: style.padding.right)
        let header = BackgroundLayout(
            child: InsetLayout(
                insets: insets,
                child: StackLayout(direction: .horizontal, spacing: 8, alignItems: .center, children: headerChildren)
            ),
            background: headerBackground
        )
        return MarkdownColumnLayout(children: [header, body])
    }

    nonisolated override var containerNodes: [Node] {
        [scrollNode, codeLines]
    }

    nonisolated override var needsOwnView: Bool {
        true
    }

    nonisolated override var backedChildren: [Node] {
        [headerBackground, languageNode, scrollNode]
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        let chunks = codeLines.chunks
        let code = chunks.enumerated().map { index, chunk in
            MarkdownTextSegment(node: chunk, role: .content, separator: index == chunks.count - 1 ? .none : .newline)
        }
        guard highlight.withLock({ $0.headerStyle })?.style.codeBlock.showsHeader ?? true else { return code }
        return [MarkdownTextSegment(node: languageNode, role: .codeHeader, separator: .newline)] + code
    }
}

/// Stacks 16-line `MarkdownTextNode` chunks so streaming code blocks only rebuild the tail chunk.
final class MarkdownCodeLinesNode: Node, MarkdownBackedNode {
    private struct State: Sendable {
        var chunks: [MarkdownTextNode]
        var accessibilityLabel: String?
        var lineSpacing: CGFloat = 0
        var linePitch: CGFloat?
    }

    private struct PitchKey: Hashable {
        var fontName: String
        var pointSize: CGFloat
        var lineSpacing: CGFloat
    }

    nonisolated private static let pitches = BoundedCache<PitchKey, CGFloat>(limit: 128)
    nonisolated static let linesPerChunk = 16

    nonisolated let environment: MarkdownEnvironment
    nonisolated private let state: Mutex<State>

    nonisolated init(environment: MarkdownEnvironment) {
        self.environment = environment
        state = Mutex(State(chunks: [MarkdownTextNode(environment: environment, isAlwaysLeftToRight: true)]))
        super.init()
        managesSubnodes = true
    }

    nonisolated var chunks: [MarkdownTextNode] {
        state.withLock { $0.chunks }
    }

    nonisolated var backedChildren: [Node] {
        chunks
    }

    @discardableResult nonisolated func update(
        chunkCount: Int,
        resolved: ResolvedMarkdownStyle,
        accessibility: (label: String, prefix: String?),
        text: (Int) -> MarkdownText?
    ) -> Bool {
        let codeStyle = resolved.style.codeBlock
        let count = max(chunkCount, 1)
        let pitch = codeStyle.wrapsLines ? nil : Self.linePitch(font: resolved.code, lineSpacing: codeStyle.lineSpacing)
        var created = false
        let (chunks, spacingChanged) = state.withLock { state -> ([MarkdownTextNode], Bool) in
            let spacingChanged = state.lineSpacing != codeStyle.lineSpacing || state.linePitch != pitch
            state.lineSpacing = codeStyle.lineSpacing
            state.linePitch = pitch
            if state.chunks.count > count {
                state.chunks.removeLast(state.chunks.count - count)
            }
            while state.chunks.count < count {
                state.chunks.append(MarkdownTextNode(environment: environment, isAlwaysLeftToRight: true))
                created = true
            }
            return (state.chunks, spacingChanged)
        }
        var changed = created || spacingChanged
        let mode: NSLineBreakMode = codeStyle.wrapsLines ? .byCharWrapping : .byWordWrapping
        for (index, chunk) in chunks.enumerated() {
            if chunk.truncationMode != mode {
                chunk.truncationMode = mode
            }
            if let text = text(index), chunk.set(text: text) {
                changed = true
            }
        }
        updateAccessibility(chunks: chunks, label: accessibility.label, prefix: accessibility.prefix)
        if changed {
            invalidateLayout()
        }
        return changed
    }

    nonisolated private func updateAccessibility(chunks: [MarkdownTextNode], label: String, prefix: String?) {
        let isSingle = chunks.count == 1
        for (index, chunk) in chunks.enumerated() {
            chunk.updateAccessibility {
                $0.isHidden = !isSingle
                $0.prefix = isSingle && index == 0 ? prefix : nil
            }
        }
        let spoken: String? = isSingle ? nil : (prefix.map { $0.isEmpty ? label : "\($0), \(label)" } ?? label)
        let changed = state.withLock { state -> Bool in
            guard state.accessibilityLabel != spoken else { return false }
            state.accessibilityLabel = spoken
            return true
        }
        guard changed else { return }
        performOnMainIfLoaded { [weak self] in
            guard let self else { return }
            let current = state.withLock { $0.accessibilityLabel }
            isAccessibilityElement = current != nil
            accessibilityLabel = current
            accessibilityTraits = current != nil ? .staticText : []
        }
    }

    nonisolated static func linePitch(font: UIFont, lineSpacing: CGFloat) -> CGFloat? {
        pitches.optionalValue(for: PitchKey(
            fontName: font.fontName,
            pointSize: font.pointSize,
            lineSpacing: lineSpacing
        )) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = lineSpacing
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
            let size = CGSize(width: 10000, height: 100_000)
            func height(_ lines: Int) -> CGFloat? {
                let s = NSAttributedString(
                    string: Array(repeating: "x", count: lines).joined(separator: "\n"),
                    attributes: attrs
                )
                return TextLayout(containerSize: size, text: AttributedText(attributedString: s))?.textBoundingRect.maxY
            }
            guard let one = height(1), let many = height(101) else { return nil }
            return (many - one) / 100
        }
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let (chunks, lineSpacing, pitch) = state.withLock { ($0.chunks, $0.lineSpacing, $0.linePitch) }
        return MarkdownCodeLinesLayout(
            chunks,
            linesPerChunk: Self.linesPerChunk,
            linePitch: pitch,
            lineSpacing: lineSpacing
        )
    }
}

final class MarkdownCodeLinesLayout: MarkdownLayout {
    let core = LayoutContainerCore()
    let linesPerChunk: Int
    let linePitch: CGFloat?
    let lineSpacing: CGFloat

    init(_ children: [any LayoutElement], linesPerChunk: Int, linePitch: CGFloat?, lineSpacing: CGFloat) {
        self.linesPerChunk = linesPerChunk
        self.linePitch = linePitch
        self.lineSpacing = lineSpacing
        self.children = children
    }

    func computeLayout(sizeRange: SizeRange, size: ElementSize, parentSize: CGSize) -> ComputedLayout {
        let width = sizeRange.max.width
        let isBounded = width.isFinite && width < .greatestFiniteMagnitude
        let childMax = CGSize(width: width, height: .greatestFiniteMagnitude)
        let childRange = SizeRange(uncheckedMin: CGSize(width: isBounded ? width : 0, height: 0), max: childMax)
        var sublayouts: [ComputedLayout] = []
        sublayouts.reserveCapacity(children.count)
        var y: CGFloat = 0
        var maxWidth: CGFloat = 0
        var previousHeight: CGFloat?
        for child in children {
            var sublayout = child.measure(sizeRange: childRange, parentSize: childMax)
            if let previousHeight {
                let stacked = previousHeight + lineSpacing
                y += linePitch.map { max(CGFloat(linesPerChunk) * $0, stacked - 1) } ?? stacked
            }
            sublayout.position = CGPoint(x: 0, y: y)
            previousHeight = sublayout.size.height
            maxWidth = max(maxWidth, sublayout.size.width)
            sublayouts.append(sublayout)
        }
        let computed = sizeRange.clamp(size: CGSize(
            width: isBounded ? width : maxWidth,
            height: y + (previousHeight ?? 0)
        ))
        return ComputedLayout(element: self, size: computed, sublayouts: sublayouts)
    }
}

/// UTF-16 chunk boundaries and incremental syntax highlighting restart logic for code blocks.
struct MarkdownCodeChunks: Sendable, Equatable {
    struct Highlighted: Sendable {
        var tokens: [CodeToken]
        var highlightedLength: Int
        var unchangedBefore: Int
    }

    var starts: [Int] = [0]
    var length = 0

    nonisolated init() {}

    nonisolated init(code: String, linesPerChunk: Int, previous: MarkdownCodeChunks? = nil, unchangedPrefix: Int = 0) {
        let utf16 = code.utf16
        length = utf16.count
        var starts = [0]
        var scanFrom = 0
        if let previous {
            let kept = previous.starts.prefix { $0 < unchangedPrefix && $0 <= length }
            starts = Array(kept.isEmpty ? [0] : kept)
            scanFrom = starts.last ?? 0
        }
        var linesInChunk = 0
        var index = utf16.index(utf16.startIndex, offsetBy: scanFrom)
        var offset = scanFrom
        while index != utf16.endIndex {
            if utf16[index] == 0x0A {
                linesInChunk += 1
                if linesInChunk == linesPerChunk {
                    starts.append(offset + 1)
                    linesInChunk = 0
                }
            }
            offset += 1
            index = utf16.index(after: index)
        }
        if starts.count > 1, starts.last == length {
            starts.removeLast()
        }
        self.starts = starts
    }

    nonisolated var count: Int {
        starts.count
    }

    nonisolated func range(_ index: Int) -> Range<Int> {
        let lower = starts[index]
        let upper = index + 1 < starts.count ? starts[index + 1] - 1 : length
        return lower..<max(upper, lower)
    }

    nonisolated func incrementalTokens(
        code: String,
        language: String?,
        highlighter: any CodeHighlighter,
        previousTokens: [CodeToken],
        previousLength: Int,
        unchangedPrefix: Int
    ) -> Highlighted? {
        guard starts.count >= 3 else { return nil }
        let restart = starts[starts.count - 2]
        var checkedEnd = starts[starts.count - 1] - 1
        let utf16 = code.utf16
        if previousLength < checkedEnd, previousLength <= unchangedPrefix {
            var index = utf16.index(utf16.startIndex, offsetBy: previousLength)
            var offset = previousLength
            while offset > restart {
                let before = utf16.index(before: index)
                guard utf16[before] != 0x0A else { break }
                index = before
                offset -= 1
            }
            checkedEnd = offset - 1
            guard checkedEnd > restart else { return nil }
        }
        guard checkedEnd <= unchangedPrefix else { return nil }
        let splitIndex = previousTokens.partitionPoint { $0.range.upperBound > restart }
        guard splitIndex == previousTokens.count || previousTokens[splitIndex].range.lowerBound >= restart else { return nil }
        let suffix = String(code[utf16.index(utf16.startIndex, offsetBy: restart)...])
        guard let suffixTokens = highlighter.tokens(code: suffix, language: language) else { return nil }
        let shifted = suffixTokens.map {
            CodeToken(kind: $0.kind, range: ($0.range.lowerBound + restart)..<($0.range.upperBound + restart))
        }
        let overlapEnd = previousTokens[splitIndex...].prefix { $0.range.upperBound <= checkedEnd }.endIndex
        guard shifted.prefix(while: { $0.range.upperBound <= checkedEnd })
            .elementsEqual(previousTokens[splitIndex..<overlapEnd]) else { return nil }
        return Highlighted(
            tokens: Array(previousTokens[..<splitIndex]) + shifted,
            highlightedLength: utf16.count - restart,
            unchangedBefore: restart
        )
    }
}

extension LayoutInsets {
    init(_ insets: UIEdgeInsets) {
        self.init(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
    }
}
