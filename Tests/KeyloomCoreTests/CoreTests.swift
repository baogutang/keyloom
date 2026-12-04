import Foundation
import Testing
@testable import KeyloomCore

@Suite struct ModelTests {
    @Test func everyKeyHasItsOwnMatrixPosition() {
        #expect(PhysicalLayout.keys.count == 81)
        #expect(Set(PhysicalLayout.keys.map(\.position)).count == 81)
        #expect(PhysicalLayout.keys.allSatisfy { $0.x + $0.width <= PhysicalLayout.width && $0.y + 1 <= PhysicalLayout.height })
    }

    @Test func keymapBytesRoundTrip() {
        let map = (0..<816).map { UInt16($0 * 79 & 0xFFFF) }
        let s = KeyboardSnapshot(keymap: map, macros: Array(repeating: 0, count: 2411),
                                 lighting: Lighting(brightness: 1, effect: 2, speed: 3, hue: 4, saturation: 5))
        #expect(KeyboardSnapshot.keymap(fromBytes: s.keymapBytes) == map)
        #expect(KeyboardSnapshot.index(layer: 1, KeyPosition(1, 4)) == 102 + 17 + 4)
    }

    @Test func keycodeNames() {
        #expect(Keycodes.describe(0x04).label == "A")
        #expect(Keycodes.describe(0x7E02).label == "2.4G")
        #expect(Keycodes.describe(0x5221).title.contains("Mac + Fn"))
        #expect(Keycodes.describe(0x0806).label == "⌘C")
        #expect(Keycodes.search("f13").first?.code == 0x68)
        #expect(Set(Keycodes.all.map(\.code)).count == Keycodes.all.count)
        #expect(Keycodes.all.allSatisfy { !Keycodes.forbidden.contains($0.code) })
    }

    @Test func effectNumbersAreInOrder() {
        #expect(LightEffect.all.map(\.id) == Array(0...42))
    }
}

@Suite struct VIATests {
    @Test func requestBytes() {
        #expect(VIARequest.writeKey(layer: 1, KeyPosition(2, 3), code: 0x7E02).bytes == [5, 1, 2, 3, 0x7E, 2])
        #expect(VIARequest.readMacros(offset: 2408, count: 3).bytes == [0x0E, 9, 0x68, 3])
    }

    @Test func repliesFromOtherProgramsAreIgnored() {
        let q = VIARequest.readLighting(.effect)
        #expect(q.match([8, 3, 2, 12]) == .answer)
        #expect(q.match([8, 3, 1, 127]) == .unrelated)
        #expect(q.match([0xFF, 3, 2, 0]) == .refused)
    }

    /// Wipe, reset and bootloader commands must not be reachable from any request.
    @Test func dangerousCommandsDoNotExist() {
        let all: [VIARequest] = [.protocolVersion, .layerCount, .macroCount, .macroSize, .readKeymap(offset: 0, count: 1),
                                 .readKey(layer: 0, KeyPosition(0, 0)), .writeKey(layer: 0, KeyPosition(0, 0), code: 4),
                                 .readMacros(offset: 0, count: 1), .writeMacros(offset: 0, [1]), .readLighting(.color),
                                 .writeLighting(.color, 1, 1), .saveLighting]
        #expect(all.allSatisfy { ![0x06, 0x0A, 0x0B, 0x10].contains($0.bytes[0]) && $0.bytes.count <= 32 })
    }
}

@Suite struct MacroTests {
    @Test func roundTrip() throws {
        let macros: [[MacroStep]] = [[.text("Hi 1"), .down(0xE3), .tap(0x06), .up(0xE3), .delay(120), .text("x")], [], [.tap(0x28)]]
        let bytes = try MacroCodec.encode(macros, capacity: 2411)
        #expect(bytes.count == 2411 && bytes.last == 0)
        let back = MacroCodec.decode(bytes)
        #expect(Array(back.prefix(3)) == macros)
        #expect(back.count == 16 && back[3...].allSatisfy(\.isEmpty))
    }

    @Test func emptyBuffer() {
        #expect(MacroCodec.decode(Array(repeating: 0, count: 2411)) == Array(repeating: [], count: 16))
    }

    @Test func rejectsChineseAndOverflow() {
        #expect(throws: MacroError.unsupportedCharacter("你")) { try MacroCodec.encode([[.text("你")]], capacity: 2411) }
        #expect(throws: MacroError.self) { try MacroCodec.encode([[.text(String(repeating: "a", count: 2400))]], capacity: 2411) }
    }

    /// A backup from the factory firmware (2411 bytes) has to go into a 1.0.6 build (2384 bytes) unchanged.
    @Test func fitsIntoAnotherMacroSpace() throws {
        let macros: [[MacroStep]] = [[.text("hello"), .tap(0x28)], [], [.down(0xE3), .tap(0x06), .up(0xE3)]]
        let big = try MacroCodec.encode(macros, capacity: 2411)
        let small = try MacroCodec.fit(big, capacity: 2384)
        #expect(small.count == 2384 && small.last == 0)
        #expect(MacroCodec.decode(small) == MacroCodec.decode(big))
        #expect(MacroCodec.sameMacros(big, small))
        #expect(try MacroCodec.fit(small, capacity: 2411) == big)
        #expect(!MacroCodec.sameMacros(big, try MacroCodec.encode([[.text("hello")]], capacity: 2411)))
        let full = try MacroCodec.encode([[.text(String(repeating: "a", count: 2390))]], capacity: 2411)
        #expect(throws: MacroError.self) { try MacroCodec.fit(full, capacity: 2384) }
    }

