import Foundation
import Testing
@testable import KeyloomCore

/// Vectors printed by kick75-fw/analysis/klsim/vectors.sh: uplink from the firmware's own keyloom.c,
/// downlink from the simulator's host encoder, which the simulator checks against keyloom.c.
enum TunnelVectors {
    static let uplink: [(UInt8, [UInt8], [UInt8])] = [
        // set keycode reply
        (1, [0x07, 0x00, 0x05, 0x00, 0x01, 0x02, 0x00, 0x04], [0x21, 0x31, 0x42, 0x80, 0xDC, 0x40, 0x81, 0xD0, 0x40, 0x8F, 0xC1, 0x40, 0xA0, 0xC0, 0x44, 0x9E, 0xFC, 0x47, 0xA8, 0xE8, 0x00, 0xE8, 0x00, 0xE8]),
        // status
        (3, [0x01, 0x00, 0x03, 0x00, 0x57, 0x57, 0x02, 0x00], [0x23, 0x33, 0x42, 0x80, 0xC4, 0x40, 0x80, 0xF0, 0x41, 0xB7, 0xD7, 0x55, 0xB0, 0xC8, 0x40, 0x9A, 0xD1, 0x71, 0x80, 0xC0, 0x00, 0xC0, 0x00, 0xC0]),
        // chunk
        (2, [0x09, 0x00, 0x20, 0x0B, 0x30, 0x55, 0x7A, 0x9F, 0xC4, 0xE9, 0x0E, 0x33, 0x58, 0x7D, 0xA2, 0xC7, 0xEC, 0x11, 0x36, 0x5B, 0x80, 0xA5, 0xCA, 0xEF, 0x14, 0x39, 0x5E, 0x83, 0xA8, 0xCD, 0xF2, 0x17, 0x3C, 0x61, 0x86], [0x22, 0x32, 0x48, 0xB0, 0xE4, 0x40, 0x88, 0xC0, 0x6C, 0xB8, 0xF0, 0x55, 0x97, 0xEA, 0x5F, 0xB1, 0xCE, 0x78, 0xA4, 0xCE, 0x4C, 0xB5, 0xE1, 0x7D, 0xA8, 0xE7, 0x6C, 0x9F, 0xEC, 0x44, 0x93, 0xD9, 0x5B, 0x8A, 0xE0, 0x4A, 0x97, 0xCA, 0x7B, 0xB1, 0xD0, 0x6D, 0xB9, 0xD7, 0x68, 0x8E, 0xE8, 0x73, 0x9F, 0xCC, 0x48, 0x97, 0xCF, 0x46, 0x86, 0xC6, 0x5B, 0x8D, 0xE3, 0x6C, 0x8F, 0x00, 0x8F]),
        // nak
        (4, [0x02, 0x00], [0x24, 0x34, 0x40, 0xA0, 0xC8, 0x40, 0x91, 0xE3, 0x4C, 0x96, 0x00, 0x96, 0x00, 0x96]),
    ]

    static let downlink: [([UInt8], UInt8, Bool, [UInt8])] = [
        // info, 2.4G, Caps Lock on
        ([0x01, 0x02], 0x02, false, [0x05, 0x06, 0x07, 0x01, 0x02, 0x03, 0x06, 0x07, 0x00, 0x03, 0x05, 0x02]),
        // set keycode, 2.4G
        ([0x02, 0x01, 0x05, 0x00, 0x01, 0x02, 0x00, 0x04], 0x05, false, [0x07, 0x01, 0x02, 0x05, 0x06, 0x07, 0x01, 0x02, 0x03, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x00, 0x01, 0x02, 0x05, 0x06, 0x07, 0x00, 0x01, 0x02, 0x07, 0x00, 0x01, 0x02, 0x04, 0x07]),
        // set keycode, Bluetooth
        ([0x02, 0x01, 0x05, 0x00, 0x01, 0x02, 0x00, 0x04], 0x02, true, [0x88, 0x04, 0x84, 0x28, 0x80, 0x20, 0x80, 0x01, 0x80, 0x08, 0xA4, 0x03]),
        // read with chunk mask, Bluetooth
        ([0x03, 0x03, 0x00, 0x00, 0x00, 0x06, 0x60, 0x00, 0x00, 0x00, 0x05], 0x83, true, [0x0B, 0x86, 0x0C, 0x80, 0x00, 0x80, 0x00, 0x83, 0x60, 0x80, 0x00, 0x80, 0x50, 0xA0, 0x36]),
    ]
}

