import Foundation
import IOKit
import IOKit.hid
import KeyloomCore

/// The wired settings channel. Every call runs in order on one private queue.
public final class SettingsChannel: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cn.niko.Keyloom.hid.work")
    private var channel: HIDChannel?

    public init() {}

    private func run<T: Sendable>(_ body: @escaping @Sendable (HIDChannel) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    continuation.resume(returning: try body(try open()))
                } catch {
                    if let e = error as? DeviceError, e == .notConnected || e == .noReply { drop() }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func open() throws -> HIDChannel {
        if let channel { return channel }
        guard let service = Presence.settingsService() else { throw DeviceError.notConnected }
        defer { IOObjectRelease(service) }
        let fresh = try HIDChannel(service: service)
        guard try fresh.send(.layerCount)[1] == UInt8(Kick75.layers) else { throw DeviceError.unexpectedDevice }
        let size = try fresh.send(.macroSize)
        guard Int(size[1]) << 8 | Int(size[2]) == Kick75.macroBytes else { throw DeviceError.unexpectedDevice }
        channel = fresh
        return fresh
    }

    private func drop() {
        channel?.close()
        channel = nil
    }

    public func disconnect() async {
        await withCheckedContinuation { c in
            queue.async { [self] in
                drop()
                c.resume()
            }
        }
    }

    // MARK: Reading

    public func snapshot() async throws -> KeyboardSnapshot {
        try await run { try Self.snapshot($0) }
    }

    public func lighting() async throws -> Lighting {
        try await run { try Self.readLighting($0) }
    }

    private static func snapshot(_ c: HIDChannel) throws -> KeyboardSnapshot {
        let keymap = try readAll(c, total: Kick75.keymapBytes) { .readKeymap(offset: $0, count: $1) }
        let macros = try readAll(c, total: Kick75.macroBytes) { .readMacros(offset: $0, count: $1) }
        return KeyboardSnapshot(keymap: KeyboardSnapshot.keymap(fromBytes: keymap), macros: macros, lighting: try readLighting(c))
    }

    private static func readAll(_ c: HIDChannel, total: Int, _ make: (Int, Int) -> VIARequest) throws -> [UInt8] {
        var out: [UInt8] = []
        while out.count < total {
            let n = min(VIARequest.payloadLimit, total - out.count)
            out += try c.send(make(out.count, n))[4..<(4 + n)]
        }
        return out
    }

    private static func readLighting(_ c: HIDChannel) throws -> Lighting {
        func get(_ f: LightingField) throws -> (Int, Int) {
            let r = try c.send(.readLighting(f))
            return (Int(r[3]), Int(r[4]))
        }
        let color = try get(.color)
        return Lighting(brightness: try get(.brightness).0, effect: try get(.effect).0, speed: try get(.speed).0,
                        hue: color.0, saturation: color.1)
    }

    // MARK: Writing (every write is read back)

    public func setKey(_ code: UInt16, layer: Int, _ p: KeyPosition) async throws {
        guard !Keycodes.forbidden.contains(code) else { throw DeviceError.forbiddenKey }
        try await run { try Self.writeKey($0, code, layer, p) }
    }

    private static func writeKey(_ c: HIDChannel, _ code: UInt16, _ layer: Int, _ p: KeyPosition) throws {
        _ = try c.send(.writeKey(layer: layer, p, code: code))
        let r = try c.send(.readKey(layer: layer, p))
        guard UInt16(r[4]) << 8 | UInt16(r[5]) == code else { throw DeviceError.verifyFailed }
    }

    public func setMacros(_ bytes: [UInt8]) async throws {
        try await run { try Self.writeMacros($0, bytes) }
    }

    private static func writeMacros(_ c: HIDChannel, _ bytes: [UInt8]) throws {
        precondition(bytes.count == Kick75.macroBytes)
        let old = try readAll(c, total: Kick75.macroBytes) { .readMacros(offset: $0, count: $1) }
        guard old != bytes else { return }
        // A non-zero last byte makes the firmware ignore the buffer until the write is complete.
        _ = try c.send(.writeMacros(offset: Kick75.macroBytes - 1, [0xFF]))
        for start in stride(from: 0, to: Kick75.macroBytes, by: VIARequest.payloadLimit) {
            let end = min(start + VIARequest.payloadLimit, Kick75.macroBytes)
            let chunk = Array(bytes[start..<end])
            if end == Kick75.macroBytes || chunk != Array(old[start..<end]) {
                _ = try c.send(.writeMacros(offset: start, chunk))
            }
        }
        let back = try readAll(c, total: Kick75.macroBytes) { .readMacros(offset: $0, count: $1) }
        guard back == bytes else { throw DeviceError.verifyFailed }
    }

    /// Shows the new lighting right away. Nothing is stored until `saveLighting`.
    public func previewLighting(_ new: Lighting, from old: Lighting) async throws {
        try await run { try Self.writeLighting($0, new, old) }
    }

    public func saveLighting() async throws {
        try await run { _ = try $0.send(.saveLighting) }
    }

    private static func writeLighting(_ c: HIDChannel, _ new: Lighting, _ old: Lighting?) throws {
        if new.effect != old?.effect { _ = try c.send(.writeLighting(.effect, UInt8(new.effect), 0)) }
        if new.brightness != old?.brightness { _ = try c.send(.writeLighting(.brightness, new.brightnessToSend, 0)) }
        if new.speed != old?.speed { _ = try c.send(.writeLighting(.speed, UInt8(new.speed), 0)) }
        if new.hue != old?.hue || new.saturation != old?.saturation {
            _ = try c.send(.writeLighting(.color, UInt8(new.hue), UInt8(new.saturation)))
        }
    }

    /// Writes only what differs, then reads everything back.
    public func restore(_ target: KeyboardSnapshot) async throws -> KeyboardSnapshot {
        guard !target.keymap.contains(where: Keycodes.forbidden.contains) else { throw DeviceError.forbiddenKey }
        return try await run { c in
            let now = try Self.snapshot(c)
            for layer in 0..<Kick75.layers {
                for row in 0..<Kick75.rows {
                    for col in 0..<Kick75.cols {
                        let p = KeyPosition(row, col)
                        let want = target.code(layer: layer, p)
                        if want != now.code(layer: layer, p) { try Self.writeKey(c, want, layer, p) }
                    }
                }
            }
            try Self.writeMacros(c, target.macros)
            try Self.writeLighting(c, target.lighting, now.lighting)
            _ = try c.send(.saveLighting)
            let after = try Self.snapshot(c)
            guard after.keymap == target.keymap, after.macros == target.macros else { throw DeviceError.verifyFailed }
            return after
        }
    }
}
