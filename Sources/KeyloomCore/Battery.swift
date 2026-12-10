import Foundation

public enum KeyboardLink: String, Sendable, Codable, CaseIterable {
    case wired, receiver, bluetooth, none

    public var name: String {
        switch self {
        case .wired: "有线"
        case .receiver: "2.4G"
        case .bluetooth: "蓝牙"
        case .none: "未连接"
        }
    }
}

public struct BatteryReading: Equatable, Sendable, Codable {
    public enum Power: String, Sendable, Codable { case battery, charging, full, unknown }
    public var percent: Int
    public var power: Power
    public var date: Date
    public init(percent: Int, power: Power, date: Date) {
        self.percent = percent
        self.power = power
        self.date = date
    }
}

/// Battery numbers come from voltage and jump around. Showing a median keeps the
/// menu bar calm while a real drop still gets through quickly.
public struct BatterySmoother: Sendable {
    private var samples: [Int] = []
    public private(set) var shown: Int?
    public init() {}

    public mutating func add(_ percent: Int) -> Int {
        let p = min(100, max(0, percent))
        samples = Array((samples + [p]).suffix(5))
        let median = samples.sorted()[samples.count / 2]
        guard let current = shown else {
            shown = median
            return median
        }
        let lowStreak = samples.suffix(3).count == 3 && samples.suffix(3).allSatisfy { $0 <= 20 }
        if lowStreak { shown = samples.suffix(3).sorted()[1] }
        else if abs(median - current) >= 2 || samples.suffix(3) == [median, median, median][...] { shown = median }
        return shown ?? median
    }

    public mutating func reset() { self = BatterySmoother() }
}

/// 20% and 10% are entered at once and left only after recovering 3 points, so the light doesn't flap.
public enum BatteryLevel: Int, Sendable, Comparable {
    case critical, low, medium, good
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    static func plain(_ p: Int) -> BatteryLevel { p <= 10 ? .critical : p <= 20 ? .low : p <= 50 ? .medium : .good }

    public static func next(after previous: BatteryLevel?, percent: Int) -> BatteryLevel {
        let now = plain(percent)
        guard let previous, now > previous else { return now }
        return max(previous, plain(percent - 3))
    }
}

public struct StatusLight: Equatable, Sendable {
    public enum Color: String, Sendable { case green, amber, orange, red, blue, gray }
    public enum Shape: String, Sendable { case dot, bolt, ring }
    public enum Motion: Equatable, Sendable { case steady, blink(period: Double), breathe(period: Double) }
    public var color: Color
    public var shape: Shape
    public var motion: Motion
}

/// Everything the menu bar and its panel show, decided in one place.
public struct StatusDisplay: Equatable, Sendable {
    public var link: KeyboardLink
    public var percent: Int?
    public var number: String
    public var isDimmed: Bool
    public var light: StatusLight
    public var state: String
    public var hint: String?
    public var updated: String

    public static let staleAfter: TimeInterval = 600
    /// Charging leaves no battery number to show; the app says the same.
    public static let chargingHint = "充电时读不到电量，拔线后会显示。"

    /// charging: the keyboard says it is charging but has no number to go with it.
    public static func make(link: KeyboardLink, reading: BatteryReading?, level: BatteryLevel?, now: Date, charging: Bool = false) -> StatusDisplay {
        guard link != .none else {
            return StatusDisplay(link: link, percent: nil, number: "—", isDimmed: true,
                                 light: StatusLight(color: .gray, shape: .ring, motion: .steady),
                                 state: "未连接", hint: "打开键盘，用线、2.4G 接收器或蓝牙连上 Mac。", updated: "—")
        }
        guard let reading else {
            if charging {
                return StatusDisplay(link: link, percent: nil, number: "—", isDimmed: false,
                                     light: StatusLight(color: .green, shape: .bolt, motion: .breathe(period: 2.4)),
                                     state: "充电中", hint: chargingHint, updated: "—")
            }
            return StatusDisplay(link: link, percent: nil, number: "—", isDimmed: false,
                                 light: StatusLight(color: .gray, shape: .dot, motion: .steady),
                                 state: "已连接", hint: "正在读电量，按一下键盘可更快更新。", updated: "—")
        }
        let age = max(0, now.timeIntervalSince(reading.date))
        if age > staleAfter {
            return StatusDisplay(link: link, percent: reading.percent, number: "\(reading.percent)%", isDimmed: true,
                                 light: StatusLight(color: .gray, shape: .dot, motion: .steady),
                                 state: "读数已旧", hint: "按一下键盘任意键，叫醒后会更新。", updated: ago(age))
        }
        let (light, state, hint) = look(reading, level ?? .plain(reading.percent))
        return StatusDisplay(link: link, percent: reading.percent, number: "\(reading.percent)%", isDimmed: false,
                             light: light, state: state, hint: hint, updated: ago(age))
    }

    private static func look(_ r: BatteryReading, _ level: BatteryLevel) -> (StatusLight, String, String?) {
        switch r.power {
        case .charging: return (StatusLight(color: .green, shape: .bolt, motion: .breathe(period: 2.4)), "充电中", nil)
        case .full: return (StatusLight(color: .green, shape: .dot, motion: .steady), "已充满", nil)
        case .battery, .unknown:
            switch level {
            case .good: return (StatusLight(color: .green, shape: .dot, motion: .steady), "电量充足", nil)
            case .medium: return (StatusLight(color: .amber, shape: .dot, motion: .steady), "电量一般", nil)
            case .low: return (StatusLight(color: .orange, shape: .dot, motion: .blink(period: 2)), "电量低", nil)
            case .critical: return (StatusLight(color: .red, shape: .dot, motion: .blink(period: 1)), "快没电了", "尽快充电。")
            }
        }
    }

    public static func ago(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        switch minutes {
        case ..<1: return "刚刚"
        case ..<60: return "\(minutes) 分钟前"
        case ..<1440: return "\(minutes / 60) 小时前"
        default: return "\(minutes / 1440) 天前"
        }
    }
}