@Suite struct TunnelTests {
    private func decode(_ symbols: [UInt8]) -> (frames: [(UInt8, [UInt8])], broken: Int, decoder: UplinkDecoder) {
        var d = UplinkDecoder()
        var frames: [(UInt8, [UInt8])] = []
        var broken = 0
        for s in symbols {
            for e in d.feed(s) {
                switch e {
                case let .frame(t, p): frames.append((t, p))
                case .broken: broken += 1
                case .ack: break
                }
            }
        }
        return (frames, broken, d)
    }

    @Test func checksumsMatchTheirStandards() {
        let text = Array("123456789".utf8)
        #expect(Tunnel.crc8(text) == 0xF4)
        #expect(Tunnel.crc16(text) == 0x29B1)
        #expect(Tunnel.crc32(text) == 0xCBF4_3926)
        #expect(Tunnel.crc32(text[4...], Tunnel.crc32(text[..<4])) == 0xCBF4_3926)
    }

    @Test func decodesWhatTheFirmwareSends() {
        for (type, payload, symbols) in TunnelVectors.uplink {
            let r = decode(symbols)
            #expect(r.broken == 0)
            #expect(r.frames.count == 1)
            #expect(r.frames.first?.0 == type)
            #expect(r.frames.first?.1 == payload)
        }
    }

    @Test func rebuildsOneLostSymbolInEachGroup() {
        for (type, payload, symbols) in TunnelVectors.uplink {
            let data = symbols.indices.filter { symbols[$0] & 0xC0 != 0 }
            // Lose each data symbol in turn, except the very last one, whose repeats bring it back anyway.
            for lost in data.dropLast() where lost < symbols.count - 4 {
                var s = symbols
                s.remove(at: lost)
                let r = decode(s)
                #expect(r.frames.count == 1, "type \(type), lost symbol \(lost)")
                #expect(r.frames.first?.1 == payload)
            }
        }
    }

    @Test func twoLostInOneGroupBreakTheFrame() {
        let symbols = TunnelVectors.uplink[2].2
        var s = symbols
        s.remove(at: 5)
        s.remove(at: 5)
        let r = decode(s)
        #expect(r.frames.isEmpty)
    }

    @Test func eitherStartSymbolIsEnough() {
        for (_, payload, symbols) in TunnelVectors.uplink {
            #expect(decode(Array(symbols.dropFirst())).frames.first?.1 == payload)
            var s = symbols
            s.remove(at: 1)
            #expect(decode(s).frames.first?.1 == payload)
        }
    }

    @Test func repeatsAndAcknowledgementsDoNotDisturbAFrame() {
        let (_, payload, symbols) = TunnelVectors.uplink[0]
        var s: [UInt8] = []
        for (i, b) in symbols.enumerated() {
            s.append(b)
            if i % 4 == 3 { s.append(b) } // a repeat
            if i == 9 { s.append(0x1D) } // an acknowledgement in the middle
        }
        var d = UplinkDecoder()
        var acks: [UplinkDecoder.Event] = []
        var frames: [[UInt8]] = []
        for b in s {
            for e in d.feed(b) {
                if case let .frame(_, p) = e { frames.append(p) } else { acks.append(e) }
            }
        }
        #expect(frames == [payload])
        #expect(acks == [.ack(open: true, echo: 5)])
    }

    @Test func aLostLastParityBeforeTheNextFrameStillCounts() {
        let first = TunnelVectors.uplink[0]
        let second = TunnelVectors.uplink[1]
        let parityIndex = first.2.count - 5 // before the repeats 0, p, 0, p
        let s = Array(first.2[..<parityIndex]) + second.2
        let r = decode(s)
        #expect(r.frames.map(\.1) == [first.1, second.1])
    }

