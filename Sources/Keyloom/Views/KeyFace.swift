import KeyloomCore
import SwiftUI

/// What is drawn on a cap: words, two stacked characters, or a small picture.
struct KeyFace: Equatable {
    var text = ""
    var symbol: String?

    static func of(_ code: UInt16, windows: Bool = false) -> KeyFace {
        if let symbol = symbols[code] { return KeyFace(symbol: symbol) }
        if let text = (windows ? windowsNames[code] : nil) ?? names[code] { return KeyFace(text: text) }
        if (0x5220...0x5227).contains(code) { return KeyFace(text: "FN\(code - 0x5220)") }
        return KeyFace(text: Keycodes.describe(code).label)
    }

    private static let windowsNames: [UInt16: String] = [0xE2: "ALT", 0xE6: "ALT", 0xE3: "WIN", 0xE7: "WIN"]

    private static let names: [UInt16: String] = [
        0x35: "~\n`", 0x1E: "!\n1", 0x1F: "@\n2", 0x20: "#\n3", 0x21: "$\n4", 0x22: "%\n5", 0x23: "^\n6", 0x24: "&\n7", 0x25: "*\n8",
        0x26: "(\n9", 0x27: ")\n0", 0x2D: "_\n-", 0x2E: "+\n=", 0x2F: "{\n[", 0x30: "}\n]", 0x31: "|\n\\", 0x33: ":\n;", 0x34: "\"\n'",
        0x36: "<\n,", 0x37: ">\n.", 0x38: "?\n/",
        0x29: "ESC", 0x2B: "TAB", 0x28: "ENTER", 0x2C: "SPACE", 0x2A: "BACKSPACE", 0x4C: "DEL", 0x39: "CAPS", 0x49: "INS", 0x4A: "HOME",
        0x4D: "END", 0x4B: "PGUP", 0x4E: "PGDN", 0x46: "PRTSC", 0x47: "SCR", 0x48: "PAUSE", 0x65: "MENU",
        0xE0: "CTRL", 0xE4: "CTRL", 0xE1: "SHIFT", 0xE5: "SHIFT", 0xE2: "OPT", 0xE6: "OPT", 0xE3: "CMD", 0xE7: "CMD",
        0x53: "NUM", 0x54: "÷", 0x55: "×", 0x56: "-", 0x57: "+", 0x58: "ENTER", 0x63: ".", 0x62: "0",
        0x59: "1", 0x5A: "2", 0x5B: "3", 0x5C: "4", 0x5D: "5", 0x5E: "6", 0x5F: "7", 0x60: "8", 0x61: "9",
    ]

    private static let symbols: [UInt16: String] = [
        0xA8: "speaker.slash", 0xAA: "speaker.wave.1", 0xA9: "speaker.wave.3", 0xAE: "playpause", 0xAC: "backward", 0xAB: "forward",
        0xBE: "sun.min", 0xBD: "sun.max", 0x7E06: "rectangle.3.group", 0x7E07: "magnifyingglass", 0x7E08: "mic", 0x7E09: "square.grid.3x3",
        0x7E0A: "moon", 0x7E0B: "camera", 0x7E0C: "rectangle.dashed", 0xB2: "plus.forwardslash.minus", 0xB1: "envelope", 0xB4: "globe",
        0xB6: "chevron.left", 0xB7: "chevron.right",
    ]
}

struct KeyFaceView: View {
    let face: KeyFace
    /// Height of one letter for a short word.
    let size: CGFloat

    var body: some View {
        if let symbol = face.symbol {
            Image(systemName: symbol).font(.system(size: size * 1.25, weight: .semibold))
        } else {
            Text(face.text)
                .font(.system(size: face.text.contains("\n") ? size * 0.98 : size, weight: .heavy))
                .lineSpacing(size * 0.02)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
        }
    }
}

/// One white tile in the lists of things a key can do.
struct KeyTile: View {
    let code: UInt16
    var isOn = false
    var windows = false
    var customFace: KeyFace? = nil
    var customTitle: String? = nil
    var isFaint = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    private var title: String { customTitle ?? Keycodes.describe(code).title }

