import Kime
import UIKit

extension MarkdownStyle {
    /// The document screen's custom style: start from `.default` and change what you need. Fonts are
    /// `MarkdownFont`s, which follow Dynamic Type; colours may be dynamic (light and dark).
    static let reading: MarkdownStyle = {
        let ink = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.93, green: 0.89, blue: 0.82, alpha: 1)
                : UIColor(red: 0.23, green: 0.18, blue: 0.13, alpha: 1)
        }
        let accent = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.96, green: 0.62, blue: 0.35, alpha: 1)
                : UIColor(red: 0.72, green: 0.33, blue: 0.08, alpha: 1)
        }
        let paper = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.2, green: 0.17, blue: 0.14, alpha: 1)
                : UIColor(red: 0.96, green: 0.92, blue: 0.85, alpha: 1)
        }

        var style = MarkdownStyle.default
        style.body = MarkdownStyle.TextStyle(
            font: .system(size: 18, design: .serif, relativeTo: .body),
            color: ink,
            lineSpacing: 6
        )
        let headingSizes: [CGFloat] = [32, 26, 22, 19, 18, 16]
        for (level, size) in headingSizes.enumerated() {
            style.headings[level].text.font = .system(size: size, weight: .bold, design: .serif, relativeTo: .title2)
            style.headings[level].text.color = level < 2 ? accent : ink
            style.headings[level].showsDivider = false
        }
        style.blockSpacing = 14
        style.link = MarkdownStyle.LinkStyle(color: accent, isUnderlined: true)
        style.inlineCode.backgroundColor = paper
        style.inlineCode.color = accent
        style.blockQuote = MarkdownStyle.BlockQuoteStyle(barColor: accent, barWidth: 3, spacing: 14, textColor: ink)
        style.codeBlock.backgroundColor = paper
        style.codeBlock.headerBackgroundColor = paper
        style.codeBlock.cornerRadius = 4
        style.codeBlock.wrapsLines = true
        style.codeTheme[.keyword] = .systemPink
        style.codeTheme[.string] = .systemGreen
        style.codeTheme[.comment] = .systemGray
        style.list.bullets = ["–", "·"]
        style.list.markerColor = accent
        style.list.checkedColor = accent
        style.list.strikesThroughCheckedItems = true
        style.table.headerBackgroundColor = paper
        style.table.stripeColor = nil
        style.table.borderColor = accent.withAlphaComponent(0.4)
        style.thematicBreak.color = accent
        style.details.disclosureColor = accent
        style.html.display = .hidden
        return style
    }()
}
