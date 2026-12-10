import Foundation
import Testing
@testable import KeyloomCore

@Suite struct EdgeTests {
    private func status(mode: UInt8, charge: UInt8, raw: UInt8, rounded: UInt8) -> KeyboardStatus? {
        KeyboardStatus([Tunnel.protocolVersion, mode, 3, charge, raw, rounded, 0, 0])
    }

    @Test func cableModeHasNoBatteryNumber() {
        // With the switch on the cable the module's byte is not a reading (it said 1 while charging).
        let charging = status(mode: 4, charge: 0x03, raw: 1, rounded: 1)
        #expect(charging?.mode == .cable && charging?.power == .charging && charging?.percent == nil)
        #expect(status(mode: 4, charge: 0x01, raw: 1, rounded: 1)?.percent == 100) // full is full
        #expect(status(mode: 0, charge: 0x00, raw: 63, rounded: 60)?.percent == 63)
        #expect(status(mode: 0, charge: 0x00, raw: 0xFF, rounded: 60)?.percent == 60)
    }

    @Test func smootherIgnoresOneSpike() {
        var s = BatterySmoother()
        for _ in 0..<4 { _ = s.add(80) }
        #expect(s.add(70) == 80)
        #expect(s.add(80) == 80)
        #expect(s.add(140) == 80) // out of range is clamped, and one sample does not move it
    }

    @Test func chargingWithoutANumber() {
        let d = StatusDisplay.make(link: .receiver, reading: nil, level: nil, now: Date(), charging: true)
        #expect(d.state == "充电中" && d.light.shape == .bolt && d.percent == nil)
        let plain = StatusDisplay.make(link: .receiver, reading: nil, level: nil, now: Date())
        #expect(plain.state == "已连接" && plain.light.shape == .dot)
    }

    @Test func searchKnowsEnglishNames() {
        #expect(Keycodes.search("space").contains { $0.code == 0x2C })
        #expect(Keycodes.search("cmd").contains { $0.code == 0xE3 })
        #expect(Keycodes.search("up").contains { $0.code == 0x52 })
    }

    @Test func recordsKeypadAndHighFunctionKeys() {
        #expect(MacKeys.usage(forVirtualKey: 0x52) == 0x62) // keypad 0
        #expect(MacKeys.usage(forVirtualKey: 0x4C) == 0x58) // keypad Enter
        #expect(MacKeys.usage(forVirtualKey: 0x69) == 0x68) // F13
    }

    @Test func statusRequestIsARead() {
        #expect(VIARequest.keyloomStatus.bytes.first == 0x08) // id_custom_get_value: reads, changes nothing
    }
}
