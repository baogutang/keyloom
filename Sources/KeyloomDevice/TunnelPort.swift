import Foundation
import KeyloomCore

/// What the uplink brings: acknowledgements and frames, in order.
enum TunnelEvent: Sendable {
    case ack(open: Bool, echo: UInt8)
    case frame(type: UInt8, payload: [UInt8])
    case broken(type: UInt8)
}

/// The keyboard end the tunnel talks through: the real keyboard interface, or a simulated keyboard in tests.
protocol TunnelPort: AnyObject {
    var link: KeyboardLink { get }
    /// Over Bluetooth all eight LED bits reach the keyboard; over 2.4G only three.
    var wide: Bool { get }
    /// Open, and the device still there.
    var isAlive: Bool { get }
    /// Writes the keyboard LED output report.
    func write(_ value: UInt8) throws
    /// The next acknowledgement or frame, or nil when none came before `deadline`.
    func next(before deadline: DispatchTime) -> TunnelEvent?
    func clear()
    /// Grows with every new data symbol: while it does, a frame is still coming.
    var dataSymbols: Int { get }
    var inFrame: Bool { get }
    func close()
}

/// Decodes the reserved byte of the keyboard's reports, as they arrive on any thread. Status goes to
/// `onStatus` at once; everything else waits for `next`.
final class UplinkReceiver: @unchecked Sendable {
    private let lock = NSLock()
    private var decoder = UplinkDecoder()
    private let inbox = Mailbox<TunnelEvent>(limit: 256)
    private let onStatus: @Sendable (KeyboardStatus) -> Void

    init(onStatus: @escaping @Sendable (KeyboardStatus) -> Void) { self.onStatus = onStatus }

    func received(_ byte: UInt8) {
        var status: [KeyboardStatus] = []
        var events: [TunnelEvent] = []
        lock.withLock {
            for e in decoder.feed(byte) {
                switch e {
                case let .frame(type, payload) where type == Tunnel.FrameType.status.rawValue:
                    if let s = KeyboardStatus(payload) { status.append(s) }
                case let .frame(type, payload): events.append(.frame(type: type, payload: payload))
                case let .ack(open, echo): events.append(.ack(open: open, echo: echo))
                case let .broken(type): events.append(.broken(type: type))
                }
            }
        }
        inbox.put(events)
        status.forEach(onStatus)
    }

    func next(before deadline: DispatchTime) -> TunnelEvent? { inbox.take(before: deadline) }
    func clear() { inbox.clear() }
    var dataSymbols: Int { lock.withLock { decoder.dataSymbols } }
    var inFrame: Bool { lock.withLock { decoder.inFrame } }
}
