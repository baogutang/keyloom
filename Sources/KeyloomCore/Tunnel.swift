import Foundation

/// The link to a Kick75 with Keyloom firmware over 2.4G and Bluetooth, through standard HID reports
/// only: the host writes the keyboard LED byte, the keyboard answers in the boot report's reserved byte.
/// The protocol is described at the top of the firmware's keyloom.c; this is the host's half.
public enum Tunnel {
    public static let protocolVersion: UInt8 = 1

    public enum Command: UInt8, Sendable { case via = 1, info, read, close }
    public enum FrameType: UInt8, Sendable { case reply = 1, chunk, status, nak }
    public enum Region: UInt8, Sendable { case keymap = 0, macros = 1 }

    /// Bytes of a region in one chunk, and the most chunks one read asks for.
    public static let chunkSize = 32
    public static let chunksPerRead = 32

    /// The first step of `wakingSteps` wakes a sleeping keyboard; `checkingSteps` only reaches one that is
    /// awake, so status checks never cut its sleep short.
    public static let wakingSteps: [UInt8] = [0x04, 0x01, 0x04]
    public static let checkingSteps: [UInt8] = [0x01, 0x04, 0x01]

    // MARK: Checks

    /// CRC-8, polynomial 0x07, starting at 0.
    public static func crc8(_ bytes: some Sequence<UInt8>) -> UInt8 {
        var crc: UInt8 = 0
        for b in bytes {
            crc ^= b
            for _ in 0..<8 { crc = crc & 0x80 != 0 ? (crc << 1) ^ 0x07 : crc << 1 }
        }
        return crc
    }

    /// CRC-16/CCITT-FALSE.
    public static func crc16(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in bytes {
            crc ^= UInt16(b) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }

    /// CRC-32 as zlib computes it; pass the result back in to continue.
    public static func crc32(_ bytes: some Sequence<UInt8>, _ start: UInt32 = 0) -> UInt32 {
        var crc = ~start
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }

    // MARK: Host to keyboard

    /// The LED values that carry one frame, in the order to write them, after `led`, the value written
    /// last. Over 2.4G only bits 0..2 get through; over Bluetooth (`wide`) all eight do.
    public static func symbols(_ payload: [UInt8], after led: UInt8, wide: Bool) -> [UInt8] {
        precondition(!payload.isEmpty && payload.count <= 42)
        var frame = [UInt8(payload.count)] + payload
        frame.append(crc8(frame))
        var out: [UInt8] = []
        var previous = led
        if wide {
            var acc: UInt32 = 0
            var count = 0
            func put(_ seven: UInt32) {
                previous = ((previous ^ 0x80) & 0x80) | UInt8(seven & 0x7F)
                out.append(previous)
            }
            for b in frame {
                acc |= UInt32(b) << count
                count += 8
                while count >= 7 {
                    put(acc)
                    acc >>= 7
                    count -= 7
                }
            }
            if count > 0 { put(acc) }
        } else {
            previous &= 0x07
            for b in frame {
                for digit in [b % 7, (b / 7) % 7, b / 49] {
                    previous = (previous &+ 1 &+ digit) & 0x07
                    out.append(previous)
                }
            }
        }
        return out
    }

    /// What the keyboard puts in its acknowledgement of `value`. Data over Bluetooth echoes bits 0, 1
    /// and the flipping bit 7; everything else echoes bits 0..2.
    public static func echo(_ value: UInt8, wideData: Bool) -> UInt8 {
        wideData ? (value & 0x03) | ((value >> 5) & 0x04) : value & 0x07
    }

    // MARK: Requests

    public static func viaRequest(_ bytes: [UInt8]) -> [UInt8] { [Command.via.rawValue] + bytes }
    public static let infoRequest: [UInt8] = [Command.info.rawValue]

    /// Reads up to `chunksPerRead` chunks from `offset`; `chunks` picks which, bit i for chunk i.
    public static func readRequest(_ region: Region, offset: Int, count: Int, chunks: UInt32? = nil) -> [UInt8] {
        precondition(count > 0 && count <= chunkSize * chunksPerRead)
        var out = [Command.read.rawValue, region.rawValue, UInt8(offset >> 8), UInt8(offset & 0xFF),
                   UInt8(count >> 8), UInt8(count & 0xFF)]
        if let chunks { out += [UInt8(chunks >> 24), UInt8((chunks >> 16) & 0xFF), UInt8((chunks >> 8) & 0xFF), UInt8(chunks & 0xFF)] }
        return out
    }

    /// Ends the session; the keyboard shows `locks` (the real Num, Caps and Scroll Lock state) from now on.
    public static func closeRequest(locks: UInt8) -> [UInt8] { [Command.close.rawValue, locks & 0x07] }
}

// MARK: - Keyboard to host

/// Turns the reserved bytes of the keyboard's reports, in the order they came, into acknowledgements and
/// frames. Rebuilds one lost data symbol in each group of seven from the group's parity.
public struct UplinkDecoder: Sendable {
    public enum Event: Equatable, Sendable {
        case ack(open: Bool, echo: UInt8)
        case frame(type: UInt8, payload: [UInt8])
        /// A frame of this type that lost too much, or failed its check.
        case broken(type: UInt8)
    }

