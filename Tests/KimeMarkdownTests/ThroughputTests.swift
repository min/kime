@testable import KimeMarkdown
import Testing

/// Parsing speed on a realistic 1 MB document. The numbers are printed; run in release for meaningful
/// values: `KIME_PURE=1 swift test -c release --filter ThroughputTests`.
///
/// These tests assert no rate: the gate runs them in debug builds and under Thread Sanitizer, next to
/// other builds, where a rate bound fails by chance. What an append costs is asserted in bytes parsed
/// in `MarkdownStreamTests`, and the growth on hard inputs as a ratio in `PathologicalTests`.
@Suite(.serialized) struct ThroughputTests {
    static let document = SampleDocuments.document(size: 1_000_000, seed: 7)

    func megabytesPerSecond(bytes: Int, _ duration: Duration) -> Double {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return Double(bytes) / 1_000_000 / seconds
    }

    // new: whole-document parse and HTML rendering throughput
    @Test func parseThroughput() {
        let source = Self.document
        let bytes = source.utf8.count
        let clock = ContinuousClock()
        var best = Duration.seconds(1000)
        var document = MarkdownDocument()
        for _ in 0..<3 {
            let elapsed = clock.measure { document = MarkdownParser().parse(source) }
            best = min(best, elapsed)
        }
        var html = ""
        let renderTime = clock.measure { html = document.html() }
        let parseRate = megabytesPerSecond(bytes: bytes, best)
        let renderRate = megabytesPerSecond(bytes: bytes, renderTime)
        print(
            "KimeMarkdown throughput: parse \(Int(parseRate)) MB/s, HTML \(Int(renderRate)) MB/s (\(bytes) bytes, \(document.blocks.count) blocks, best of 3)"
        )
        #expect(!html.isEmpty)
    }

    // new: streaming the same document in 30-byte pieces
    @Test func streamThroughput() {
        let utf8 = Array(Self.document.utf8)
        var stream = MarkdownStream()
        let elapsed = ContinuousClock().measure {
            var i = 0
            while i < utf8.count {
                var j = min(i + 30, utf8.count)
                while j < utf8.count, utf8[j] & 0xC0 == 0x80 {
                    j += 1
                }
                stream.append(String(repairingUTF8: utf8[i..<j]))
                i = j
            }
        }
        let rate = megabytesPerSecond(bytes: utf8.count, elapsed)
        print(
            "KimeMarkdown stream: \(String(format: "%.1f", rate)) MB/s of source in 30-byte appends (\(utf8.count / 30) appends)"
        )
        #expect(!stream.document.blocks.isEmpty)
    }
}
