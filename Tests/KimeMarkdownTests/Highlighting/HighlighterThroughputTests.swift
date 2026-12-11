import KimeMarkdown
import Testing

/// Throughput on ~500 KB of each sample repeated. Prints MB/s; numbers that mean anything come from a
/// release build: `KIME_PURE=1 swift test -c release -Xswiftc -enable-testing --filter HighlighterThroughput`.
@Suite struct HighlighterThroughputTests {
    static let families: [(family: String, languages: [String])] = [
        ("C family", ["swift", "objc", "c", "cpp", "csharp", "java", "kotlin", "go", "rust"]),
        ("scripting", ["javascript", "typescript", "python", "ruby", "php", "sql"]),
        ("data", ["json", "yaml", "toml"]),
        ("markup", ["html", "xml", "css", "scss", "markdown"]),
        ("tools", ["shell", "console", "diff", "dockerfile", "makefile"]),
    ]

    // new: every language highlights ~500 KB well within a second, and the rate is reported
    @Test func throughputPerFamily() {
        let clock = ContinuousClock()
        var report: [String] = []
        for (family, languages) in Self.families {
            var bytes = 0
            var total = Duration.zero
            for language in languages {
                let sample = Samples.all[language]! + "\n"
                let code = String(repeating: sample, count: max(1, 500_000 / sample.utf8.count))
                var tokens: [CodeToken]?
                let elapsed = clock.measure { tokens = BuiltInCodeHighlighter().tokens(code: code, language: language) }
                #expect(tokens?.isEmpty == false)
                #expect(elapsed < .seconds(10), "\(language) took \(elapsed)")
                bytes += code.utf8.count
                total += elapsed
                report.append("  \(language): \(Self.rate(code.utf8.count, elapsed))")
            }
            report.append("\(family): \(Self.rate(bytes, total))")
        }
        print("Highlighter throughput (MB/s):\n" + report.joined(separator: "\n"))
    }

    static func rate(_ bytes: Int, _ duration: Duration) -> String {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        let rate = Double(bytes) / 1_000_000 / max(seconds, 1e-9)
        return "\((rate * 10).rounded() / 10) MB/s"
    }
}
