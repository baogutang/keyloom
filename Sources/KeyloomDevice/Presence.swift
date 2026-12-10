import Foundation
import IOKit
import IOKit.hid
import KeyloomCore

/// Which Kick75 interfaces macOS can see right now. Reads the device registry only:
/// no keyboard is opened and no permission is needed.
public enum Presence {
    public static func link() -> KeyboardLink {
        var ids: Set<Int> = []
        eachNuPhyInterface { service in
            if let id = number(service, kIOHIDProductIDKey) { ids.insert(id) }
        }
        if ids.contains(Kick75.wiredProductID) { return .wired }
        if ids.contains(Kick75.bluetoothProductID) { return .bluetooth }
        if ids.contains(Kick75.receiverProductID) { return .receiver }
        return .none
    }

    /// The name the keyboard uses over Bluetooth, if it is connected that way.
    public static func bluetoothName() -> String? {
        var name: String?
        eachNuPhyInterface { service in
            guard name == nil, number(service, kIOHIDProductIDKey) == Kick75.bluetoothProductID else { return }
            name = IORegistryEntryCreateCFProperty(service, kIOHIDProductKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
        }
        return name
    }

    static func settingsService() -> io_service_t? {
        var found: io_service_t?
        eachNuPhyInterface { service in
            guard found == nil,
                  number(service, kIOHIDProductIDKey) == Kick75.wiredProductID,
                  number(service, kIOHIDPrimaryUsagePageKey) == 0xFF60,
                  number(service, kIOHIDPrimaryUsageKey) == 0x61 else { return }
            IOObjectRetain(service)
            found = service
        }
        return found
    }

    static func eachNuPhyInterface(_ body: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            if number(service, kIOHIDVendorIDKey) == Kick75.vendorID { body(service) }
            IOObjectRelease(service)
        }
    }

    static func number(_ service: io_service_t, _ key: String) -> Int? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
    }
}

/// Calls back on the main queue whenever a HID device appears or goes away.
public final class PresenceMonitor {
    private let port: IONotificationPortRef
    private var iterators: [io_iterator_t] = []
    private final class Box { let changed: () -> Void; init(_ c: @escaping () -> Void) { changed = c } }
    private let box: Box

    public init(_ changed: @escaping () -> Void) {
        port = IONotificationPortCreate(kIOMainPortDefault)
        box = Box(changed)
        IONotificationPortSetDispatchQueue(port, .main)
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            // Only NuPhy devices: a mouse or headset coming and going is no reason to look.
            let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
            matching[kIOHIDVendorIDKey] = Kick75.vendorID
            let result = IOServiceAddMatchingNotification(port, kind, matching, { context, iterator in
                PresenceMonitor.drain(iterator)
                if let context { Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().changed() }
            }, Unmanaged.passUnretained(box).toOpaque(), &iterator)
            if result == KERN_SUCCESS {
                Self.drain(iterator)
                iterators.append(iterator)
            }
        }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(port)
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let s = IOIteratorNext(iterator), s != 0 { IOObjectRelease(s) }
    }
}
