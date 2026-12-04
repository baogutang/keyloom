import Foundation

/// Matrix position of a key as the firmware numbers it.
public struct KeyPosition: Hashable, Sendable {
    public let row: Int
    public let col: Int
    public init(_ row: Int, _ col: Int) {
        self.row = row
        self.col = col
    }
}

public enum Kick75 {
    public static let vendorID = 0x19F5
    public static let wiredProductID = 0x32D5
    public static let receiverProductID = 0x3247
    public static let bluetoothProductID = 0x3246
    public static let layers = 8
    public static let rows = 6
    public static let cols = 17
    public static let macroSlots = 16
    /// Size of the shared macro space a firmware may report: the factory 1.0.5 reports 2411 bytes,
    /// a build of the published 1.0.6 source 2384. Each connection reads the real size.
    public static let macroBytesRange = 256...4096
    public static let keymapBytes = layers * rows * cols * 2
}

public struct Lighting: Equatable, Sendable, Codable {
    public var brightness: Int
    public var effect: Int
    public var speed: Int
    public var hue: Int
    public var saturation: Int
    public init(brightness: Int, effect: Int, speed: Int, hue: Int, saturation: Int) {
        self.brightness = brightness
        self.effect = effect
        self.speed = speed
        self.hue = hue
        self.saturation = saturation
    }

    public static let maxBrightness = 254

    /// The firmware stores one less than it is sent, so send one more to get the wanted value.
    public var brightnessToSend: UInt8 {
        brightness <= 0 ? 0 : UInt8(min(brightness, Self.maxBrightness) + 1)
    }
}

/// Everything the factory firmware lets us read over the cable.
public struct KeyboardSnapshot: Equatable, Sendable {
    public var keymap: [UInt16]
    public var macros: [UInt8]
    public var lighting: Lighting

    public init(keymap: [UInt16], macros: [UInt8], lighting: Lighting) {
        precondition(keymap.count == Kick75.layers * Kick75.rows * Kick75.cols)
        precondition(Kick75.macroBytesRange.contains(macros.count))
        self.keymap = keymap
        self.macros = macros
        self.lighting = lighting
    }

    public static func index(layer: Int, _ p: KeyPosition) -> Int {
        (layer * Kick75.rows + p.row) * Kick75.cols + p.col
    }

    public func code(layer: Int, _ p: KeyPosition) -> UInt16 {
        keymap[Self.index(layer: layer, p)]
    }

    public mutating func set(_ code: UInt16, layer: Int, _ p: KeyPosition) {
        keymap[Self.index(layer: layer, p)] = code
    }

    public static func keymap(fromBytes bytes: [UInt8]) -> [UInt16] {
        stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
    }

    public var keymapBytes: [UInt8] {
        keymap.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }
}

public struct PhysicalKey: Identifiable, Hashable, Sendable {
    public let position: KeyPosition
    public let x: Double
    public let y: Double
    public let width: Double
    /// What is printed on the cap.
    public let legend: String
    public let isKnob: Bool
    public var id: KeyPosition { position }
}

/// Key positions in key units, measured from NuPhyIO's own Kick75 drawing.
public enum PhysicalLayout {
    public static let width = 16.25
    public static let height = 6.25

    public static let keys: [PhysicalKey] = {
        var out: [PhysicalKey] = []
        func add(_ r: Int, _ c: Int, _ x: Double, _ y: Double, _ w: Double, _ legend: String, knob: Bool = false) {
            out.append(PhysicalKey(position: KeyPosition(r, c), x: x, y: y, width: w, legend: legend, isKnob: knob))
        }
        func run(_ row: Int, from col: Int, x: Double, y: Double, _ legends: [String]) {
            for (i, l) in legends.enumerated() { add(row, col + i, x + Double(i), y, 1, l) }
        }
        add(0, 0, 0, 0, 1, "Esc")
        run(0, from: 1, x: 1.25, y: 0, ["F1", "F2", "F3", "F4"])
        run(0, from: 5, x: 5.5, y: 0, ["F5", "F6", "F7", "F8"])
        run(0, from: 9, x: 9.75, y: 0, ["F9", "F10", "F11", "F12"])
        add(2, 14, 14, 0, 1, "Del")
        add(0, 16, 15.25, 0, 1, "旋钮", knob: true)

        run(1, from: 0, x: 0, y: 1.25, ["`", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="])
        add(1, 13, 13, 1.25, 2, "⌫")
        add(2, 15, 15.25, 1.25, 1, "Home")

        add(2, 0, 0, 2.25, 1.5, "Tab")
        run(2, from: 1, x: 1.5, y: 2.25, ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]"])
        add(2, 13, 13.5, 2.25, 1.5, "\\")
        add(1, 16, 15.25, 2.25, 1, "PgUp")

        add(3, 0, 0, 3.25, 1.75, "Caps")
        run(3, from: 1, x: 1.75, y: 3.25, ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'"])
        add(3, 13, 12.75, 3.25, 2.25, "Enter")
        add(2, 16, 15.25, 3.25, 1, "PgDn")

        add(4, 0, 0, 4.25, 2.25, "Shift")
        run(4, from: 2, x: 2.25, y: 4.25, ["Z", "X", "C", "V", "B", "N", "M", ",", ".", "/"])
        add(4, 13, 12.25, 4.25, 1.75, "Shift")
        add(4, 14, 14, 4.25, 1, "↑")

        add(5, 0, 0, 5.25, 1.25, "Ctrl")
        add(5, 1, 1.25, 5.25, 1.25, "Opt")
        add(5, 2, 2.5, 5.25, 1.25, "Cmd")
        add(5, 6, 3.75, 5.25, 6.25, "空格")
        add(5, 9, 10, 5.25, 1.25, "Cmd")
        add(5, 11, 11.25, 5.25, 1.25, "Fn")
        add(5, 13, 13, 5.25, 1, "←")
        add(5, 14, 14, 5.25, 1, "↓")
        add(5, 15, 15, 5.25, 1, "→")
        return out
    }()

    public static let shortLayerNames = ["Mac", "Mac+Fn", "Win", "Win+Fn", "侧灯", "备用1", "备用2", "备用3"]
    public static let layerNames = ["Mac", "Mac + Fn", "Windows", "Windows + Fn", "侧灯（Fn + M）", "备用 1", "备用 2", "备用 3"]
}
