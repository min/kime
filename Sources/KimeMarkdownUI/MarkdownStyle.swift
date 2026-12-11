import KimeMarkdown
import UIKit

/// Visual styling (fonts, colours, spacing, metrics) for a Markdown document.
public struct MarkdownStyle: Sendable, Equatable {
    public struct TextStyle: Sendable, Equatable {
        public var font: MarkdownFont
        public var color: UIColor
        public var lineSpacing: CGFloat

        public init(font: MarkdownFont, color: UIColor, lineSpacing: CGFloat = 0) {
            self.font = font
            self.color = color
            self.lineSpacing = lineSpacing
        }
    }

    public struct HeadingStyle: Sendable, Equatable {
        public var text: TextStyle
        public var spacingBefore: CGFloat
        public var spacingAfter: CGFloat
        public var showsDivider: Bool

        public init(text: TextStyle, spacingBefore: CGFloat, spacingAfter: CGFloat, showsDivider: Bool = false) {
            self.text = text
            self.spacingBefore = spacingBefore
            self.spacingAfter = spacingAfter
            self.showsDivider = showsDivider
        }
    }

    public struct LinkStyle: Sendable, Equatable {
        public var color: UIColor
        public var isUnderlined: Bool

        public init(color: UIColor, isUnderlined: Bool) {
            self.color = color
            self.isUnderlined = isUnderlined
        }
    }

    public struct InlineCodeStyle: Sendable, Equatable {
        public var font: MarkdownFont
        public var scalesWithText: Bool
        public var relativeSize: CGFloat
        public var color: UIColor
        public var backgroundColor: UIColor
        public var cornerRadius: CGFloat

        public init(
            font: MarkdownFont,
            scalesWithText: Bool = true,
            relativeSize: CGFloat = 0.88,
            color: UIColor,
            backgroundColor: UIColor,
            cornerRadius: CGFloat
        ) {
            self.font = font
            self.scalesWithText = scalesWithText
            self.relativeSize = relativeSize
            self.color = color
            self.backgroundColor = backgroundColor
            self.cornerRadius = cornerRadius
        }
    }

    public struct SpanStyle: Sendable, Equatable {
        public var scriptScale: CGFloat
        public var superscriptOffset: CGFloat
        public var subscriptOffset: CGFloat
        public var keyboardFont: MarkdownFont
        public var keyboardColor: UIColor
        public var keyboardBackgroundColor: UIColor
        public var keyboardBorderColor: UIColor
        public var highlightColor: UIColor
        public var strikethroughColor: UIColor?

        public init(
            scriptScale: CGFloat,
            superscriptOffset: CGFloat,
            subscriptOffset: CGFloat,
            keyboardFont: MarkdownFont,
            keyboardColor: UIColor,
            keyboardBackgroundColor: UIColor,
            keyboardBorderColor: UIColor,
            highlightColor: UIColor,
            strikethroughColor: UIColor? = nil
        ) {
            self.scriptScale = scriptScale
            self.superscriptOffset = superscriptOffset
            self.subscriptOffset = subscriptOffset
            self.keyboardFont = keyboardFont
            self.keyboardColor = keyboardColor
            self.keyboardBackgroundColor = keyboardBackgroundColor
            self.keyboardBorderColor = keyboardBorderColor
            self.highlightColor = highlightColor
            self.strikethroughColor = strikethroughColor
        }
    }

    public struct CodeBlockStyle: Sendable, Equatable {
        public var font: MarkdownFont
        public var color: UIColor
        public var backgroundColor: UIColor
        public var cornerRadius: CGFloat
        public var padding: UIEdgeInsets
        public var wrapsLines: Bool
        public var showsHeader: Bool
        public var headerFont: MarkdownFont
        public var headerColor: UIColor
        public var headerBackgroundColor: UIColor
        public var copyTitle: String
        public var copiedTitle: String
        public var lineSpacing: CGFloat

