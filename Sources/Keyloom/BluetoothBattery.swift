import CoreBluetooth
import Foundation
import KeyloomCore

/// Reads the standard battery level of the Kick75 that macOS is already connected to.
final class BluetoothBattery: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Access { case allowed, asking, denied, off }

    private static let battery = CBUUID(string: "180F"), level = CBUUID(string: "2A19")
    private static let info = CBUUID(string: "180A"), pnp = CBUUID(string: "2A50")
    private static let hid = CBUUID(string: "1812")

    private let onPercent: (Int) -> Void
    private let onAccess: (Access) -> Void
    private var central: CBCentralManager?
    private var candidates: [CBPeripheral] = []
    /// Devices whose own hardware ID says they are something else.
    private var others: Set<UUID> = []
    private var levels: [UUID: CBCharacteristic] = [:]
    private var confirmed: CBPeripheral?
    private var timer: Timer?

    init(onPercent: @escaping (Int) -> Void, onAccess: @escaping (Access) -> Void) {
        self.onPercent = onPercent
        self.onAccess = onAccess
    }

    private func reportAccess() {
        let access: Access = switch CBManager.authorization {
        case .notDetermined: .asking
        case .denied, .restricted: .denied
        default: central?.state == .poweredOff ? .off : .allowed
        }
        onAccess(access)
    }

    func start() {
        if central == nil { central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
        else { look() }
        reportAccess()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer?.tolerance = 10
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for p in candidates { central?.cancelPeripheralConnection(p) }
        candidates = []
        others = []
        levels = [:]
        confirmed = nil
    }

    private func poll() {
        reportAccess()
        if let confirmed, let level = levels[confirmed.identifier], confirmed.state == .connected {
            confirmed.readValue(for: level)
        } else {
            look()
        }
    }

    private func look() {
        guard let central, central.state == .poweredOn, confirmed?.state != .connected else { return }
        confirmed = nil
        // The name macOS shows can be changed by the user, so go by the hardware ID read after connecting.
        candidates = central.retrieveConnectedPeripherals(withServices: [Self.battery, Self.hid]).filter { !others.contains($0.identifier) }
        Self.log("look: \(candidates.map { $0.name ?? "?" })")
        for p in candidates {
            p.delegate = self
            central.connect(p)
        }
    }

    /// Only with KEYLOOM_BT_LOG=<file>, for finding out why no battery level arrives.
    private static func log(_ line: String) {
        guard let path = ProcessInfo.processInfo.environment["KEYLOOM_BT_LOG"] else { return }
        let text = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "") + "\(Date().formatted(.iso8601)) \(line)\n"
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Self.log("state \(central.state.rawValue), permission \(CBManager.authorization.rawValue)")
        reportAccess()
        if timer != nil { look() }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([Self.battery, Self.info])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        Self.log("connect failed: \(p.name ?? "?") \(error?.localizedDescription ?? "")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        levels[p.identifier] = nil
        if p === confirmed { confirmed = nil }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        Self.log("services of \(p.name ?? "?"): \(p.services?.map(\.uuid.uuidString) ?? []) \(error?.localizedDescription ?? "")")
        for s in p.services ?? [] { p.discoverCharacteristics(s.uuid == Self.battery ? [Self.level] : [Self.pnp], for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == Self.pnp { p.readValue(for: c) }
            if c.uuid == Self.level {
                levels[p.identifier] = c
                if p === confirmed { readLevel(of: p) }
            }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        Self.log("value \(c.uuid.uuidString) of \(p.name ?? "?"): \(c.value.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "-") \(error?.localizedDescription ?? "")")
        guard error == nil, let data = c.value else { return }
        if c.uuid == Self.pnp, data.count >= 5 {
            let vendor = Int(data[1]) | Int(data[2]) << 8, product = Int(data[3]) | Int(data[4]) << 8
            if vendor == Kick75.vendorID, product == Kick75.bluetoothProductID {
                confirmed = p
                readLevel(of: p)
            } else {
                others.insert(p.identifier)
                levels[p.identifier] = nil
                candidates.removeAll { $0 === p }
                central?.cancelPeripheralConnection(p)
            }
        } else if c.uuid == Self.level, p === confirmed, let percent = data.first, percent <= 100 {
            onPercent(Int(percent))
        }
    }

    private func readLevel(of p: CBPeripheral) {
        guard let level = levels[p.identifier] else { return }
        p.readValue(for: level)
        if level.properties.contains(.notify) { p.setNotifyValue(true, for: level) }
    }
}
