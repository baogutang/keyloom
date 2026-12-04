import Foundation

/// On-screen imitation of the keyboard's light effects, using the same 0–255 arithmetic as the firmware.
public struct EffectPreview: Sendable {
    public struct HSV: Equatable, Sendable {
        public var h: Double
        public var s: Double
        public var v: Double
    }

    /// LED spots in firmware units: x 0...224, y 0...64.
    private let points: [(x: Double, y: Double)]

    public init(points: [(x: Double, y: Double)]) { self.points = points }

    public static let keyboard = EffectPreview(points: PhysicalLayout.keys.map {
        (($0.x + $0.width / 2) / PhysicalLayout.width * 224, ($0.y + 0.5) / PhysicalLayout.height * 64)
    })

    public func colors(_ l: Lighting, at ms: Double) -> [HSV] {
        let hits = LightEffect.named(l.effect).family == .typing ? recentHits(l, ms) : []
        return points.indices.map { color(l, $0, ms, hits) }
    }

    private struct Hit { var index: Int; var age: Double }

    /// Pretend typing, so reactive effects have something to react to.
    private func recentHits(_ l: Lighting, _ ms: Double) -> [Hit] {
        let gap = 340.0
        let n = Int(ms / gap)
        return (0..<8).compactMap { back in
            guard n - back >= 0 else { return nil }
            return Hit(index: Self.hash(n - back) % points.count, age: ms - Double(n - back) * gap)
        }
    }

