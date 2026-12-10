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
        case .notConnected: "键盘没有插线。插上线后再试。"
        case .openFailed: "打不开键盘。关掉 VIA 等改键软件后再试。"
        case .noReply: "键盘没有回应。拔下线再插上试试。"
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
    private final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var reports: [[UInt8]] = []
        private let arrived = DispatchSemaphore(value: 0)

        func put(_ report: [UInt8]) {
            lock.withLock { reports.append(report) }
            arrived.signal()
        }

        func take(before deadline: DispatchTime) -> [UInt8]? {
            guard arrived.wait(timeout: deadline) == .success else { return nil }
            return lock.withLock { reports.isEmpty ? nil : reports.removeFirst() }
        }

        func clear() {
            while arrived.wait(timeout: .now()) == .success {}
            lock.withLock { reports.removeAll() }
        }
    }

    private let device: IOHIDDevice
    private let inbox = Inbox()
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private let cancelled = DispatchSemaphore(value: 0)
    private let callbacks = DispatchQueue(label: "cn.niko.Keyloom.hid.callbacks")
    private var isOpen = true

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
            Unmanaged<Inbox>.fromOpaque(context).takeUnretainedValue()
                .put(Array(UnsafeBufferPointer(start: report, count: length)))
        }, context)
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
        _ = cancelled.wait(timeout: .now() + 1)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        buffer.deallocate()
    }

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
