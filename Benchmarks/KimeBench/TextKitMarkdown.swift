import Foundation
import UIKit

/// The reference rows' rendering path: Foundation's `AttributedString(markdown:)`, turned into an
/// `NSAttributedString` that TextKit can lay out and draw.
///
/// Foundation records blocks as `presentationIntent`s and puts no line breaks between them, and it sets
/// no fonts. A plain conversion would lay the whole document out as one paragraph in 12 pt Helvetica,
/// which is much less work than what the Markdown node does. So this adds a line break where the block
/// changes and picks a font per run (body, bold, headings, monospaced code). It still knows no tables
/// (their cells run together), no list markers, no code highlighting, no math and no HTML elements.
enum TextKitMarkdown {
    private static let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
    private static let body = UIFont.systemFont(ofSize: 17)
    private static let bold = UIFont.boldSystemFont(ofSize: 17)
    private static let code = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular)

    /// Parses `source` and builds the attributed string.
    static func attributedString(_ source: String) -> NSAttributedString {
        let parsed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        let out = NSMutableAttributedString()
        var previous: PresentationIntent?
        for run in parsed.runs {
            let intent = run.presentationIntent
            if out.length > 0, intent != previous {
                out.append(NSAttributedString(string: "\n"))
            }
            previous = intent
            let text = String(parsed[run.range].characters)
            out.append(NSAttributedString(
                string: text,
                attributes: [.font: font(intent: intent, inline: run.inlinePresentationIntent)]
            ))
        }
        return out
    }

    private static func font(intent: PresentationIntent?, inline: InlinePresentationIntent?) -> UIFont {
        for component in intent?.components ?? [] {
            switch component.kind {
            case .header(let level):
                return UIFont.boldSystemFont(ofSize: CGFloat(30 - 3 * min(level, 4)))
            case .codeBlock:
                return code
            default:
                continue
            }
        }
        if let inline {
            if inline.contains(.code) {
                return code
            }
            if inline.contains(.stronglyEmphasized) {
                return bold
            }
        }
        return body
    }
}
