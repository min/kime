import UIKit

// Shared by KimeBench and TextureBench (compiled into both): the scenario parameters and a seeded,
// deterministic generator for every string, image and size the scenarios use, so both frameworks
// see byte-identical inputs.

/// Scenario parameters. Identical for both frameworks.
enum BenchConfig {
    /// `XCTMeasureOptions.iterationCount` (XCTest also runs one extra, discarded, warm-up pass).
    /// Override with `TEST_RUNNER_BENCH_ITERATIONS=<n>` (xcodebuild passes it to the test process
    /// as `BENCH_ITERATIONS`), e.g. for a long run under Instruments.
    static let iterations = ProcessInfo.processInfo.environment["BENCH_ITERATIONS"].flatMap(Int.init) ?? 10

    /// 1. Node creation and 2. layout.
    static let feedTreeCount = 1000
    static let layoutWidth: CGFloat = 390
    static let concurrentLayoutTasks = 8

    /// 3. Text measurement.
    static let textCount = 500
    static let textWidth: CGFloat = 358

    /// 4. Display.
    static let displayTreeCount = 200

    /// 5. Collection batch update.
    static let batchInsertCount = 1000

    /// 6. Scrolling.
    static let scrollCellCount = 2000
    static let scrollDistance: CGFloat = 20000
    /// Content offset advanced on every display-link callback.
    static let scrollStepPerFrame: CGFloat = 40

    /// Feed cell geometry.
    static let cellInset: CGFloat = 12
    static let avatarSize = CGSize(width: 44, height: 44)
    static let bodyMaximumLines = 6
    static let photoRatio: CGFloat = 0.5

    /// Base seed.
    static let seed: UInt64 = 0x4B49_4D45 // "KIME"

    /// The seed for one iteration of one scenario: distinct per scenario name (FNV-1a, stable
    /// across processes) and per iteration, so that no iteration, and no scenario run earlier in
    /// the same process, can reuse a text layout cached by another (both frameworks cache text
    /// layouts process-wide). Both targets use the same scenario names, hence the same data.
    static func seed(_ scenario: String, _ iteration: UInt64) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in scenario.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        return (hash ^ seed) &+ iteration &* 0x9E37_79B9
    }
}

/// SplitMix64: tiny, fast and identical on every platform.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func chance(_ probability: Double) -> Bool {
        Double(next() % 10000) / 10000 < probability
    }
}

/// The content of one feed cell.
struct FeedItem {
    let name: NSAttributedString
    let time: NSAttributedString
    let body: NSAttributedString
    let avatar: UIImage
    let photo: UIImage
}

enum BenchData {
    private static let words: [String] = """
    lorem ipsum dolor sit amet consectetur adipiscing elit aliquam gravida metus non tincidunt arcu \
    quam vulputate magna nec semper libero in quisque turpis erat congue eros at lacus maecenas \
    maximus lectus efficitur pulvinar nam elementum massa eget luctus condimentum curabitur egestas \
    mauris urna fusce ante laoreet vitae leo quis mattis est donec bibendum augue lacinia lobortis \
    cras imperdiet ac justo sollicitudin pellentesque malesuada tellus dictum proin vestibulum tempus \
    odio interdum fames primis faucibus duis velit dignissim rutrum nunc felis molestie ornare id \
    suscipit nisi nulla cursus eleifend café naïve façade über straße smörgåsbord \
    supercalifragilisticexpialidocious https://example.com/a/very/long/path?query=1
    """.split(separator: " ").map(String.init)

    /// Mixed into ~3% of words so that font fallback (CJK, Hangul, emoji) is exercised.
    private static let fallbackWords = ["日本語", "한국어", "中文字", "🎉", "👍🏽", "Ελληνικά", "русский"]

    private static let names = [
        "Avery",
        "Jordan",
        "Riley",
        "Morgan",
        "Casey",
        "Quinn",
        "Hayden",
        "Rowan",
        "Emerson",
        "Finley",
        "Sawyer",
        "Dakota",
        "Reese",
        "Skyler",
        "Parker",
        "Kendall",
    ]

