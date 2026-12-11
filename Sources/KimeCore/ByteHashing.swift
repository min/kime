/// A fast, deterministic hash of raw bytes (upstream `ASHashBytes`).
///
/// The ELF hash used by CoreFoundation's `CFHashBytes`. Unlike `Hasher` it is not seeded per
/// process, so its values are stable across launches. Prefer `Hashable` for ordinary hashing.
package enum ByteHashing {
    /// Hashes `bytes`. The result fits in 32 bits.
    package static func hash(_ bytes: UnsafeRawBufferPointer) -> UInt {
        // ELF_STEP, applied to every byte in order (upstream unrolls this by four).
        var h: UInt32 = 0
        for byte in bytes {
            var t1 = (h << 4) &+ UInt32(byte)
            let t2 = t1 & 0xF000_0000
            if t2 != 0 {
                t1 ^= t2 >> 24
            }
            t1 &= ~t2
            h = t1
        }
        return UInt(h)
    }

    /// Hashes the in-memory representation of `value`.
    ///
    /// - Warning: Padding bytes are part of the representation; only hash types without padding.
    package static func hash(bitsOf value: some BitwiseCopyable) -> UInt {
        withUnsafeBytes(of: value) { hash($0) }
    }
}
