import Foundation

public enum MacroStep: Equatable, Hashable, Sendable {
    case text(String)
    case tap(UInt8)
    case down(UInt8)
    case up(UInt8)
    case delay(Int)
}

public enum MacroError: Error, Equatable {
    case unsupportedCharacter(Character)
    case tooLong(needed: Int, limit: Int)
}

extension MacroError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .unsupportedCharacter(c): "“\(c)”打不出来。宏里的文字只能用英文、数字和英文标点。"
        case let .tooLong(needed, limit): "宏太长，放不下。现在要 \(needed) 字节，键盘最多存 \(limit) 字节。"
        }
    }
}

/// VIA macro buffer: 16 zero-terminated strings, with 0x01-prefixed key actions.
public enum MacroCodec {
    private static let prefix: UInt8 = 1

    public static func decode(_ buffer: [UInt8]) -> [[MacroStep]] {
        var macros = buffer.split(separator: 0, maxSplits: Kick75.macroSlots, omittingEmptySubsequences: false)
            .prefix(Kick75.macroSlots)
            .map { decodeOne(Array($0)) }
        while macros.count < Kick75.macroSlots { macros.append([]) }
        return macros
    }

    private static func decodeOne(_ bytes: [UInt8]) -> [MacroStep] {
        var steps: [MacroStep] = []
        var text = ""
        func flush() {
            if !text.isEmpty { steps.append(.text(text)); text = "" }
        }
        var i = 0
        while i < bytes.count {
            guard bytes[i] == prefix else {
                text.unicodeScalars.append(UnicodeScalar(bytes[i]))
                i += 1
                continue
            }
            guard i + 1 < bytes.count else { break }
            let action = bytes[i + 1]
            switch action {
            case 1...3:
                guard i + 2 < bytes.count else { i = bytes.count; continue }
                flush()
                let key = bytes[i + 2]
                steps.append(action == 1 ? .tap(key) : action == 2 ? .down(key) : .up(key))
                i += 3
            case 4:
                flush()
                let digits = bytes[(i + 2)...].prefix { $0 != UInt8(ascii: "|") }
                steps.append(.delay(Int(String(decoding: digits, as: UTF8.self)) ?? 0))
                i += 2 + digits.count + 1
            default:
                i += 2
            }
        }
        flush()
        return steps
    }

    public static func encode(_ macros: [[MacroStep]], capacity: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        for steps in macros.prefix(Kick75.macroSlots) {
            for step in steps { out += try encode(step) }
            out.append(0)
        }
        out += Array(repeating: 0, count: max(0, Kick75.macroSlots - macros.count))
        // The firmware checks that the very last byte is zero before playing anything.
        guard out.count < capacity else { throw MacroError.tooLong(needed: out.count + 1, limit: capacity) }
        return out + Array(repeating: 0, count: capacity - out.count)
    }

    /// The part of a buffer the firmware reads: everything up to the terminator of the last macro.
    public static func used(_ bytes: [UInt8]) -> ArraySlice<UInt8> {
        var zeros = 0
        for (i, b) in bytes.enumerated() where b == 0 {
            zeros += 1
            if zeros == Kick75.macroSlots { return bytes[...i] }
        }
        return bytes[...]
    }

    /// Moves a macro buffer into a macro space of another size, keeping every macro byte for byte.
    public static func fit(_ bytes: [UInt8], capacity: Int) throws -> [UInt8] {
        if bytes.count == capacity { return bytes }
        let kept = used(bytes)
        // The firmware checks that the very last byte is zero before playing anything.
        guard kept.count < capacity else { throw MacroError.tooLong(needed: kept.count + 1, limit: capacity) }
        return Array(kept) + Array(repeating: 0, count: capacity - kept.count)
    }

    public static func sameMacros(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        used(a) == used(b)
    }

    public static func usedBytes(_ macros: [[MacroStep]]) -> Int {
        macros.joined().reduce(Kick75.macroSlots) { $0 + ((try? encode($1).count) ?? 0) }
    }

    static func encode(_ step: MacroStep) throws -> [UInt8] {
        switch step {
        case let .text(s):
            return try s.map { c in
                guard let a = c.asciiValue, (0x20...0x7E).contains(a) || a == 0x0A || a == 0x09 else {
                    throw MacroError.unsupportedCharacter(c)
                }
                return a
            }
        case let .tap(k): return [prefix, 1, k]
        case let .down(k): return [prefix, 2, k]
        case let .up(k): return [prefix, 3, k]
        case let .delay(ms): return [prefix, 4] + Array(String(max(0, ms)).utf8) + [UInt8(ascii: "|")]
        }
    }
}