        public init(
            font: MarkdownFont,
            color: UIColor,
            backgroundColor: UIColor,
            cornerRadius: CGFloat,
            padding: UIEdgeInsets,
            wrapsLines: Bool = false,
            showsHeader: Bool = true,
            headerFont: MarkdownFont,
            headerColor: UIColor,
            headerBackgroundColor: UIColor,
            copyTitle: String = "Copy",
            copiedTitle: String = "Copied",
            lineSpacing: CGFloat = 2
        ) {
            self.font = font
            self.color = color
            self.backgroundColor = backgroundColor
            self.cornerRadius = cornerRadius
            self.padding = padding
            self.wrapsLines = wrapsLines
            self.showsHeader = showsHeader
            self.headerFont = headerFont
            self.headerColor = headerColor
            self.headerBackgroundColor = headerBackgroundColor
            self.copyTitle = copyTitle
            self.copiedTitle = copiedTitle
            self.lineSpacing = lineSpacing
        }
    }

    public struct BlockQuoteStyle: Sendable, Equatable {
        public var barColor: UIColor
        public var barWidth: CGFloat
        public var spacing: CGFloat
        public var textColor: UIColor?

        public init(barColor: UIColor, barWidth: CGFloat, spacing: CGFloat, textColor: UIColor?) {
            self.barColor = barColor
            self.barWidth = barWidth
            self.spacing = spacing
            self.textColor = textColor
        }
    }

    public struct ListStyle: Sendable, Equatable {
        public var bullets: [String]
        public var markerColor: UIColor
        public var markerSpacing: CGFloat
        public var minimumMarkerWidth: CGFloat
        public var tightItemSpacing: CGFloat
        public var looseItemSpacing: CGFloat
        public var checkedColor: UIColor
        public var uncheckedColor: UIColor
        public var checkedSymbol: String
        public var uncheckedSymbol: String
        public var strikesThroughCheckedItems: Bool

        public init(
            bullets: [String],
            markerColor: UIColor,
            markerSpacing: CGFloat,
            minimumMarkerWidth: CGFloat,
            tightItemSpacing: CGFloat,
            looseItemSpacing: CGFloat,
            checkedColor: UIColor,
            uncheckedColor: UIColor,
            checkedSymbol: String = "checkmark.square.fill",
            uncheckedSymbol: String = "square",
            strikesThroughCheckedItems: Bool = false
        ) {
            self.bullets = bullets
            self.markerColor = markerColor
            self.markerSpacing = markerSpacing
            self.minimumMarkerWidth = minimumMarkerWidth
            self.tightItemSpacing = tightItemSpacing
            self.looseItemSpacing = looseItemSpacing
            self.checkedColor = checkedColor
            self.uncheckedColor = uncheckedColor
            self.checkedSymbol = checkedSymbol
            self.uncheckedSymbol = uncheckedSymbol
            self.strikesThroughCheckedItems = strikesThroughCheckedItems
        }

        public func bullet(depth: Int) -> String {
            bullets.isEmpty ? "•" : bullets[min(depth, bullets.count - 1)]
        }
    }

    public struct TableStyle: Sendable, Equatable {
        public var headerFont: MarkdownFont
        public var headerColor: UIColor
        public var headerBackgroundColor: UIColor
        public var backgroundColor: UIColor
        public var stripeColor: UIColor?
        public var borderColor: UIColor?
        public var borderWidth: CGFloat
        public var cornerRadius: CGFloat
        public var cellPadding: UIEdgeInsets
        public var maximumColumnWidth: CGFloat
        public var minimumColumnWidth: CGFloat