    public private(set) var duplicates = 0
    public private(set) var gaps = 0
    public private(set) var repaired = 0
    public private(set) var brokenFrames = 0
    /// Counts new data symbols: while it grows, a frame is still coming.
    public private(set) var dataSymbols = 0
    /// A frame is being put together.
    public var inFrame: Bool { collecting }

    private var collecting = false
    private var type: UInt8 = 0
    private var lastSeq: UInt8 = 0
    private var bits: UInt16 = 0
    private var bitCount = 0
    private var bytes: [UInt8] = [] // n, payload, check
    private var group = [UInt8](repeating: 0, count: 8)
    private var groupPos = 0
    private var groupMissing = -1
    private var groupSize = 7
    private var totalData = -1
    private var dataSeen = 0

    public init() {}

    public mutating func feed(_ u: UInt8) -> [Event] {
        guard u != 0 else { return [] }
        if u & 0xF0 == 0x10 { return [.ack(open: u & 0x08 != 0, echo: u & 0x07)] }
        if u & 0xE0 == 0x20 { return start(type: u & 0x0F) }
        let seq = u >> 6
        guard seq != 0 else { return [] }
        if seq == lastSeq {
            duplicates += 1
            return []
        }
        let next = lastSeq % 3 + 1
        let lost = seq == next ? 0 : seq == next % 3 + 1 ? 1 : 2
        lastSeq = seq
        dataSymbols += 1
        guard collecting else { return [] }
        if lost > 0 { gaps += 1 }
        if lost == 2 { return fail() }
        var events: [Event] = []
        if lost == 1 {
            if groupMissing >= 0 { return fail() }
            groupMissing = groupPos
            groupPos += 1
            if groupPos > groupSize { // it was the parity: the data is whole
                events += groupDone()
                guard collecting else { return events }
            }
        }
        group[groupPos] = u & 0x3F
        groupPos += 1
        if groupPos == groupSize + 1 {
            var x: UInt8 = 0
            for i in 0..<groupSize where i != groupMissing { x ^= group[i] }
            if groupMissing >= 0 {
                group[groupMissing] = x ^ group[groupSize]
                repaired += 1
            } else if x != group[groupSize] {
                return events + fail()
            }
            events += groupDone()
        }
        return events
    }

    private mutating func start(type t: UInt8) -> [Event] {
        var events: [Event] = []
        // A frame whose last parity was lost is still whole.
        if collecting, groupPos == groupSize, groupMissing < 0 { events += groupDone() }
        if collecting, !bytes.isEmpty || groupPos > 0 { events += fail() }
        collecting = true
        type = t
        lastSeq = 0
        bits = 0
        bitCount = 0
        bytes = []
        groupPos = 0
        groupMissing = -1
        groupSize = 7
        totalData = -1
        dataSeen = 0
        return events
    }

    private mutating func fail() -> [Event] {
        collecting = false
        brokenFrames += 1
        return [.broken(type: type)]
    }

    private mutating func groupDone() -> [Event] {
        for i in 0..<groupSize {
            bits = (bits << 6) | UInt16(group[i])
            bitCount += 6
            if bitCount >= 8 {
                bitCount -= 8
                bytes.append(UInt8(truncatingIfNeeded: bits >> UInt16(bitCount)))
                bits &= (1 << UInt16(bitCount)) - 1
                if bytes.count == 1 {
                    guard bytes[0] >= 2 else { return fail() }
                    totalData = (8 * (Int(bytes[0]) + 3) + 5) / 6
                }
            }
            dataSeen += 1
            if dataSeen == totalData {
                collecting = false
                let n = Int(bytes[0])
                let check = Tunnel.crc16([type] + bytes[0..<(n + 1)])
                guard bytes.count == n + 3, bytes[n + 1] == UInt8(check >> 8), bytes[n + 2] == UInt8(check & 0xFF) else {
                    return fail()
                }
                return [.frame(type: type, payload: Array(bytes[1...n]))]
            }
        }
        groupPos = 0
        groupMissing = -1
        groupSize = min(7, totalData - dataSeen)
        return []
    }
}

// MARK: - What the keyboard reports

/// The keyboard's own status: pushed after a key press when something changed, in every INFO reply, and
/// over the cable from VIA custom get, channel 0, value 0x40.
public struct KeyboardStatus: Equatable, Sendable, Codable {
    public enum Mode: Equatable, Sendable, Codable {
        case receiver, bluetooth(Int), cable, unknown(Int)
        init(_ raw: UInt8) {
            switch raw {
            case 0: self = .receiver
            case 1...3: self = .bluetooth(Int(raw))
            case 4: self = .cable
            default: self = .unknown(Int(raw))
            }
        }
        public var link: KeyboardLink {
            switch self {
            case .receiver: .receiver
            case .bluetooth: .bluetooth
            case .cable: .wired
            case .unknown: .none
            }
        }
    }

