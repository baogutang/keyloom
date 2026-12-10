import Foundation

public enum LightingField: UInt8, CaseIterable, Sendable {
    case brightness = 1, effect, speed, color
}

/// The only messages Keyloom can send. Factory reset, bootloader jump, EEPROM
/// wipe and unknown vendor commands have no case here, so they cannot be sent.
public enum VIARequest: Equatable, Sendable {
    case protocolVersion
    case layerCount
    case macroCount
    case macroSize
    case readKeymap(offset: Int, count: Int)
    case readKey(layer: Int, KeyPosition)
    case writeKey(layer: Int, KeyPosition, code: UInt16)
    case readMacros(offset: Int, count: Int)
    case writeMacros(offset: Int, [UInt8])
    case readLighting(LightingField)
    case writeLighting(LightingField, UInt8, UInt8)
    case saveLighting
    /// Keyloom firmware only: the status block at [3..<11] and diagnostics at [11..<19]. Older firmware refuses it.
    case keyloomStatus

    public static let payloadLimit = 28
    static let rgbMatrix: UInt8 = 3

    public var bytes: [UInt8] {
        switch self {
        case .protocolVersion: [0x01]
        case .layerCount: [0x11]
        case .macroCount: [0x0C]
        case .macroSize: [0x0D]
        case let .readKeymap(offset, count): [0x12, hi(offset), lo(offset), UInt8(count)]
        case let .readKey(layer, p): [0x04, UInt8(layer), UInt8(p.row), UInt8(p.col)]
        case let .writeKey(layer, p, code): [0x05, UInt8(layer), UInt8(p.row), UInt8(p.col), UInt8(code >> 8), UInt8(code & 0xFF)]
        case let .readMacros(offset, count): [0x0E, hi(offset), lo(offset), UInt8(count)]
        case let .writeMacros(offset, data): [0x0F, hi(offset), lo(offset), UInt8(data.count)] + data
        case let .readLighting(field): [0x08, Self.rgbMatrix, field.rawValue]
        case let .writeLighting(field, a, b): [0x07, Self.rgbMatrix, field.rawValue, a, b]
        case .saveLighting: [0x09, Self.rgbMatrix]
        case .keyloomStatus: [0x08, 0x00, 0x40]
        }
    }

    /// How many leading bytes the reply repeats, used to pair replies with requests
    /// when another program talks to the keyboard at the same time.
    public var echoLength: Int {
        switch self {
        case .protocolVersion, .layerCount, .macroCount, .macroSize: 1
        case .readKeymap, .readMacros, .writeMacros, .readKey, .writeKey: 4
        case .readLighting, .writeLighting, .keyloomStatus: 3
        case .saveLighting: 2
        }
    }

    public enum ReplyMatch: Equatable, Sendable { case answer, refused, unrelated }

    public func match(_ reply: [UInt8]) -> ReplyMatch {
        let sent = bytes
        guard reply.count >= echoLength, reply[0] == sent[0] || reply[0] == 0xFF else { return .unrelated }
        for i in 1..<max(echoLength, 1) where reply[i] != sent[i] { return .unrelated }
        return reply[0] == 0xFF ? .refused : .answer
    }

    private func hi(_ v: Int) -> UInt8 { UInt8((v >> 8) & 0xFF) }
    private func lo(_ v: Int) -> UInt8 { UInt8(v & 0xFF) }
}
