import Foundation

public enum BackupError: Error, Equatable {
    case wrongDevice, unsupportedFormat, damaged
}

extension BackupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .wrongDevice: "这份备份不是 Kick75 的。"
        case .unsupportedFormat: "这份备份的格式太新，这个版本的 Keyloom 读不了。"
        case .damaged: "备份文件不完整，不能用来恢复。"
        }
    }
}

public struct BackupFile: Equatable, Sendable {
    public let createdAt: String
    public let snapshot: KeyboardSnapshot

    public init(createdAt: String, snapshot: KeyboardSnapshot) {
        self.createdAt = createdAt
        self.snapshot = snapshot
    }

    private struct Wire: Codable {
        var format: Int
        var device: String
        var createdAt: String
        var layers: Int
        var rows: Int
        var cols: Int
        var lighting: Lighting
        var keymap: String
        var macros: String
    }

    public func encoded() throws -> Data {
        let wire = Wire(format: 1, device: "19f5:32d5", createdAt: createdAt,
                        layers: Kick75.layers, rows: Kick75.rows, cols: Kick75.cols,
                        lighting: snapshot.lighting,
                        keymap: hex(snapshot.keymapBytes), macros: hex(snapshot.macros))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(wire)
    }

    public static func decode(_ data: Data) throws -> BackupFile {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw BackupError.damaged }
        guard wire.format == 1 else { throw BackupError.unsupportedFormat }
        guard wire.device == "19f5:32d5", wire.layers == Kick75.layers, wire.rows == Kick75.rows, wire.cols == Kick75.cols else {
            throw BackupError.wrongDevice
        }
        guard let keymap = bytes(wire.keymap), keymap.count == Kick75.keymapBytes,
              let macros = bytes(wire.macros), Kick75.macroBytesRange.contains(macros.count),
              [wire.lighting.brightness, wire.lighting.effect, wire.lighting.speed, wire.lighting.hue, wire.lighting.saturation]
                .allSatisfy({ (0...255).contains($0) })
        else { throw BackupError.damaged }
        return BackupFile(createdAt: wire.createdAt, snapshot: KeyboardSnapshot(
            keymap: KeyboardSnapshot.keymap(fromBytes: keymap), macros: macros, lighting: wire.lighting))
    }

    private func hex(_ b: [UInt8]) -> String {
        b.map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined()
    }

    private static func bytes(_ hex: String) -> [UInt8]? {
        let d = hex.utf8.map { c -> UInt8? in
            switch c {
            case 48...57: c - 48
            case 97...102: c - 87
            case 65...70: c - 55
            default: nil
            }
        }
        guard d.count.isMultiple(of: 2), !d.contains(nil) else { return nil }
        return stride(from: 0, to: d.count, by: 2).map { d[$0]! << 4 | d[$0 + 1]! }
    }
}
