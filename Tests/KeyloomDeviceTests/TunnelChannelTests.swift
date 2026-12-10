import Foundation
import KeyloomCore
import KeyloomFirmwareSim
import Testing
@testable import KeyloomDevice

/// The real firmware code in a model of the radio, run in real time: the tunnel's timings are real
/// milliseconds. The C side holds one keyboard per process, so every test shares it.
final class SimulatedKeyboard: TunnelPort, @unchecked Sendable {
    static let shared = SimulatedKeyboard()

    private(set) var link: KeyboardLink = .receiver
    var wide: Bool { link == .bluetooth }
    var isAlive: Bool { true }
    private let lock = NSLock()
    private let uplink = UplinkReceiver(onStatus: { _ in })
    /// Called with the number of each value the Mac is about to write: a value returned goes down first,
    /// a moment before, as macOS's own write would when Caps Lock is pressed in the middle of a frame.
    var slipIn: ((Int) -> UInt8?)?
    private var writes = 0

    private init() {
        klsim_start(0, 7, { context, byte in
            Unmanaged<SimulatedKeyboard>.fromOpaque(context!).takeUnretainedValue().uplink.received(byte)
        }, Unmanaged.passUnretained(self).toOpaque())
        let start = DispatchTime.now()
        let thread = Thread { [self] in
            while true {
                let ms = UInt32((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
                lock.withLock { klsim_run_until(ms) }
                usleep(300)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Changes the keyboard: its link, uplink loss, and whether its radio is up.
    func set(link new: KeyboardLink, loss: Int32 = 0, connected: Bool = true) {
        lock.withLock {
            link = new
            klsim_set_link(new == .bluetooth ? 1 : 0)
            klsim_set_uplink_loss(loss)
            klsim_set_connected(connected)
        }
    }

    func write(_ value: UInt8) throws {
        let n = lock.withLock {
            writes += 1
            return writes
        }
        if let extra = slipIn?(n) {
            lock.withLock { klsim_host_led(extra) }
            Thread.sleep(forTimeInterval: 0.08) // the keyboard takes it as one more symbol
        }
        lock.withLock { klsim_host_led(value) }
    }

    func next(before deadline: DispatchTime) -> TunnelEvent? { uplink.next(before: deadline) }
    func clear() { uplink.clear() }
    var dataSymbols: Int { uplink.dataSymbols }
    var inFrame: Bool { uplink.inFrame }
    func close() {}

    var writesSoFar: Int { lock.withLock { writes } }
    func keymap(_ offset: Int) -> UInt8 { lock.withLock { klsim_keymap(Int32(offset)) } }
    func macro(_ offset: Int) -> UInt8 { lock.withLock { klsim_macro(Int32(offset)) } }
    var sessionOpen: Bool { lock.withLock { klsim_session_open() } }
}

@Suite(.serialized)
struct TunnelChannelTests {
    let keyboard = SimulatedKeyboard.shared

    private func keymapOffset(layer: Int, _ p: KeyPosition) -> Int { ((layer * Kick75.rows + p.row) * Kick75.cols + p.col) * 2 }

    @Test func answersAndWritesOver24G() throws {
        keyboard.set(link: .receiver)
        let t = TunnelChannel(port: keyboard)
        let info = try t.info()
        #expect(info.layers == Kick75.layers && info.rows == Kick75.rows && info.cols == Kick75.cols)
        #expect(info.macroBytes == 2384)
        #expect(info.lighting == Lighting(brightness: 202, effect: 4, speed: 103, hue: 129, saturation: 121))

        let p = KeyPosition(2, 3)
        let read = try t.send(.readKey(layer: 1, p))
        let o = keymapOffset(layer: 1, p)
        #expect(read[4] == keyboard.keymap(o) && read[5] == keyboard.keymap(o + 1))

        _ = try t.send(.writeKey(layer: 0, KeyPosition(1, 2), code: 0x0004))
        let w = keymapOffset(layer: 0, KeyPosition(1, 2))
        #expect(keyboard.keymap(w) == 0x00 && keyboard.keymap(w + 1) == 0x04)

        try t.endSession()
        Thread.sleep(forTimeInterval: 0.3)
        #expect(!keyboard.sessionOpen)
    }

    /// Caps Lock pressed while a frame goes down garbles it. The keyboard then ignores everything until
    /// the Mac pauses; the request must still get through.
    @Test func survivesCapsLockMidFrame() throws {
        keyboard.set(link: .receiver)
        let t = TunnelChannel(port: keyboard)
        _ = try t.info() // the session is open
        let from = keyboard.writesSoFar
        keyboard.slipIn = { n in n == from + 4 ? 0x02 : nil }
        defer { keyboard.slipIn = nil }
        let start = Date()
        let p = KeyPosition(3, 4)
        _ = try t.send(.writeKey(layer: 2, p, code: 0x0029))
        let o = keymapOffset(layer: 2, p)
        #expect(keyboard.keymap(o) == 0x00 && keyboard.keymap(o + 1) == 0x29)
        #expect(Date().timeIntervalSince(start) < 10)
        try t.endSession()
    }

    @Test func readsThroughLossOverBluetooth() throws {
        keyboard.set(link: .bluetooth, loss: 30)
        defer { keyboard.set(link: .receiver) }
        let t = TunnelChannel(port: keyboard)
        var progress: [Int] = []
        t.progress = { got, _ in progress.append(got) }
        let macros = try t.read(.macros, offset: 0, count: 40)
        #expect(macros == (0..<40).map { keyboard.macro($0) })
        let keymap = try t.read(.keymap, offset: 0, count: 300)
        #expect(keymap == (0..<300).map { keyboard.keymap($0) })
        #expect(progress.contains { $0 > 0 && $0 < 300 } && progress.last == 300) // reported as chunks come
        try t.endSession()
    }

    @Test func leavesASleepingKeyboardAsleep() throws {
        keyboard.set(link: .receiver, connected: false)
        defer { keyboard.set(link: .receiver) }
        let t = TunnelChannel(port: keyboard)
        t.wakes = false
        #expect(throws: DeviceError.asleep) { try t.info() }
    }
}