        public init(
            headerFont: MarkdownFont,
            headerColor: UIColor,
            headerBackgroundColor: UIColor,
            backgroundColor: UIColor,
            stripeColor: UIColor?,
            borderColor: UIColor?,
            borderWidth: CGFloat,
            cornerRadius: CGFloat,
            cellPadding: UIEdgeInsets,
            maximumColumnWidth: CGFloat,
            minimumColumnWidth: CGFloat
        ) {
            self.headerFont = headerFont
            self.headerColor = headerColor
            self.headerBackgroundColor = headerBackgroundColor
            self.backgroundColor = backgroundColor
            self.stripeColor = stripeColor
            self.borderColor = borderColor
            self.borderWidth = borderWidth
            self.cornerRadius = cornerRadius
            self.cellPadding = cellPadding
            self.maximumColumnWidth = maximumColumnWidth
            self.minimumColumnWidth = minimumColumnWidth
        }
    }

    public struct ThematicBreakStyle: Sendable, Equatable {
        public var color: UIColor
        public var thickness: CGFloat
        public var verticalPadding: CGFloat

        public init(color: UIColor, thickness: CGFloat, verticalPadding: CGFloat) {
            self.color = color
            self.thickness = thickness
            self.verticalPadding = verticalPadding
        }
    }

    public struct ImageStyle: Sendable, Equatable {
        public var cornerRadius: CGFloat
        public var placeholderHeight: CGFloat
        public var placeholderColor: UIColor
        public var scalesUpToFillWidth: Bool
        public var inlineMaximumLineHeights: CGFloat

        public init(
            cornerRadius: CGFloat,
            placeholderHeight: CGFloat,
            placeholderColor: UIColor,
            scalesUpToFillWidth: Bool = false,
            inlineMaximumLineHeights: CGFloat = 1.6
        ) {
            self.cornerRadius = cornerRadius
            self.placeholderHeight = placeholderHeight
            self.placeholderColor = placeholderColor
            self.scalesUpToFillWidth = scalesUpToFillWidth
            self.inlineMaximumLineHeights = inlineMaximumLineHeights
        }
    }

    public struct MathStyle: Sendable, Equatable {
        public var displayScale: CGFloat
        public var color: UIColor?
        public var sourceFont: MarkdownFont
        public var sourceColor: UIColor

        public init(displayScale: CGFloat, color: UIColor?, sourceFont: MarkdownFont, sourceColor: UIColor) {
            self.displayScale = displayScale
            self.color = color
            self.sourceFont = sourceFont
            self.sourceColor = sourceColor
        }
    }

    public struct DetailsStyle: Sendable, Equatable {
        public var summary: TextStyle
        public var disclosureColor: UIColor
        public var indent: CGFloat

        public init(summary: TextStyle, disclosureColor: UIColor, indent: CGFloat) {
            self.summary = summary
            self.disclosureColor = disclosureColor
            self.indent = indent
        }
    }

    public enum HTMLDisplay: Sendable, Equatable { case source, hidden }

    public struct HTMLStyle: Sendable, Equatable {
        public var display: HTMLDisplay
        public var font: MarkdownFont
        public var color: UIColor

        public init(display: HTMLDisplay, font: MarkdownFont, color: UIColor) {
            self.display = display
            self.font = font
            self.color = color
        }
    }

    // swiftformat:sort:begin
    public var blockQuote: BlockQuoteStyle
    public var blockSpacing: CGFloat
    public var body: TextStyle
    public var codeBlock: CodeBlockStyle
    public var codeTheme: MarkdownCodeTheme
    public var details: DetailsStyle
    public var headings: [HeadingStyle]
    public var html: HTMLStyle
    public var image: ImageStyle
    public var inlineCode: InlineCodeStyle
    public var link: LinkStyle
    public var list: ListStyle
    public var math: MathStyle
    public var spans: SpanStyle
    public var table: TableStyle
    public var thematicBreak: ThematicBreakStyle
    // swiftformat:sort:end

