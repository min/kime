/// An open-addressing hash table from words to roles, looked up directly from UTF-16 code units.
struct WordTable: Sendable {
    enum Role: UInt8, Sendable {
        case keyword, functionKeyword, typeKeyword, constant, type, function

        var kind: CodeTokenKind {
            switch self {
            case .keyword, .functionKeyword, .typeKeyword: .keyword
            case .constant: .constant
            case .type: .type
            case .function: .function
            }
        }
    }

    private static let seed = 0x811C_9DC5

    private let units: [UInt16]
    private let starts: [Int32]
    private let lengths: [UInt8]
    private let roles: [Role]
    private let slots: [Int32]
    private let mask, maxLength: Int
    let caseInsensitive: Bool

    init(caseInsensitive: Bool = false, _ groups: [Role: String]) {
        var units: [UInt16] = [], starts: [Int32] = [], lengths: [UInt8] = [], roles: [Role] = []
        var seen = Set<String>()
        for role: Role in [.functionKeyword, .typeKeyword, .constant, .type, .function, .keyword] {
            guard let list = groups[role] else { continue }
            for word in list.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
                let key = caseInsensitive ? word.lowercased() : String(word)
                guard seen.insert(key).inserted else { continue }
                starts.append(Int32(units.count))
                lengths.append(UInt8(key.utf16.count))
                units.append(contentsOf: key.utf16)
                roles.append(role)
            }
        }
        var capacity = 16
        while capacity < roles.count * 2 {
            capacity <<= 1
        }
        var slots = [Int32](repeating: 0, count: capacity)
        let mask = capacity - 1
        for i in roles.indices {
            var h = Self.seed
            for k in 0..<Int(lengths[i]) {
                h = Self.mix(h, units[Int(starts[i]) + k])
            }
            var slot = h & mask
            while slots[slot] != 0 {
                slot = (slot + 1) & mask
            }
            slots[slot] = Int32(i + 1)
        }
        (self.units, self.starts, self.lengths, self.roles, self.slots) = (units, starts, lengths, roles, slots)
        (self.mask, maxLength, self.caseInsensitive) = (mask, Int(lengths.max() ?? 0), caseInsensitive)
    }

    @inline(__always) private static func mix(_ hash: Int, _ unit: UInt16) -> Int {
        ((hash ^ Int(unit)) &* 0x0100_0193) & 0x7FFF_FFFF
    }

    func role(_ code: CodeUnits, _ start: Int, _ end: Int) -> Role? {
        let length = end - start
        guard length > 0, length <= maxLength else { return nil }
        var hash = Self.seed
        for k in start..<end {
            hash = Self.mix(hash, caseInsensitive ? lowercased(code[k]) : code[k])
        }
        var slot = hash & mask
        while true {
            let entry = Int(slots[slot])
            guard entry != 0 else { return nil }
            let index = entry - 1
            if Int(lengths[index]) == length {
                let wordStart = Int(starts[index])
                var same = true
                for k in 0..<length
                    where (caseInsensitive ? lowercased(code[start + k]) : code[start + k]) != units[wordStart + k] {
                    same = false; break
                }
                if same {
                    return roles[index]
                }
            }
            slot = (slot + 1) & mask
        }
    }
}