    static func sentence(words count: Int, using rng: inout SeededGenerator) -> String {
        var parts: [String] = []
        parts.reserveCapacity(count)
        for index in 0..<count {
            var word = rng.chance(0.03)
                ? fallbackWords[rng.int(0...fallbackWords.count - 1)]
                : words[rng.int(0...words.count - 1)]
            if index == 0 {
                word = word.prefix(1).uppercased() + word.dropFirst()
            }
            parts.append(word)
            if index < count - 1, rng.chance(0.08) {
                parts[parts.count - 1] += ","
            }
        }
        return parts.joined(separator: " ") + "."
    }

    // MARK: Feed cells

    static let nameAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UIColor.label,
    ]
    static let timeAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.secondaryLabel,
    ]
    static let bodyAttributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        return [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
    }()

    /// `count` feed items for `seed`. Bodies are 3–60 words.
    static func feedItems(count: Int, seed: UInt64) -> [FeedItem] {
        var rng = SeededGenerator(seed: seed)
        return (0..<count).map { _ in
            let name = names[rng.int(0...names.count - 1)] + " " + names[rng.int(0...names.count - 1)]
            let time = "\(rng.int(1...59))\(["m", "h", "d"][rng.int(0...2)])"
            let body = sentence(words: rng.int(3...60), using: &rng)
            return FeedItem(
                name: NSAttributedString(string: name, attributes: nameAttributes),
                time: NSAttributedString(string: time, attributes: timeAttributes),
                body: NSAttributedString(string: body, attributes: bodyAttributes),
                avatar: avatars[rng.int(0...avatars.count - 1)],
                photo: photos[rng.int(0...photos.count - 1)]
            )
        }
    }

    // MARK: Text measurement

    /// `count` attributed strings of 1–120 words with varied fonts, a bold range in a third of them
    /// and a paragraph style in half of them.
    static func measurementStrings(count: Int, seed: UInt64) -> [NSAttributedString] {
        var rng = SeededGenerator(seed: seed ^ 0x5445_5854) // "TEXT"
        return (0..<count).map { _ in
            let text = sentence(words: rng.int(1...120), using: &rng)
            let size = CGFloat(rng.int(12...20))
            var attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size)]
            if rng.chance(0.5) {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = CGFloat(rng.int(0...4))
                paragraph.lineBreakMode = .byWordWrapping
                attributes[.paragraphStyle] = paragraph
            }
            let string = NSMutableAttributedString(string: text, attributes: attributes)
            if rng.chance(0.33) {
                let length = (text as NSString).length
                let start = rng.int(0...max(0, length - 1))
                let span = min(length - start, rng.int(1...40))
                string.addAttribute(
                    .font,
                    value: UIFont.boldSystemFont(ofSize: size),
                    range: NSRange(location: start, length: span)
                )
            }
            return string
        }
    }

    // MARK: Images

    private static func image(size: CGSize, hue: CGFloat, oval: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = !oval
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: size)
            let top = UIColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1)
            let bottom = UIColor(hue: hue, saturation: 0.8, brightness: 0.5, alpha: 1)
            if oval {
                UIBezierPath(ovalIn: rect).addClip()
            }
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [top.cgColor, bottom.cgColor] as CFArray,
                locations: [0, 1]
            )!
            context.cgContext.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }
    }

    /// Eight 44 pt avatars and eight 300×150 pt photos (3x bitmaps), generated once.
    static let avatars: [UIImage] = (0..<8)
        .map { image(size: BenchConfig.avatarSize, hue: CGFloat($0) / 8, oval: true) }
    static let photos: [UIImage] = (0..<8).map { image(
        size: CGSize(width: 300, height: 150),
        hue: CGFloat($0) / 8 + 0.06,
        oval: false
    ) }
}