    public init(
        body: TextStyle,
        headings: [HeadingStyle],
        blockSpacing: CGFloat,
        link: LinkStyle,
        inlineCode: InlineCodeStyle,
        spans: SpanStyle,
        codeBlock: CodeBlockStyle,
        codeTheme: MarkdownCodeTheme,
        blockQuote: BlockQuoteStyle,
        list: ListStyle,
        table: TableStyle,
        thematicBreak: ThematicBreakStyle,
        image: ImageStyle,
        math: MathStyle,
        details: DetailsStyle,
        html: HTMLStyle
    ) {
        precondition(headings.count == 6, "MarkdownStyle needs six heading styles")
        self.body = body
        self.headings = headings
        self.blockSpacing = blockSpacing
        self.link = link
        self.inlineCode = inlineCode
        self.spans = spans
        self.codeBlock = codeBlock
        self.codeTheme = codeTheme
        self.blockQuote = blockQuote
        self.list = list
        self.table = table
        self.thematicBreak = thematicBreak
        self.image = image
        self.math = math
        self.details = details
        self.html = html
    }

    public func heading(level: Int) -> HeadingStyle {
        headings[min(max(level, 1), 6) - 1]
    }

    public static let `default`: MarkdownStyle = {
        func heading(
            _ size: CGFloat, _ weight: UIFont.Weight, _ style: UIFont.TextStyle,
            before: CGFloat, after: CGFloat, divider: Bool = false, color: UIColor = .label
        ) -> HeadingStyle {
            let font = MarkdownFont.system(size: size, weight: weight, relativeTo: style)
            return HeadingStyle(
                text: TextStyle(font: font, color: color, lineSpacing: 2),
                spacingBefore: before, spacingAfter: after, showsDivider: divider
            )
        }
        let mono14 = MarkdownFont.monospaced(size: 14, relativeTo: .body)
        let mono15 = MarkdownFont.monospaced(size: 15, relativeTo: .body)
        return MarkdownStyle(
            body: TextStyle(font: .system(size: 17, relativeTo: .body), color: .label, lineSpacing: 3),
            headings: [
                heading(28, .bold, .title1, before: 24, after: 12, divider: true),
                heading(23, .bold, .title2, before: 22, after: 10, divider: true),
                heading(20, .semibold, .title3, before: 20, after: 8),
                heading(18, .semibold, .headline, before: 18, after: 6),
                heading(17, .semibold, .headline, before: 16, after: 6),
                heading(15, .semibold, .subheadline, before: 16, after: 6, color: .secondaryLabel),
            ],
            blockSpacing: 12,
            link: LinkStyle(color: .link, isUnderlined: false),
            inlineCode: InlineCodeStyle(
                font: mono15,
                color: .label,
                backgroundColor: .markdownTertiaryFill,
                cornerRadius: 4
            ),
            spans: SpanStyle(
                scriptScale: 0.72, superscriptOffset: 0.36, subscriptOffset: 0.18, keyboardFont: mono14,
                keyboardColor: .label, keyboardBackgroundColor: .markdownSecondaryBackground,
                keyboardBorderColor: .separator, highlightColor: UIColor.systemYellow.withAlphaComponent(0.35)
            ),
            codeBlock: CodeBlockStyle(
                font: mono14, color: .label, backgroundColor: .markdownSecondaryBackground, cornerRadius: 10,
                padding: UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14),
                headerFont: .system(size: 13, weight: .medium, relativeTo: .footnote),
                headerColor: .secondaryLabel, headerBackgroundColor: .markdownTertiaryFill
            ),
            codeTheme: .default,
            blockQuote: BlockQuoteStyle(barColor: .markdownGray3, barWidth: 4, spacing: 12, textColor: .secondaryLabel),
            list: ListStyle(
                bullets: ["•", "◦", "▪︎"], markerColor: .secondaryLabel, markerSpacing: 8, minimumMarkerWidth: 18,
                tightItemSpacing: 4, looseItemSpacing: 12, checkedColor: .systemBlue, uncheckedColor: .secondaryLabel
            ),
            table: TableStyle(
                headerFont: .system(size: 15, weight: .semibold, relativeTo: .subheadline), headerColor: .label,
                headerBackgroundColor: .markdownSecondaryBackground, backgroundColor: .markdownBackground,
                stripeColor: UIColor.markdownSecondaryBackground.withAlphaComponent(0.5), borderColor: .separator,
                borderWidth: 1, cornerRadius: 8, cellPadding: UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10),
                maximumColumnWidth: 280, minimumColumnWidth: 72
            ),
            thematicBreak: ThematicBreakStyle(color: .separator, thickness: 1, verticalPadding: 6),
            image: ImageStyle(cornerRadius: 8, placeholderHeight: 180, placeholderColor: .markdownSecondaryFill),
            math: MathStyle(displayScale: 1.15, color: nil, sourceFont: mono15, sourceColor: .secondaryLabel),
            details: DetailsStyle(
                summary: TextStyle(font: .system(size: 17, weight: .semibold, relativeTo: .body), color: .label),
                disclosureColor: .secondaryLabel, indent: 20
            ),
            html: HTMLStyle(display: .source, font: mono14, color: .secondaryLabel)
        )
    }()
}