    @Test func encodesAsTheFirmwareDecodes() {
        for (payload, led, wide, symbols) in TunnelVectors.downlink {
            #expect(Tunnel.symbols(payload, after: led, wide: wide) == symbols)
        }
    }

    @Test func narrowSymbolsAlwaysChangeAndStayInThreeBits() {
        let s = Tunnel.symbols(Array(0...40).map { UInt8(truncatingIfNeeded: $0 * 7) }, after: 0x02, wide: false)
        var previous: UInt8 = 0x02
        for v in s {
            #expect(v != previous && v < 8)
            previous = v
        }
    }

    @Test func echoesDifferFromTheOneBefore() {
        for (payload, led, wide, _) in TunnelVectors.downlink {
            var previous = Tunnel.echo(led, wideData: wide)
            for v in Tunnel.symbols(payload, after: led, wide: wide) {
                let e = Tunnel.echo(v, wideData: wide)
                #expect(e != previous)
                previous = e
            }
        }
    }

    @Test func readsStatusAndInfo() throws {
        let charging = try #require(KeyboardStatus([1, 1, 3, 0x03, 64, 100, 0x02, 0]))
        #expect(charging.mode == .bluetooth(1) && charging.linked && charging.power == .charging && charging.percent == 64)
        let full = try #require(KeyboardStatus([1, 0, 3, 0x01, 0xFF, 100, 0, 0]))
        #expect(full.power == .full && full.percent == 100 && full.mode.link == .receiver)
        let onBattery = try #require(KeyboardStatus([1, 0, 3, 0, 0xFF, 87, 0x05, 2]))
        #expect(onBattery.percent == 87 && onBattery.idle && onBattery.computerAsleep && onBattery.watchdogResets == 2)
        #expect(KeyboardStatus([2, 0, 3, 0, 50, 50, 0, 0]) == nil)

        let keymap = (0..<816).map { UInt16($0 * 79 & 0xFFFF) }
        var macros = Array(repeating: UInt8(0), count: 2384)
        macros.replaceSubrange(0..<5, with: Array("hello".utf8))
        let snapshot = KeyboardSnapshot(keymap: keymap, macros: macros, lighting: Lighting(brightness: 1, effect: 2, speed: 3, hue: 4, saturation: 5))
        let used = KeyboardInfo.macroBytesUsed(macros)
        #expect(used == 21)
        let k = Tunnel.crc32(snapshot.keymapBytes), m = Tunnel.crc32(macros[0..<used])
        var b: [UInt8] = [1, 8, 6, 17, 16, 0x09, 0x50, 0, UInt8(used)]
        b += [UInt8(k >> 24), UInt8(k >> 16 & 0xFF), UInt8(k >> 8 & 0xFF), UInt8(k & 0xFF)]
        b += [UInt8(m >> 24), UInt8(m >> 16 & 0xFF), UInt8(m >> 8 & 0xFF), UInt8(m & 0xFF)]
        b += [1, 2, 3, 4, 5]
        b += [1, 0, 3, 0, 87, 87, 0, 0]
        b += [0x0C, 0x20, 0, 0, 0x01, 0x02, 1, 0]
        let info = try #require(KeyboardInfo(b))
        #expect(info.layers == 8 && info.macroBytes == 2384 && info.macroBytesUsed == 21)
        #expect(info.diagnostics.uptime == 258 && info.diagnostics.watchdogCrumb == 0x20)
        #expect(info.matches(snapshot))
        var other = snapshot
        other.set(0x04, layer: 0, KeyPosition(0, 0))
        #expect(!info.matches(other))
    }

    @Test func requestsAreLaidOutAsTheFirmwareReadsThem() {
        #expect(Tunnel.readRequest(.keymap, offset: 1024, count: 608, chunks: 0x5) == [3, 0, 4, 0, 2, 0x60, 0, 0, 0, 5])
        #expect(Tunnel.readRequest(.macros, offset: 0, count: 21) == [3, 1, 0, 0, 0, 21])
        #expect(Tunnel.closeRequest(locks: 0x0A) == [4, 0x02])
        #expect(Tunnel.viaRequest([0x04, 0, 1, 2]) == [1, 4, 0, 1, 2])
    }
}