    private func color(_ l: Lighting, _ i: Int, _ ms: Double, _ hits: [Hit]) -> HSV {
        let (x, y) = points[i]
        let dx = x - 112, dy = y - 32
        let h = Double(l.hue), s = Double(l.saturation), v = Double(l.brightness), speed = Double(l.speed)
        func time(_ divisor: Double) -> Double { Self.wrap(ms * (speed / divisor + 1) / 256) }
        let angle = Self.wrap(atan2(dy, dx) / (2 * .pi) * 256)
        let dist = (dx * dx + dy * dy).squareRoot()
        func hsv(_ h: Double, _ s: Double, _ v: Double) -> HSV {
            HSV(h: Self.wrap(h) / 255, s: min(255, max(0, s)) / 255, v: min(255, max(0, v)) / 255)
        }
        func beacon(_ a: Double, _ b: Double) -> Double {
            let t = time(4) / 256 * 2 * .pi
            return h + a * cos(t) + b * sin(t)
        }
        func band(_ full: Double) -> Double { max(0, full - abs(x * 228 / 256 + 28 - time(4)) * 8) }
        func wave(_ phase: Double) -> Double { abs(Self.sin8(phase) - 128) * 2 / 255 }

        switch l.effect {
        case 0: return hsv(h, s, 0)
        case 1: return hsv(h, s, v)
        case 2: return hsv(h + speed / 4 * y / 32, s, v)
        case 3: return hsv(h + speed / 4 * x / 32, s, v)
        case 4: return hsv(h, s, v * wave(time(8)))
        case 5: return hsv(h, band(s), v)
        case 6: return hsv(h, s, band(v))
        case 7: return hsv(h, Self.wrap(s - time(2) - angle * 3) * s / 255, v)
        case 8: return hsv(h, s, Self.wrap(v - time(2) - angle * 3) * v / 255)
        case 9: return hsv(h, Self.wrap(s + dist - time(2) - angle) * s / 255, v)
        case 10: return hsv(h, s, Self.wrap(v + dist - time(2) - angle) * v / 255)
        case 11: return hsv(time(4), s, v)
        case 12: return hsv(x - time(4), s, v)
        case 13: return hsv(y - time(4), s, v)
        case 14: return hsv(h + abs(dy) + (x - time(4)), s, v)
        case 15: return hsv(1.5 * dist + time(2), s, v)
        case 16:
            let ddx = 56 - abs(dx)
            return hsv(3 * (ddx * ddx + dy * dy).squareRoot() + time(2), s, v)
        case 17: return hsv(angle + time(2), s, v)
        case 18: return hsv(dist - time(2) - angle, s, v)
        case 19: return hsv(beacon(dy, dx), s, v)
        case 20: return hsv(beacon(dy * 2, dx * 2), s, v)
        case 21: return hsv(beacon(dy * 3, (56 - abs(dx)) * 3), s, v)
        case 22, 23:
            let step = Int(ms / 900) + Self.hash(i &* 31) % 5
            let r = Self.hash(i &* 7919 &+ step / 5 &* 104_729 &+ (Self.hash(i) + Int(ms / 400)) / 9)
            return l.effect == 23 ? hsv(Double(r % 256), 127 + Double(r / 256 % 128), v) : hsv(h + Double(r % 64), s, v)
        case 24: return hsv(h + 12 * wave(time(8)), s, v)
        case 25: return hsv(h + 12 * abs(Self.sin8(time(8)) + x - 128) / 128, s, v)
        case 26: return hsv(h + 24 * abs(x - time(4)) / 128, s, v)
        case 27:
            let heat = hits.reduce(0.0) { $0 + glow(i, $1, reach: 34, life: 2600) }
            return hsv(170 * (1 - min(1, heat)), 255, v * min(1, heat * 3))
        case 28:
            let column = Int(x / 14)
            let head = Self.wrap(ms / 12 + Double(Self.hash(column) % 256)) / 256 * 110
            let behind = head - y
            return hsv(85, behind < 5 && behind >= 0 ? 60 : 255, behind < 0 ? 0 : v * max(0, 1 - behind / 46))
        case 29: return reactive(i, hits, 1, hsv(h, s, v), rest: hsv(h + 40, s * 0.5, v * 0.5))
        case 30: return reactive(i, hits, 1, hsv(h, s, v), rest: hsv(h, s, 0))
        case 31, 32: return reactive(i, hits, l.effect == 31 ? 28 : 34, hsv(h, s, v), rest: hsv(h, s, 0))
        case 33, 34, 35, 36:
            let cross = l.effect < 35
            let best = hits.map { hit -> Double in
                let p = points[hit.index]
                let a = abs(x - p.x), b = abs(y - p.y)
                let off = cross ? min(a, b * 1.4) : abs(a - b)
                return off < 8 ? max(0, 1 - (a + b) / 120) * fade(hit, 900) : 0
            }.max() ?? 0
            return hsv(h, s, v * best)
        case 37, 38, 39, 40:
            let best = hits.prefix(l.effect.isMultiple(of: 2) ? 5 : 1).map { hit -> (Double, Double) in
                let p = points[hit.index]
                let d = ((x - p.x) * (x - p.x) + (y - p.y) * (y - p.y)).squareRoot()
                let edge = hit.age / 6 - d
                return (edge >= 0 ? max(0, 1 - edge / 90) : 0, d)
            }.max { $0.0 < $1.0 } ?? (0, 0)
            return hsv(l.effect < 39 ? h + best.1 * 1.5 : h, s, v * best.0)
        case 41: return hsv(h, s, Self.gameKeys.contains(PhysicalLayout.keys[min(i, PhysicalLayout.keys.count - 1)].legend) ? v : v * 0.08)
        case 42: return hsv(h, s, ["F", "J"].contains(PhysicalLayout.keys[min(i, PhysicalLayout.keys.count - 1)].legend) ? v : v * 0.08)
        default: return hsv(h, s, v)
        }
    }

    private static let gameKeys: Set<String> = ["W", "A", "S", "D", "↑", "↓", "←", "→", "空格", "Esc"]

    private func fade(_ hit: Hit, _ life: Double) -> Double { max(0, 1 - hit.age / life) }

    private func glow(_ i: Int, _ hit: Hit, reach: Double, life: Double) -> Double {
        let p = points[hit.index], q = points[i]
        let d = ((q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)).squareRoot()
        return max(0, 1 - d / reach) * fade(hit, life)
    }

    private func reactive(_ i: Int, _ hits: [Hit], _ reach: Double, _ lit: HSV, rest: HSV) -> HSV {
        let amount = hits.map { glow(i, $0, reach: reach, life: 900) }.max() ?? 0
        return HSV(h: lit.h + (rest.h - lit.h) * (1 - amount), s: rest.s + (lit.s - rest.s) * amount, v: rest.v + (lit.v - rest.v) * amount)
    }

    private static func sin8(_ t: Double) -> Double { 128 + 127 * sin(t / 256 * 2 * .pi) }

    private static func wrap(_ v: Double) -> Double {
        let m = v.truncatingRemainder(dividingBy: 256)
        return m < 0 ? m + 256 : m
    }

    private static func hash(_ n: Int) -> Int {
        var x = UInt64(bitPattern: Int64(n)) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((x ^ (x >> 31)) >> 33)
    }
}
