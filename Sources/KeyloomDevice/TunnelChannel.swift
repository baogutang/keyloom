import CoreGraphics
import Foundation
import KeyloomCore

/// What the settings code talks through: the cable, or the wireless tunnel.
protocol VIATransport: AnyObject {
    func send(_ request: VIARequest) throws -> [UInt8]
    func close()
}

extension HIDChannel: VIATransport {}

/// Keyloom's end of the wireless link protocol (KL_PROTO 1, described in the firmware's keyloom.c).
/// This is a line-by-line port of the reference host in kick75-fw/analysis/klsim/sim.c, which was
/// tested there against the real firmware code with lost and delayed reports. Not thread-safe: the
/// settings queue is its only caller.
final class TunnelChannel: VIATransport {
    let port: any TunnelPort
    /// Settings work wakes a sleeping keyboard; a status check leaves it asleep.
    var wakes = true
    /// Bytes received and asked for, while a read is in progress.
    var progress: ((Int, Int) -> Void)?

    private static let frameGap = 1700 // ms the keyboard needs to drop a half-received frame
    private static let sessionGone = 3500 // ms after which an idle session has closed by itself

    private var led: UInt8 // the LED byte last written
    private var isOpen = false
    private var anyOpen = false // an acknowledgement since the last write said a session is open
    private var acked = false
    private var wantEcho: UInt8 = 0
    private var talked = DispatchTime(uptimeNanoseconds: 0)
    private var dataAt = DispatchTime.now()
    private var dataSeen = 0
    private var nextID: UInt8 = 1
    private var frames: [(type: UInt8, payload: [UInt8])] = []
    private var broken = 0
    // The read in progress: chunks land here.
    private var readOffset = 0
    private var readBuffer: [UInt8] = []
    private var readGot: [Bool] = []
    private var readCount = 0
    private var reading = false

    init(port: any TunnelPort) {
        self.port = port
        led = Self.realLocks()
    }