    @Test(arguments: [[1], [1, 1], [1, 4], [1, 4, 49], [1, 9, 65], [200, 255]] as [[UInt8]])
    func damagedBuffersDoNotCrash(_ bytes: [UInt8]) {
        #expect(MacroCodec.decode(bytes).count == 16)
    }
}

@Suite struct BackupTests {
    private var sample: BackupFile {
        BackupFile(createdAt: "2026-12-04T11:23:00+0800", snapshot: KeyboardSnapshot(
            keymap: (0..<816).map { UInt16($0) }, macros: Array(repeating: 7, count: 2411),
            lighting: Lighting(brightness: 127, effect: 12, speed: 151, hue: 168, saturation: 255)))
    }

    @Test func roundTrip() throws {
        #expect(try BackupFile.decode(sample.encoded()) == sample)
    }

    @Test func damagedFilesAreRefused() throws {
        var text = String(decoding: try sample.encoded(), as: UTF8.self)
        text = text.replacing("19f5:32d5", with: "19f5:1026")
        #expect(throws: BackupError.wrongDevice) { try BackupFile.decode(Data(text.utf8)) }
        #expect(throws: BackupError.damaged) { try BackupFile.decode(Data("{}".utf8)) }
    }

    @Test func readsTheFirstRealBackup() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Backups/kick75-20261204-before-keyloom.json")
        guard let data = try? Data(contentsOf: url) else { return }
        let b = try BackupFile.decode(data)
        #expect(b.snapshot.code(layer: 0, KeyPosition(0, 0)) == 0x29)
        #expect(b.snapshot.code(layer: 1, KeyPosition(1, 4)) == 0x7E02)
    }
}

@Suite struct BatteryTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func show(_ p: Int, _ power: BatteryReading.Power = .battery, age: Double = 0, level: BatteryLevel? = nil) -> StatusDisplay {
        StatusDisplay.make(link: .bluetooth, reading: BatteryReading(percent: p, power: power, date: now.addingTimeInterval(-age)), level: level, now: now)
    }

    @Test(arguments: zip([100, 51, 50, 21, 20, 11, 10, 0],
                         [StatusLight.Color.green, .green, .amber, .amber, .orange, .orange, .red, .red]))
    func colors(_ percent: Int, _ color: StatusLight.Color) {
        #expect(show(percent).light.color == color)
    }

    @Test func lowBatteryBlinksFasterWhenCritical() {
        #expect(show(15).light.motion == .blink(period: 2))
        #expect(show(5).light.motion == .blink(period: 1))
        #expect(show(60).light.motion == .steady)
        #expect(show(60, .charging).light.shape == .bolt)
    }

    @Test func oldReadingsAreDimmedAndStopBlinking() {
        let d = show(5, age: 601)
        #expect(d.isDimmed && d.light.motion == .steady && d.number == "5%" && d.updated == "10 分钟前")
    }

    @Test func connectedWithoutReadingIsNotDisconnected() {
        let d = StatusDisplay.make(link: .receiver, reading: nil, level: nil, now: now)
        #expect(d.number == "—" && d.state == "已连接" && d.light.shape == .dot)
        #expect(StatusDisplay.make(link: .none, reading: nil, level: nil, now: now).light.shape == .ring)
    }

    @Test func levelDoesNotFlapAroundTheLine() {
        var level = BatteryLevel.next(after: nil, percent: 21)
        #expect(level == .medium)
        level = .next(after: level, percent: 20)
        #expect(level == .low)
        level = .next(after: level, percent: 22)
        #expect(level == .low)
        level = .next(after: level, percent: 24)
        #expect(level == .medium)
    }

    @Test func singleGlitchesAreHidden() {
        var s = BatterySmoother()
        var last = 0
        for p in [80, 80, 80, 0, 80, 81, 79] { last = s.add(p) }
        #expect((79...81).contains(last))
        for p in [12, 11, 10] { last = s.add(p) }
        #expect(last == 11)
    }
}

@Suite struct LightingTests {
    @Test func brightnessIsSentOneHigher() {
        func sent(_ b: Int) -> UInt8 { Lighting(brightness: b, effect: 0, speed: 0, hue: 0, saturation: 0).brightnessToSend }
        #expect(sent(0) == 0)
        #expect(sent(1) == 2)
        #expect(sent(127) == 128)
        #expect(sent(254) == 255)
        #expect(sent(300) == 255)
    }
}

@Suite struct PreviewTests {
    @Test func everyEffectGivesUsableColors() {
        for effect in LightEffect.all {
            let l = Lighting(brightness: 200, effect: effect.id, speed: 128, hue: 170, saturation: 255)
            for ms in [0.0, 333, 5000, 123_456] {
                let colors = EffectPreview.keyboard.colors(l, at: ms)
                #expect(colors.count == PhysicalLayout.keys.count)
                #expect(colors.allSatisfy { (-0.5...1.5).contains($0.h) && (0...1).contains($0.s) && (0...1).contains($0.v) }, "\(effect.name)")
            }
        }
    }

    @Test func recordedKeysCollapseToTaps() {
        #expect(MacroRecorder.tidy([.down(4), .up(4)]) == [.tap(4)])
        #expect(MacroRecorder.tidy([.down(0xE3), .down(6), .up(6), .up(0xE3)]) == [.down(0xE3), .tap(6), .up(0xE3)])
        #expect(MacKeys.usage(forVirtualKey: 0x00) == 0x04)
    }
}
