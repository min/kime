import QuartzCore

/// Cuts a canned reply into pieces of a few tokens and says when each one is due, at one of several
/// speeds. A token is a word with the spaces after it, or at most eight characters of a long run (code).
struct ReplyPacer {
    enum Speed: Int, CaseIterable {
        /// 1-4 tokens every 30-50 ms: about what a language model streams.
        case realistic
        /// 1-4 tokens every 10-20 ms.
        case fast
        /// 1-4 tokens on every display refresh (120 per second on a ProMotion screen).
        case everyFrame
        /// As many pieces as fit in 4 ms of every display refresh (half a 120 Hz frame).
        case asFastAsPossible

        var title: String {
            switch self {
            case .realistic: "Realistic (30–50 ms)"
            case .fast: "Fast (10–20 ms)"
            case .everyFrame: "Every frame"
            case .asFastAsPossible: "As fast as possible"
            }
        }
    }

    /// A small deterministic generator, so a run can be reproduced.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    let pieces: [String]
    private(set) var nextIndex = 0
    private var due: CFTimeInterval = 0
    private var generator = Generator(state: 0x4B49_4D45)

    init(text: String) {
        var generator = Generator(state: 0x4D44)
        let tokens = Self.tokens(of: text)
        var pieces: [String] = []
        var index = 0
        while index < tokens.count {
            let count = Int.random(in: 1...4, using: &generator)
            pieces.append(tokens[index..<min(index + count, tokens.count)].joined())
            index += count
        }
        self.pieces = pieces
    }

    var isFinished: Bool {
        nextIndex >= pieces.count
    }

    /// Calls `append` with the pieces due at `now` (a display link's timestamp), in order.
    mutating func deliver(at now: CFTimeInterval, speed: Speed, to append: (String) -> Void) {
        guard !isFinished else { return }
        switch speed {
        case .everyFrame:
            append(take())
        case .asFastAsPossible:
            let start = CACurrentMediaTime()
            repeat {
                append(take())
            } while !isFinished && CACurrentMediaTime() - start < 0.004
        case .realistic, .fast:
            guard now >= due else { return }
            let range: ClosedRange<Double> = speed == .realistic ? 0.030...0.050 : 0.010...0.020
            due = now + Double.random(in: range, using: &generator)
            append(take())
        }
    }

    mutating func restart() {
        nextIndex = 0
        due = 0
    }

    private mutating func take() -> String {
        defer { nextIndex += 1 }
        return pieces[nextIndex]
    }

    private static func tokens(of text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSpaces = false
        for character in text {
            let isSpace = character == " " || character == "\n"
            if (inSpaces && !isSpace) || (!isSpace && current.count >= 8) {
                tokens.append(current)
                current = ""
            }
            current.append(character)
            inSpaces = isSpace
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}