    /// The lock lights macOS wants the keyboard to show. Only Caps Lock is shown on the Kick75.
    static func realLocks() -> UInt8 {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift) ? 0x02 : 0x00
    }

    // MARK: Requests

    func send(_ request: VIARequest) throws -> [UInt8] {
        guard let p = try self.request(Tunnel.viaRequest(request.bytes), stream: false), p.count >= 2 else { throw DeviceError.noReply }
        if p[1] == 1 { throw DeviceError.refused }
        guard p[1] == 0 else { throw DeviceError.noReply }
        var reply = Array(p.dropFirst(2)) // the keyboard leaves out trailing zeros
        if reply.count < 32 { reply += Array(repeating: 0, count: 32 - reply.count) }
        switch request.match(reply) {
        case .answer: return reply
        case .refused: throw DeviceError.refused
        case .unrelated: throw DeviceError.noReply
        }
    }

    func info() throws -> KeyboardInfo {
        guard let p = try request(Tunnel.infoRequest, stream: false), p.count >= 2, p[1] == 0,
              let info = KeyboardInfo(p.dropFirst(2)) else { throw DeviceError.noReply }
        return info
    }

    /// Reads in windows of 32 chunks; asks again only for the chunks still missing.
    func read(_ region: Tunnel.Region, offset: Int, count: Int) throws -> [UInt8] {
        let size = Tunnel.chunkSize
        let chunks = (count + size - 1) / size
        readOffset = offset
        readBuffer = Array(repeating: 0, count: count)
        readGot = Array(repeating: false, count: count)
        readCount = 0
        reading = true
        defer { reading = false }
        func missing(_ c: Int) -> Bool { (c * size..<min(count, c * size + size)).contains { !readGot[$0] } }
        // A round that brings nothing new counts against the read; one that does, as while typing
        // slows it down, does not.
        var fruitless = 0
        var got = 0
        while fruitless < 8 {
            guard let first = (0..<chunks).first(where: missing) else { return readBuffer }
            let window = min(Tunnel.chunksPerRead, chunks - first)
            var mask: UInt32 = 0
            for k in 0..<window where missing(first + k) { mask |= 1 << UInt32(k) }
            let all: UInt32 = window == 32 ? .max : (1 << UInt32(window)) - 1
            let reply = try request(Tunnel.readRequest(region, offset: offset + first * size,
                                                       count: min(Tunnel.chunksPerRead * size, count - first * size),
                                                       chunks: mask == all ? nil : mask), stream: true)
            if let reply, reply.count >= 2, reply[1] != 0 { throw DeviceError.refused }
            if readCount == got { fruitless += 1 }
            got = readCount
        }
        throw DeviceError.noReply
    }

    /// Ends the session and puts the real lock state back on the keyboard.
    func endSession() throws {
        let real = Self.realLocks()
        guard isOpen || led != real else { return } // nothing open, and the light is already right
        for _ in 0..<3 {
            let reply = try request(Tunnel.closeRequest(locks: real), stream: false)
            let closed = reply.map { $0.count > 1 && $0[1] == 0 } ?? false
            anyOpen = false
            if !closed && led == real { _ = try put(real ^ 0x04, data: false, timeout: 600) } // make sure it sees a change
            if led != real {
                let step = led ^ real
                if closed && step != 0x01 && step != 0x04 {
                    // A closed session answers only a handshake step: nothing to wait for.
                    led = real
                    anyOpen = false
                    try port.write(real)
                    try idle(60)
                } else {
                    _ = try put(real, data: false, timeout: 600)
                }
            }
            if !anyOpen {
                isOpen = false
                return
            }
            isOpen = true // still open after all: let its decoder reset, then close it properly
            try idle(Self.frameGap)
        }
    }

    func close() {
        try? endSession()
        port.close()
    }

    /// Sends one request and waits for its reply. stream: chunks are coming, so a broken frame does not end it.
    private func request(_ args: [UInt8], stream: Bool) throws -> [UInt8]? {
        let closing = args.first == Tunnel.Command.close.rawValue
        port.clear() // whatever came in since the last request answers nothing we will ask
        for _ in 0..<6 {
            if !isOpen || ms(since: talked) > 2500 {
                if closing { return nil } // nothing to close
                guard try sync(base: Self.realLocks()) else { throw DeviceError.noReply }
            }
            let id = nextID
            nextID = nextID == 255 ? 1 : nextID + 1
            let symbols = Tunnel.symbols([id] + args, after: led, wide: port.wide)
            frames.removeAll()
            let nak = Tunnel.FrameType.nak.rawValue
            var sent = 0
            while sent < symbols.count, !frames.contains(where: { $0.type == nak }) {
                guard try put(symbols[sent], data: true, timeout: 1000), isOpen else { break }
                sent += 1
            }
            if sent < symbols.count {
                if isOpen { try idle(Self.frameGap) } // let the keyboard drop the half frame
                continue
            }
            // The reply follows the last acknowledgement at once. Ask again when it breaks (unless chunks
            // are streaming) or when nothing new arrives for 400 ms.
            let brokenBefore = broken
            let sentAt = DispatchTime.now()
            var last = sentAt
            func reply() -> [UInt8]? {
                frames.first { $0.type == Tunnel.FrameType.reply.rawValue && $0.payload.first == id }?.payload
            }
            func refused() -> Bool { frames.contains { $0.type == nak } }
            while true {
                _ = try pump(20) { reply() != nil || refused() }
                if let r = reply() { return r }
                if refused() { break }
                if dataAt > last { last = dataAt }
                if !stream && broken != brokenBefore && !port.inFrame { break }
                if ms(since: last) > 400 { break }
            }
            // A garbled frame (a Caps Lock press in the middle, say) makes the keyboard ignore everything
            // until the host pauses: without that pause every resend would be ignored too.
            if refused() || dataAt <= sentAt, isOpen { try idle(Self.frameGap) }
            if stream { return nil } // the caller asks for what is still missing
        }
        return nil
    }

    /// Opens a session, or finds the one still open. base: the lock state macOS wants shown.
    private func sync(base: UInt8) throws -> Bool {
        for _ in 0..<3 {
            // An acknowledgement with the session bit means a session is open. If one without it came first,
            // this handshake just opened it (left-over steps can complete it early) and its decoder is fresh;
            // if not, it is one left from before and may hold half a frame: wait until it drops that.
            var closedSeen = false
            if led != base {
                let ok = try put(base, data: false, timeout: 300) // shows the real state if the keyboard is idle
                if ok && !isOpen { closedSeen = true }
                if anyOpen {
                    try idle(Self.frameGap)
                    isOpen = true
                    return true
                }
            }
            let steps = wakes ? Tunnel.wakingSteps : Tunnel.checkingSteps
            var i = 0
            while i < 3 {
                let ok = try put(led ^ steps[i], data: false, timeout: 1500)
                if i < 2 && anyOpen {
                    if !(ok && isOpen && closedSeen) { try idle(Self.frameGap) }
                    isOpen = true
                    return true
                }
                guard ok else { break }
                closedSeen = true
                i += 1
            }
            if i == 0 && !wakes { throw DeviceError.asleep } // and we are not to wake it
            if i == 3 && isOpen { return true }
            try idle(Self.sessionGone) // whatever it is doing, let it time out
        }
        return false
    }

    // MARK: Symbols

    /// Writes one symbol and waits for its acknowledgement.
    private func put(_ value: UInt8, data: Bool, timeout: Int) throws -> Bool {
        led = value
        wantEcho = Tunnel.echo(value, wideData: data && port.wide)
        acked = false
        anyOpen = false
        try port.write(value)
        return try pump(timeout) { acked }
    }

    private func idle(_ milliseconds: Int) throws { _ = try pump(milliseconds) { false } }

    /// Handles what the keyboard sends until `done` holds or the time is up.
    private func pump(_ milliseconds: Int, until done: () -> Bool) throws -> Bool {
        let deadline = DispatchTime.now() + .milliseconds(milliseconds)
        while true {
            if done() { return true }
            let now = DispatchTime.now()
            guard now < deadline else { return false }
            guard port.isAlive else { throw DeviceError.notConnected }
            let event = port.next(before: min(deadline, now + .milliseconds(20)))
            let symbols = port.dataSymbols
            if symbols != dataSeen {
                dataSeen = symbols
                dataAt = .now()
            }
            if let event { handle(event) }
        }
    }

    private func handle(_ event: TunnelEvent) {
        switch event {
        case let .ack(open, echo): // acknowledgements go by their echo
            if open { anyOpen = true }
            if !acked && echo == wantEcho {
                acked = true
                isOpen = open
                talked = .now()
            }
        case let .frame(type, payload):
            talked = .now()
            if type == Tunnel.FrameType.chunk.rawValue {
                guard reading, payload.count > 3 else { return }
                let at = Int(payload[1]) << 8 | Int(payload[2])
                for (i, byte) in payload.dropFirst(3).enumerated() {
                    let k = at + i - readOffset
                    if k >= 0 && k < readBuffer.count {
                        readBuffer[k] = byte
                        if !readGot[k] { readCount += 1 }
                        readGot[k] = true
                    }
                }
                progress?(readCount, readBuffer.count)
            } else if frames.count < 16 {
                frames.append((type, payload))
            }
        case .broken:
            broken += 1
        }
    }

    private func ms(since t: DispatchTime) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds &- t.uptimeNanoseconds) / 1_000_000)
    }
}