    public var mode: Mode
    /// The wireless link is up (always false on the cable).
    public var linked: Bool
    public var power: BatteryReading.Power
    /// The battery as the wireless module measured it; the firmware shows 100 whenever a cable is in.
    public var percent: Int?
    public var idle: Bool
    public var sleepEnabled: Bool
    public var computerAsleep: Bool
    public var usbActive: Bool
    public var watchdogResets: Int

    public static let size = 8

    public init?(_ b: some Collection<UInt8>) {
        let b = Array(b)
        guard b.count >= Self.size, b[0] == Tunnel.protocolVersion else { return nil }
        mode = Mode(b[1])
        linked = b[2] == 3
        let charge = b[3]
        power = charge == 0x03 ? .charging : charge & 0x01 != 0 ? .full : .battery
        let raw = b[4] <= 100 ? Int(b[4]) : nil
        let rounded = b[5] <= 100 ? Int(b[5]) : nil
        percent = power == .battery ? raw ?? rounded : raw
        // With the switch on the cable the module's battery byte is not a reading (measured: 1 while charging).
        if mode == .cable { percent = nil }
        if power == .full { percent = 100 }
        idle = b[6] & 0x01 != 0
        sleepEnabled = b[6] & 0x02 != 0
        computerAsleep = b[6] & 0x04 != 0
        usbActive = b[6] & 0x10 != 0
        watchdogResets = Int(b[7])
    }
}

/// Diagnostics, in every INFO reply and over the cable.
public struct KeyboardDiagnostics: Equatable, Sendable, Codable {
    /// RCC CSR bits 31..24 at start-up: why the keyboard last started.
    public var resetFlags: UInt8
    /// Where the keyboard was when the watchdog last reset it (0: never).
    public var watchdogCrumb: UInt8
    public var uptime: Int

    public init?(_ b: some Collection<UInt8>) {
        let b = Array(b)
        guard b.count >= 8 else { return nil }
        resetFlags = b[0]
        watchdogCrumb = b[1]
        uptime = Int(b[2]) << 24 | Int(b[3]) << 16 | Int(b[4]) << 8 | Int(b[5])
    }
}

/// The INFO reply: what the keyboard holds, by size and checksum, so a cached copy can be trusted.
public struct KeyboardInfo: Equatable, Sendable {
    public var layers: Int
    public var rows: Int
    public var cols: Int
    public var macroCount: Int
    public var macroBytes: Int
    /// Bytes up to the end of the last macro; the rest of the macro space does not matter.
    public var macroBytesUsed: Int
    public var keymapCRC: UInt32
    public var macrosCRC: UInt32
    public var lighting: Lighting
    public var status: KeyboardStatus
    public var diagnostics: KeyboardDiagnostics

    public static let size = 38

    public init?(_ b: some Collection<UInt8>) {
        let b = Array(b)
        guard b.count >= Self.size, b[0] == Tunnel.protocolVersion,
              let status = KeyboardStatus(b[22..<30]), let diagnostics = KeyboardDiagnostics(b[30..<38]) else { return nil }
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) << 16 | UInt32(u16(i + 2)) }
        layers = Int(b[1])
        rows = Int(b[2])
        cols = Int(b[3])
        macroCount = Int(b[4])
        macroBytes = u16(5)
        macroBytesUsed = u16(7)
        keymapCRC = u32(9)
        macrosCRC = u32(13)
        lighting = Lighting(brightness: Int(b[17]), effect: Int(b[18]), speed: Int(b[19]), hue: Int(b[20]), saturation: Int(b[21]))
        self.status = status
        self.diagnostics = diagnostics
    }

    /// Bytes up to and including the terminator of the last macro, as the firmware counts them.
    public static func macroBytesUsed(_ macros: [UInt8], count: Int = Kick75.macroSlots) -> Int {
        var seen = 0
        for (i, b) in macros.enumerated() where b == 0 {
            seen += 1
            if seen == count { return i + 1 }
        }
        return macros.count
    }

    /// Whether `snapshot` is what the keyboard holds.
    public func matches(_ snapshot: KeyboardSnapshot) -> Bool {
        guard snapshot.macros.count == macroBytes else { return false }
        let used = Self.macroBytesUsed(snapshot.macros, count: macroCount)
        return used == macroBytesUsed && Tunnel.crc32(snapshot.keymapBytes) == keymapCRC
            && Tunnel.crc32(snapshot.macros[0..<used]) == macrosCRC
    }
}