    var body: some View {
        Button(action: action) {
            KeyFaceView(face: customFace ?? .of(code, windows: windows), size: 12)
                .foregroundStyle(isOn ? Theme.accentText : isFaint ? Theme.secondary : Theme.text)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                    shape.fill(hovering && enabled ? Theme.fill : Theme.surface)
                    if isOn {
                        shape.fill(Theme.accent.opacity(0.12))
                        shape.strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    } else {
                        shape.strokeBorder(Theme.line)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The full-size keyboard used to pick a letter, number or other basic key.
struct BasicBoard: View {
    let current: UInt16
    var windows = false
    /// Building a combination: only plain keys can go in one.
    var combining = false
    let pick: (UInt16) -> Void

    private struct Cell: Identifiable {
        let code: UInt16, x: Double, y: Double, w: Double, h: Double
        let id: Int
    }

    private static let size = (w: 19.0, h: 6.0)

    private static let cells: [Cell] = {
        var out: [Cell] = []
        func row(_ y: Double, _ keys: [(UInt16, Double)], x start: Double = 0) {
            var x = start
            for (code, w) in keys {
                out.append(Cell(code: code, x: x, y: y, w: w, h: 1, id: out.count))
                x += w
            }
        }
        func one(_ codes: [UInt16]) -> [(UInt16, Double)] { codes.map { ($0, 1) } }
        row(0, one([0x29] + Array(0x3A...0x45) + [0x46, 0x4C, 0x4A, 0x4D, 0x4B, 0x4E]))
        row(1, one([0x35] + Array(0x1E...0x27) + [0x2D, 0x2E]) + [(0x2A, 2)] + one([0x53, 0x54, 0x55, 0x56]))
        row(2, [(0x2B, 1.5)] + one([0x14, 0x1A, 0x08, 0x15, 0x17, 0x1C, 0x18, 0x0C, 0x12, 0x13, 0x2F, 0x30]) + [(0x31, 1.5)] + one([0x5F, 0x60, 0x61]))
        row(3, [(0x39, 1.75)] + one([0x04, 0x16, 0x07, 0x09, 0x0A, 0x0B, 0x0D, 0x0E, 0x0F, 0x33, 0x34]) + [(0x28, 2.25)] + one([0x5C, 0x5D, 0x5E]))
        row(4, [(0xE1, 2)] + one([0x1D, 0x1B, 0x06, 0x19, 0x05, 0x11, 0x10, 0x36, 0x37, 0x38]) + [(0xE5, 2)] + one([0x52, 0x59, 0x5A, 0x5B]))
        row(5, [(0xE0, 1.25), (0xE2, 1.25), (0xE3, 1.25), (0x2C, 4.5), (0xE7, 1.25), (0xE6, 1.25), (0xE4, 1.25)] + one([0x50, 0x51, 0x4F]) + [(0x62, 2), (0x63, 1)])
        out.append(Cell(code: 0x57, x: 18, y: 2, w: 1, h: 2, id: out.count))
        out.append(Cell(code: 0x58, x: 18, y: 4, w: 1, h: 2, id: out.count))
        return out
    }()

    var body: some View {
        GeometryReader { geo in
            let u = geo.size.width / Self.size.w, v = min(50, geo.size.height / Self.size.h)
            ZStack(alignment: .topLeading) {
                ForEach(Self.cells) { c in
                    let allowed = !combining || (0x04...0xA4).contains(c.code)
                    KeyTile(code: c.code, isOn: c.code == current, windows: windows) { pick(c.code) }
                        .disabled(!allowed)
                        .opacity(allowed ? 1 : 0.35)
                        .frame(width: c.w * u - 2, height: c.h * v - 2)
                        .offset(x: c.x * u + 1, y: c.y * v + 1)
                }
            }
        }
    }

    static let codes = Set(cells.map(\.code))
}
