@testable import KimeCore
import Testing

/// ByteHashing (upstream ASHashBytes), untested upstream.
///
/// Expected values were produced by compiling upstream's `ASHashBytes` from
/// `Source/Details/ASHashing.mm` verbatim and running it on the same inputs.
@Suite struct HashingTests {
    private func hash(_ bytes: [UInt8]) -> UInt {
        bytes.withUnsafeBytes { ByteHashing.hash($0) }
    }

    // new: reference values from upstream's ELF hash
    @Test(arguments: [
        ([UInt8](), UInt(0)),
        ([0x01], 1),
        (Array("abc".utf8), 26499),
        (Array("hello".utf8), 7_258_927),
        (Array(0..<16), 183_413_583),
        ([UInt8](repeating: 0xFF, count: 7), 255),
        ([UInt8](repeating: 0xFF, count: 64), 1_114_095),
    ] as [([UInt8], UInt)]) func referenceValues(bytes: [UInt8], expected: UInt) {
        #expect(hash(bytes) == expected)
    }

    // new: hashing a value hashes its in-memory bytes (upstream's CGRect example)
    @Test func hashOfDoubles() {
        let rect: (Double, Double, Double, Double) = (1, 2, 3, 4)
        #expect(ByteHashing.hash(bitsOf: rect) == 255_905_392)
    }

    // new: the result always fits in 32 bits
    @Test func fitsIn32Bits() {
        let bytes = (0..<1000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        #expect(hash(bytes) <= UInt(UInt32.max))
    }
}
