import Foundation
import IOKit
import IOKit.hid
import KeyloomCore

/// The Kick75's own keyboard interface over the 2.4G receiver or Bluetooth. Keyloom writes its LED byte
/// and reads the reserved byte of its boot reports. Every other byte of a report is dropped unread, so no
/// keystroke is ever seen or kept. Opening a keyboard interface needs Input Monitoring.
final class WirelessPort: @unchecked Sendable {
    enum Event: Sendable {
        case ack(open: Bool, echo: UInt8)
        case frame(type: UInt8, payload: [UInt8])
        case broken(type: UInt8)
    }

    let link: KeyboardLink
    /// Over Bluetooth all eight LED bits reach the keyboard; over 2.4G only three.
    let wide: Bool

    private let device: IOHIDDevice
    private let ledReportID: Int
    private let callbacks = DispatchQueue(label: "cn.niko.Keyloom.wireless.callbacks")
    private let lock = NSLock()
    private var decoder = UplinkDecoder()
    private var inbox: [Event] = []
    private let arrived = DispatchSemaphore(value: 0)
    private let buffer: UnsafeMutablePointer<UInt8>
    private let bufferSize: Int
    private let cancelled = DispatchSemaphore(value: 0)
    private var isOpen = true
    private let onStatus: @Sendable (KeyboardStatus) -> Void

    /// Status pushed by the keyboard goes to `onStatus`, on a private queue; everything else waits for `next`.
    init(link: KeyboardLink, onStatus: @escaping @Sendable (KeyboardStatus) -> Void) throws {
        guard let (service, reportID) = Self.find(link) else { throw DeviceError.notConnected }
        defer { IOObjectRelease(service) }
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { throw DeviceError.notConnected }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if result == kIOReturnNotPermitted { throw DeviceError.needsInputMonitoring }
        guard result == kIOReturnSuccess else { throw DeviceError.openFailed(result) }
        self.link = link
        self.wide = link == .bluetooth
        self.device = device
        self.ledReportID = reportID
        self.onStatus = onStatus
        bufferSize = max((IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int) ?? 0, 16)
        buffer = .allocate(capacity: bufferSize)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, bufferSize, { context, _, _, _, reportID, report, length in
            guard let context else { return }
            // Only the reserved byte of the boot report is read: [modifiers, reserved, keys...], with the
            // report ID in front over Bluetooth.
            let byte: UInt8
            if reportID == 0, length == 8 {
                byte = report[1]
            } else if reportID == 1, length == 9, report[0] == 1 {
                byte = report[2]
            } else {
                return
            }
            Unmanaged<WirelessPort>.fromOpaque(context).takeUnretainedValue().received(byte)
        }, context)
        let done = cancelled
        IOHIDDeviceSetDispatchQueue(device, callbacks)
        IOHIDDeviceSetCancelHandler(device) { done.signal() }
        IOHIDDeviceActivate(device)
    }

    deinit { close() }

    func close() {
        lock.lock()
        guard isOpen else { return lock.unlock() }
        isOpen = false
        lock.unlock()
        IOHIDDeviceCancel(device)
        _ = cancelled.wait(timeout: .now() + 1)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        buffer.deallocate()
    }

    var isAlive: Bool { lock.withLock { isOpen } }

    /// Writes the keyboard LED output report.
    func write(_ value: UInt8) throws {
        let bytes: [UInt8] = ledReportID == 0 ? [value] : [UInt8(ledReportID), value]
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(ledReportID), bytes, bytes.count)
        if result == kIOReturnNoDevice || result == kIOReturnNotAttached || result == kIOReturnAborted { throw DeviceError.notConnected }
        guard result == kIOReturnSuccess else { throw DeviceError.openFailed(result) }
    }

    /// The next acknowledgement or frame, or nil when none came before `deadline`.
    func next(before deadline: DispatchTime) -> Event? {
        guard arrived.wait(timeout: deadline) == .success else { return nil }
        return lock.withLock { inbox.isEmpty ? nil : inbox.removeFirst() }
    }

    func clear() {
        while arrived.wait(timeout: .now()) == .success {}
        lock.withLock { inbox.removeAll() }
    }

    /// Grows with every new data symbol: while it does, a frame is still coming.
    var dataSymbols: Int { lock.withLock { decoder.dataSymbols } }
    var inFrame: Bool { lock.withLock { decoder.inFrame } }

    private func received(_ byte: UInt8) {
        var status: [KeyboardStatus] = []
        var queued = 0
        lock.withLock {
            for e in decoder.feed(byte) {
                switch e {
                case let .frame(type, payload) where type == Tunnel.FrameType.status.rawValue:
                    if let s = KeyboardStatus(payload) { status.append(s) }
                case let .frame(type, payload):
                    inbox.append(.frame(type: type, payload: payload))
                    queued += 1
                case let .ack(open, echo):
                    inbox.append(.ack(open: open, echo: echo))
                    queued += 1
                case let .broken(type):
                    inbox.append(.broken(type: type))
                    queued += 1
                }
            }
            if inbox.count > 256 { // nobody is reading: keep the newest
                inbox.removeFirst(inbox.count - 256)
            }
        }
        for _ in 0..<queued { arrived.signal() }
        status.forEach(onStatus)
    }

    // MARK: Finding the interface

    /// The keyboard interface whose LED output report reaches the keyboard: report 0 of the receiver's
    /// boot keyboard interface, report 1 over Bluetooth.
    static func find(_ link: KeyboardLink) -> (io_service_t, Int)? {
        let product: Int, wantedID: Int
        switch link {
        case .receiver: (product, wantedID) = (Kick75.receiverProductID, 0)
        case .bluetooth: (product, wantedID) = (Kick75.bluetoothProductID, 1)
        default: return nil
        }
        var found: (io_service_t, Int)?
        Presence.eachNuPhyInterface { service in
            guard found == nil, Presence.number(service, kIOHIDProductIDKey) == product,
                  Presence.number(service, kIOHIDPrimaryUsagePageKey) == 0x01,
                  Presence.number(service, kIOHIDPrimaryUsageKey) == 0x06,
                  let data = IORegistryEntryCreateCFProperty(service, kIOHIDReportDescriptorKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
                  ledReportIDs([UInt8](data)).contains(wantedID) else { return }
            IOObjectRetain(service)
            found = (service, wantedID)
        }
        return found
    }

    /// Report IDs of the Output items declared under the LED usage page, read from the report descriptor
    /// because macOS hides a keyboard's elements until it is opened.
    static func ledReportIDs(_ descriptor: [UInt8]) -> Set<Int> {
        var i = 0, page = 0, reportID = 0
        var out = Set<Int>()
        while i < descriptor.count {
            let b = descriptor[i]
            if b == 0xFE, i + 1 < descriptor.count { // long item
                i += 3 + Int(descriptor[i + 1])
                continue
            }
            let size = [0, 1, 2, 4][Int(b & 3)]
            var v = 0
            for k in 0..<size where i + 1 + k < descriptor.count { v |= Int(descriptor[i + 1 + k]) << (8 * k) }
            switch b & 0xFC {
            case 0x04: page = v // Usage Page
            case 0x84: reportID = v // Report ID
            case 0x90: if page == 0x08 { out.insert(reportID) } // Output
            default: break
            }
            i += 1 + size
        }
        return out
    }
}
