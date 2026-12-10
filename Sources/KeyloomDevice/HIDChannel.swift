import Foundation
import IOKit
import IOKit.hid
import KeyloomCore

public enum DeviceError: Error, Equatable {
    case notConnected, openFailed(Int32), noReply, refused, unexpectedDevice, verifyFailed, forbiddenKey, needsInputMonitoring, asleep
}

extension DeviceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notConnected: "键盘没连上。打开键盘，用线、2.4G 接收器或蓝牙连上 Mac 后再试。"
        case .openFailed: "打不开键盘。关掉 VIA 等改键软件后再试。"
        case .noReply: "键盘没反应。按一下键盘任意键再试；还不行就把线或接收器拔下再插上。"
        case .refused: "键盘不支持这个操作。"
        case .unexpectedDevice: "这不是 Keyloom 支持的 Kick75。"
        case .verifyFailed: "写进去的内容和读回来的不一样，已停止。"
        case .forbiddenKey: "这个按键功能有风险，Keyloom 不会写进键盘。"
        case .needsInputMonitoring: "要在“系统设置 → 隐私与安全性 → 输入监控”里打开 Keyloom，才能无线连接键盘。"
        case .asleep: "键盘在休眠，或者还在用原厂固件。按一下键盘任意键再试。"
        }
    }
}

/// One open VIA interface. Calls block, so use it only from `SettingsChannel`'s queue.
final class HIDChannel {
    private let device: IOHIDDevice
    private let inbox = Mailbox<[UInt8]>(limit: 64)
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private let cancelled = DispatchSemaphore(value: 0)
    private let callbacks = DispatchQueue(label: "cn.niko.Keyloom.hid.callbacks")
    private var isOpen = true
    private let gone = Gone()
    private final class Gone: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    init(service: io_service_t) throws {
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { throw DeviceError.notConnected }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            buffer.deallocate()
            throw DeviceError.openFailed(result)
        }
        self.device = device
        let context = Unmanaged.passUnretained(inbox).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { context, _, _, _, _, report, length in
            guard let context else { return }
            Unmanaged<Mailbox<[UInt8]>>.fromOpaque(context).takeUnretainedValue()
                .put([Array(UnsafeBufferPointer(start: report, count: length))])
        }, context)
        IOHIDDeviceRegisterRemovalCallback(device, { context, _, _ in
            guard let context else { return }
            Unmanaged<Gone>.fromOpaque(context).takeUnretainedValue().set()
        }, Unmanaged.passUnretained(gone).toOpaque())
        let done = cancelled
        IOHIDDeviceSetDispatchQueue(device, callbacks)
        IOHIDDeviceSetCancelHandler(device) { done.signal() }
        IOHIDDeviceActivate(device)
    }

    deinit { close() }

    func close() {
        guard isOpen else { return }
        isOpen = false
        IOHIDDeviceCancel(device)
        let cancelledInTime = cancelled.wait(timeout: .now() + 1) == .success // else a late report may still land
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if cancelledInTime { buffer.deallocate() }
    }

    /// Open, and the device still there.
    var isAlive: Bool { isOpen && !gone.isSet }

    func send(_ request: VIARequest) throws -> [UInt8] {
        var out = request.bytes
        out += Array(repeating: 0, count: 32 - out.count)
        for _ in 0..<3 {
            inbox.clear()
            let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, out, out.count)
            if result == kIOReturnNoDevice || result == kIOReturnNotAttached { throw DeviceError.notConnected }
            guard result == kIOReturnSuccess else { continue }
            let deadline = DispatchTime.now() + .milliseconds(400)
            while let reply = inbox.take(before: deadline) {
                switch request.match(reply) {
                case .answer: return reply
                case .refused: throw DeviceError.refused
                case .unrelated: continue
                }
            }
        }
        throw DeviceError.noReply
    }
}