/// Syntax highlighting colours by `CodeTokenKind`.
public struct MarkdownCodeTheme: Sendable, Equatable {
    public var colors: [CodeTokenKind: UIColor]

    public init(colors: [CodeTokenKind: UIColor]) {
        self.colors = colors
    }

    public subscript(kind: CodeTokenKind) -> UIColor? {
        get { colors[kind] }
        set { colors[kind] = newValue }
    }

    public static let `default` = MarkdownCodeTheme(colors: [
        .keyword: .dynamic(light: 0xAD3DA4, dark: 0xFF7AB2),
        .string: .dynamic(light: 0xD12F1B, dark: 0xFF8170),
        .number: .dynamic(light: 0x272AD8, dark: 0xD9C97C),
        .comment: .dynamic(light: 0x707F8C, dark: 0x7F8C98),
        .type: .dynamic(light: 0x3E8087, dark: 0x6BDFFF),
        .function: .dynamic(light: 0x316E74, dark: 0x67B7A4),
        .property: .dynamic(light: 0x4B21B0, dark: 0xA167E6),
        .variable: .dynamic(light: 0x0F68A0, dark: 0x4EB0CC),
        .constant: .dynamic(light: 0xAD3DA4, dark: 0xFF7AB2),
        .attribute: .dynamic(light: 0x815F03, dark: 0xCC9768),
        .tag: .dynamic(light: 0x1C00CF, dark: 0x5DD8FF),
        .operator: .dynamic(light: 0x3C3C43, dark: 0xD0D0D8),
        .punctuation: .dynamic(light: 0x5C5C66, dark: 0xA0A0AA),
        .inserted: .dynamic(light: 0x1A7F37, dark: 0x56D364),
        .deleted: .dynamic(light: 0xCF222E, dark: 0xF85149),
    ])
}

extension UIColor {
    static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
        let lightColor = UIColor(rgb: light)
        let darkColor = UIColor(rgb: dark)
        return UIColor { $0.userInterfaceStyle == .dark ? darkColor : lightColor }
    }

    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }

    #if os(tvOS)
        static let markdownBackground = UIColor.dynamic(light: 0xFFFFFF, dark: 0x000000)
        static let markdownSecondaryBackground = UIColor.dynamic(light: 0xF2F2F7, dark: 0x1C1C1E)
        static let markdownSecondaryFill = UIColor.dynamic(light: 0xE9E9EB, dark: 0x3A3A3C)
        static let markdownTertiaryFill = UIColor.dynamic(light: 0xEFEFF0, dark: 0x2C2C2E)
        static let markdownGray3 = UIColor.dynamic(light: 0xC7C7CC, dark: 0x48484A)
    #else
        static let markdownBackground = UIColor.systemBackground
        static let markdownSecondaryBackground = UIColor.secondarySystemBackground
        static let markdownSecondaryFill = UIColor.secondarySystemFill
        static let markdownTertiaryFill = UIColor.tertiarySystemFill
        static let markdownGray3 = UIColor.systemGray3
    #endif
}
