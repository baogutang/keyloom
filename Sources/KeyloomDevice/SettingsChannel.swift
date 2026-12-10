import Foundation
import IOKit
import IOKit.hid
import KeyloomCore

/// The settings channel: the cable when it is plugged in, otherwise the wireless tunnel of the Keyloom
/// firmware over 2.4G or Bluetooth. Every call runs in order on one private queue.
public final class SettingsChannel: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cn.niko.Keyloom.hid.work")
    private var channel: VIATransport?
    /// Size of the macro space the connected firmware reports; set on every new connection.
    private var macroBytes = 0
    /// What the keyboard holds, as last read or written. Over the air it stands in for a full read
    /// whenever the keyboard's checksums agree with it.
    private var known: KeyboardSnapshot?
    private var jobs = 0
    private let onStatus: @Sendable (KeyboardStatus) -> Void
    private let onProgress: @Sendable (Double) -> Void
    /// Set while a macro write may have left the buffer's last byte non-zero, which keeps every macro
    /// from playing. Kept across launches: the write may have been cut off by quitting.
    private var macroEndOpen: Bool {
        get { UserDefaults.standard.bool(forKey: "macroWriteOpen") }
        set { UserDefaults.standard.set(newValue, forKey: "macroWriteOpen") }
    }

    /// onStatus: status the keyboard sends over the air, pushed or with an answer, on a private queue.
    /// onProgress: how far a full wireless read has got, 0...1.
    public init(onStatus: @escaping @Sendable (KeyboardStatus) -> Void = { _ in },
                onProgress: @escaping @Sendable (Double) -> Void = { _ in }) {
        self.onStatus = onStatus
        self.onProgress = onProgress
    }

    /// Hands over a copy saved earlier, so a wireless connection need not read everything again.
    public func remember(_ snapshot: KeyboardSnapshot?) {
        queue.async { [self] in if known == nil { known = snapshot } }
    }

    /// wakes: settings work wakes a sleeping keyboard; status checks do not.
    private func run<T: Sendable>(wakes: Bool = true, _ body: @escaping @Sendable (VIATransport) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                jobs += 1
                let job = jobs
                do {
                    let c = try open()
                    (c as? TunnelChannel)?.wakes = wakes
                    continuation.resume(returning: try body(c))
                } catch {
                    if let e = error as? DeviceError, e == .notConnected || e == .noReply || e == .unexpectedDevice { drop() }
                    continuation.resume(throwing: error)
                }
                // End the wireless session once the work stops, so the Caps Lock light is right again.
                // Long enough that the next step of one task (saving the lighting after a preview, say)
                // finds the session still open.
                queue.asyncAfter(deadline: .now() + .milliseconds(1200)) { [self] in
                    if jobs == job, let t = channel as? TunnelChannel { try? t.endSession() }
                }
            }
        }
    }

    private func open() throws -> VIATransport {
        let wired = Presence.settingsService()
        defer { if let wired { IOObjectRelease(wired) } }
        if let channel {
            // Follow the keyboard when the cable goes in or out, or it moves between 2.4G and Bluetooth.
            let current = (channel as? TunnelChannel).map { $0.port.isAlive && wired == nil && $0.port.link == Presence.link() }
                ?? (wired != nil && (channel as? HIDChannel)?.isAlive == true)
            if current { return channel }
            drop()
        }
        if let wired {
            let fresh = try HIDChannel(service: wired)
            guard try fresh.send(.layerCount)[1] == UInt8(Kick75.layers) else { throw DeviceError.unexpectedDevice }
            let size = try fresh.send(.macroSize)
            let bytes = Int(size[1]) << 8 | Int(size[2])
            guard Kick75.macroBytesRange.contains(bytes) else { throw DeviceError.unexpectedDevice }
            channel = fresh
            macroBytes = bytes
            return fresh
        }
        let link = Presence.link()
        guard link == .receiver || link == .bluetooth else { throw DeviceError.notConnected }
        let fresh = TunnelChannel(port: try WirelessPort(link: link, onStatus: onStatus))
        channel = fresh // kept open even before it answers, so pushed status gets through
        macroBytes = 0 // learnt from the keyboard's first answer
        return fresh
    }

    private func drop() {
        channel?.close()
        channel = nil
    }

    /// Checks the wireless keyboard's answer and learns its macro space from it.
    private func accept(_ info: KeyboardInfo) throws -> KeyboardInfo {
        guard info.layers == Kick75.layers, info.rows == Kick75.rows, info.cols == Kick75.cols,
              Kick75.macroBytesRange.contains(info.macroBytes) else { throw DeviceError.unexpectedDevice }
        macroBytes = info.macroBytes
        return info
    }

    /// Over the air, keeps a port open for the status the keyboard pushes, opening a new one when the
    /// last went away. Sends nothing to the keyboard.
    public func listen() {
        queue.async { [self] in
            if Presence.settingsService().map({ IOObjectRelease($0) }) != nil { return } // the cable answers questions instead
            _ = try? open()
        }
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

    /// wakes: false when nobody asked for it yet, so a sleeping keyboard is left asleep.
    public func snapshot(wakes: Bool = true) async throws -> KeyboardSnapshot {
        try await run(wakes: wakes) { [self] in try read($0) }
    }

    public func lighting() async throws -> Lighting {
        try await run(wakes: false) { [self] c in
            if let t = c as? TunnelChannel { return try accept(t.info()).lighting }
            return try Self.readLighting(c)
        }
    }

    /// The keyboard's battery, power and link. Never wakes a sleeping keyboard. Refused by older firmware.
    public func status() async throws -> KeyboardStatus {
        try await run(wakes: false) { [self] c in
            if let t = c as? TunnelChannel { return try accept(t.info()).status }
            guard let s = KeyboardStatus(try c.send(.keyloomStatus)[3..<11]) else { throw DeviceError.noReply }
            return s
        }
    }

    private func read(_ c: VIATransport) throws -> KeyboardSnapshot {
        guard let t = c as? TunnelChannel else {
            let keymap = try Self.readAll(c, total: Kick75.keymapBytes) { .readKeymap(offset: $0, count: $1) }
            let macros = try Self.readAll(c, total: macroBytes) { .readMacros(offset: $0, count: $1) }
            var s = KeyboardSnapshot(keymap: KeyboardSnapshot.keymap(fromBytes: keymap), macros: macros, lighting: try Self.readLighting(c))
            if macroEndOpen { try closeMacroEnd(c, &s.macros) }
            known = s
            return s
        }
        let info = try accept(t.info())
        onStatus(info.status)
        if !macroEndOpen, var s = known, info.matches(s) {
            s.lighting = info.lighting
            known = s
            return s
        }
        // Only what is in use is sent: the rest of the macro space is empty.
        let total = Kick75.keymapBytes + info.macroBytesUsed
        t.progress = { [onProgress] got, _ in onProgress(Double(got) / Double(total)) }
        let keymap = try t.read(.keymap, offset: 0, count: Kick75.keymapBytes)
        t.progress = { [onProgress] got, _ in onProgress(Double(Kick75.keymapBytes + got) / Double(total)) }
        defer { t.progress = nil }
        var macros = info.macroBytesUsed > 0 ? try t.read(.macros, offset: 0, count: info.macroBytesUsed) : []
        macros += Array(repeating: 0, count: info.macroBytes - macros.count)
        var s = KeyboardSnapshot(keymap: KeyboardSnapshot.keymap(fromBytes: keymap), macros: macros, lighting: info.lighting)
        guard info.matches(s) else { throw DeviceError.verifyFailed }
        onProgress(1)
        if macroEndOpen { try closeMacroEnd(c, &s.macros) }
        known = s
        return s
    }

    /// After a macro write that did not finish: the macros read are what the keyboard holds, so let it
    /// play them again.
    private func closeMacroEnd(_ c: VIATransport, _ macros: inout [UInt8]) throws {
        let end = macroBytes - 1
        if try c.send(.readMacros(offset: end, count: 1))[4] != 0 {
            _ = try c.send(.writeMacros(offset: end, [0]))
            guard try c.send(.readMacros(offset: end, count: 1))[4] == 0 else { throw DeviceError.verifyFailed }
        }
        macros[end] = 0
        macroEndOpen = false
    }

    private static func readAll(_ c: VIATransport, total: Int, _ make: (Int, Int) -> VIARequest) throws -> [UInt8] {
        var out: [UInt8] = []
        while out.count < total {
            let n = min(VIARequest.payloadLimit, total - out.count)
            out += try c.send(make(out.count, n))[4..<(4 + n)]
        }
        return out
    }

    private static func readLighting(_ c: VIATransport) throws -> Lighting {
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
        try await run { [self] in try writeKey($0, code, layer, p) }
    }

    private func writeKey(_ c: VIATransport, _ code: UInt16, _ layer: Int, _ p: KeyPosition) throws {
        _ = try c.send(.writeKey(layer: layer, p, code: code))
        let r = try c.send(.readKey(layer: layer, p))
        guard UInt16(r[4]) << 8 | UInt16(r[5]) == code else { throw DeviceError.verifyFailed }
        known?.set(code, layer: layer, p)
    }

    public func setMacros(_ bytes: [UInt8]) async throws {
        try await run { [self] in _ = try writeMacros($0, bytes) }
    }

    /// Writes macros sized for any macro space; returns the bytes now in the keyboard.
    private func writeMacros(_ c: VIATransport, _ given: [UInt8]) throws -> [UInt8] {
        let tunnel = c as? TunnelChannel
        // Over the air the copy the checksums vouch for stands in for reading the whole space back.
        let before = tunnel == nil ? nil : try read(c)
        let old = try before?.macros ?? Self.readAll(c, total: macroBytes) { .readMacros(offset: $0, count: $1) }
        let bytes = try MacroCodec.fit(given, capacity: macroBytes)
        guard old != bytes else { return bytes }
        // A non-zero last byte makes the firmware ignore the buffer until the write is complete.
        macroEndOpen = true
        let kept = known
        known = nil // whatever happens next, the copy no longer stands for the keyboard
        _ = try c.send(.writeMacros(offset: macroBytes - 1, [0xFF]))
        var endWritten = false
        for start in stride(from: 0, to: macroBytes, by: VIARequest.payloadLimit) {
            let end = min(start + VIARequest.payloadLimit, macroBytes)
            let chunk = Array(bytes[start..<end])
            if chunk != Array(old[start..<end]) {
                _ = try c.send(.writeMacros(offset: start, chunk))
                endWritten = end == macroBytes
            }
        }
        if !endWritten { _ = try c.send(.writeMacros(offset: macroBytes - 1, [bytes[macroBytes - 1]])) }
        if let tunnel, var expected = before {
            expected.macros = bytes
            // The checksum covers the macros in use; the last byte, which lets them play, is read on its own.
            guard try tunnel.info().matches(expected),
                  try c.send(.readMacros(offset: macroBytes - 1, count: 1))[4] == bytes[macroBytes - 1] else {
                throw DeviceError.verifyFailed
            }
        } else {
            let back = try Self.readAll(c, total: macroBytes) { .readMacros(offset: $0, count: $1) }
            guard back == bytes else { throw DeviceError.verifyFailed }
        }
        macroEndOpen = false
        if var s = before ?? kept {
            s.macros = bytes
            known = s
        }
        return bytes
    }

    /// Shows the new lighting right away. Nothing is stored until `saveLighting`.
    public func previewLighting(_ new: Lighting, from old: Lighting) async throws {
        try await run { [self] in
            try Self.writeLighting($0, new, old)
            known?.lighting = new
        }
    }

    public func saveLighting() async throws {
        try await run { _ = try $0.send(.saveLighting) }
    }

    private static func writeLighting(_ c: VIATransport, _ new: Lighting, _ old: Lighting?) throws {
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
        return try await run { [self] c in
            let now = try read(c)
            for layer in 0..<Kick75.layers {
                for row in 0..<Kick75.rows {
                    for col in 0..<Kick75.cols {
                        let p = KeyPosition(row, col)
                        let want = target.code(layer: layer, p)
                        if want != now.code(layer: layer, p) { try writeKey(c, want, layer, p) }
                    }
                }
            }
            let macros = try writeMacros(c, target.macros)
            try Self.writeLighting(c, target.lighting, now.lighting)
            _ = try c.send(.saveLighting)
            let after = try read(c)
            guard after.keymap == target.keymap, after.macros == macros else { throw DeviceError.verifyFailed }
            return after
        }
    }
}
