import Foundation
import Testing

/// One example of a spec: its Markdown, the HTML it must produce, and where it comes from.
struct SpecExample: Sendable, CustomTestStringConvertible {
    var markdown: String
    var html: String
    var example: Int
    var section: String
    /// The word after `example` in a GFM fixture (`table`, `autolink`, …); empty for a plain example.
    var extensionName: String = ""
    var fixture: String

    var testDescription: String {
        let ext = extensionName.isEmpty ? "" : " [\(extensionName)]"
        return "\(fixture) example \(example)\(ext) (\(section))"
    }
}

enum SpecFixtures {
    private struct CommonMarkEntry: Decodable {
        var markdown: String
        var html: String
        var example: Int
        var section: String
    }

    static func url(_ name: String, _ ext: String) -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
            fatalError("missing fixture \(name).\(ext)")
        }
        return url
    }

    /// The 652 examples of the CommonMark 0.31.2 spec.
    static let commonMark: [SpecExample] = {
        do {
            let data = try Data(contentsOf: url("commonmark-0.31.2-spec", "json"))
            let entries = try JSONDecoder().decode([CommonMarkEntry].self, from: data)
            return entries.map {
                SpecExample(
                    markdown: $0.markdown,
                    html: $0.html,
                    example: $0.example,
                    section: $0.section,
                    fixture: "CommonMark"
                )
            }
        } catch {
            fatalError("cannot read the CommonMark spec fixture: \(error)")
        }
    }()

    /// All examples of the GFM 0.29 spec (`gfm-spec.txt`).
    static let gfmSpec: [SpecExample] = readSpecText("gfm-spec", fixture: "GFM")

    /// The examples of cmark-gfm's extension tests (`gfm-extensions.txt`).
    static let gfmExtensions: [SpecExample] = readSpecText("gfm-extensions", fixture: "GFM-extensions")

    /// Reads a spec in the `spec.txt` format: examples fenced by 32 backticks and ` example`, with a line
    /// holding a single `.` between Markdown and HTML, and `→` standing for a tab.
    static func readSpecText(_ name: String, fixture: String) -> [SpecExample] {
        guard let text = try? String(contentsOf: url(name, "txt"), encoding: .utf8) else {
            fatalError("cannot read \(name).txt")
        }
        let fence = String(repeating: "`", count: 32)
        var examples: [SpecExample] = []
        var section = ""
        var state = 0 // 0 outside, 1 markdown, 2 html
        var markdown = ""
        var html = ""
        var extensionName = ""
        var number = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            switch state {
            case 0:
                if line.hasPrefix(fence + " example") {
                    state = 1
                    markdown = ""
                    html = ""
                    extensionName = line.dropFirst(fence.count + " example".count)
                        .trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("#") {
                    section = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                }
            case 1:
                if line == "." {
                    state = 2
                } else {
                    markdown += line + "\n"
                }
            default:
                if line.hasPrefix(fence) {
                    state = 0
                    number += 1
                    examples.append(SpecExample(
                        markdown: markdown.replacingOccurrences(of: "→", with: "\t"),
                        html: html.replacingOccurrences(of: "→", with: "\t"),
                        example: number, section: section, extensionName: extensionName, fixture: fixture
                    ))
                } else {
                    html += line + "\n"
                }
            }
        }
        return examples
    }
}
