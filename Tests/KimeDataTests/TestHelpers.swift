import CoreGraphics
import Foundation
@testable import KimeData

/// `[section, item]`.
func ip(_ section: Int, _ item: Int) -> IndexPath {
    IndexPath(indexes: [section, item])
}

/// A small deterministic generator (SplitMix64) so property tests are reproducible.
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
}

/// A trivial section context for element map tests.
final class TestSectionContext: SectionContext {
    let sectionName: String?

    init(_ name: String) {
        sectionName = name
    }
}

typealias TestElement = CollectionElement<String>
typealias TestMap = ElementMap<String>

/// Items named "s<section>i<item>" for the given counts.
func makeItems(_ counts: [Int]) -> [[TestElement]] {
    counts.enumerated().map { section, count in
        (0..<count).map { TestElement(payload: "s\(section)i\($0)") }
    }
}

func makeSections(_ count: Int, firstID: Int = 0) -> [Section] {
    (0..<count).map { Section(sectionID: firstID + $0, context: TestSectionContext("section \(firstID + $0)")) }
}
