import AppKit
import KeyloomCore
import SwiftUI

extension NSColor {
    nonisolated convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    nonisolated static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    nonisolated static func pair(_ light: UInt32, _ dark: UInt32) -> NSColor { pair(NSColor(hex: light), NSColor(hex: dark)) }

    /// NuPhyIO's near-black on light, white on dark, at a given strength.
    nonisolated static func ink(_ light: CGFloat, _ dark: CGFloat) -> NSColor { pair(NSColor(hex: 0x1D1D1F, alpha: light), NSColor(hex: 0xFFFFFF, alpha: dark)) }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
    init(_ light: UInt32, _ dark: UInt32) { self.init(nsColor: .pair(light, dark)) }
}

/// The colours NuPhyIO uses, light and dark.
enum Theme {
    static let background = Color(0xEBEBEB, 0x222222)
    static let backgroundDot = Color(nsColor: .ink(0.045, 0.03))
    static let panel = Color(0xF9F9F9, 0x111111)
    static let surface = Color(0xFFFFFF, 0x1A1A1C)
    static let inset = Color(nsColor: .ink(0.025, 0.025))
    static let fill = Color(nsColor: .ink(0.05, 0.07))
    static let fillHover = Color(nsColor: .ink(0.09, 0.12))
    static let line = Color(nsColor: .ink(0.16, 0.12))
    static let text = Color(nsColor: .ink(0.86, 0.86))
    static let secondary = Color(nsColor: .ink(0.6, 0.6))
    static let faint = Color(nsColor: .ink(0.34, 0.34))
    static let solid = Color(0x3D3D3F, 0x48484B)
    static let onSolid = Color.white
    static let accent = Color(0x00DEB0, 0x35B390)
    static let accentText = Color(0x00856A, 0x3FD9B0)
    static let danger = Color(0xD93800, 0xFF6A3D)
    static let on = Color(0x34C759, 0x30D158)

    static func led(_ c: EffectPreview.HSV) -> Color {
        Color(hue: max(0, min(1, c.h)), saturation: c.s, brightness: c.v > 0 ? 0.35 + 0.65 * c.v : 0)
    }
}

extension StatusLight.Color {
    var nsColor: NSColor {
        switch self {
        case .green: .pair(0x1FA34A, 0x3DDC6B)
        case .amber: .pair(0xD99400, 0xFFC23D)
        case .orange: .pair(0xE8650A, 0xFF9238)
        case .red: .pair(0xD92D20, 0xFF5449)
        case .blue: .pair(0x1B6FE0, 0x5AA5FF)
        case .gray: .pair(0x8A9099, 0x8F969F)
        }
    }
}

/// A light that blinks or breathes like the one in the menu bar.
struct LightView: View {
    let light: StatusLight
    var size: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch reduceMotion ? .steady : light.motion {
        case .steady: shape.opacity(1)
        case let .blink(period), let .breathe(period):
            TimelineView(.periodic(from: .now, by: 1 / 20)) { t in
                shape.opacity(LightMotion.opacity(light.motion, t.date.timeIntervalSinceReferenceDate, period))
            }
        }
    }

    @ViewBuilder private var shape: some View {
        let color = Color(nsColor: light.color.nsColor)
        switch light.shape {
        case .dot: Circle().fill(color).frame(width: size, height: size).shadow(color: color.opacity(0.5), radius: size * 0.3)
        case .ring: Circle().strokeBorder(color, lineWidth: 1.5).frame(width: size, height: size)
        case .bolt: Image(systemName: "bolt.fill").font(.system(size: size * 1.15)).foregroundStyle(color)
        }
    }
}

enum LightMotion {
    static func opacity(_ motion: StatusLight.Motion, _ t: TimeInterval, _ period: Double) -> Double {
        let phase = t.truncatingRemainder(dividingBy: period) / period
        return switch motion {
        case .steady: 1
        case .blink: phase < 0.6 ? 1 : 0.12
        case .breathe: 0.3 + 0.7 * (0.5 + 0.5 * cos(phase * 2 * .pi))
        }
    }
}

// MARK: Parts shared by every page

/// The light grey page with its faint dots.
struct Backdrop: View {
    var body: some View {
        Canvas { context, size in
            var dots = Path()
            for (i, y) in stride(from: 4.0, to: size.height, by: 7).enumerated() {
                for x in stride(from: i.isMultiple(of: 2) ? 4.0 : 7.5, to: size.width, by: 7) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
                }
            }
            context.fill(dots, with: .color(Theme.backgroundDot))
        }
        .background(Theme.background)
        .accessibilityHidden(true)
    }
}

/// A white rounded card, with an optional bold title.
struct Card<Content: View, Trailing: View>: View {
    var title: String?
    var padding: CGFloat = 10
    @ViewBuilder var trailing: Trailing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || Trailing.self != EmptyView.self {
                HStack(spacing: 8) {
                    if let title { Text(title).cardTitle() }
                    Spacer(minLength: 0)
                    trailing
                }
                .frame(minHeight: 20)
            }
            content
        }
        .padding(padding)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
    }
}

extension Card where Trailing == EmptyView {
    init(title: String? = nil, padding: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.init(title: title, padding: padding, trailing: { EmptyView() }, content: content)
    }
}

extension View {
    func cardTitle() -> some View { font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text) }
    func note() -> some View { font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
    /// The pale box inside a card.
    func insetBox(_ radius: CGFloat = 12) -> some View { background(Theme.inset, in: .rect(cornerRadius: radius)) }
}

struct PlainActionStyle: ButtonStyle {
    var prominent = false
    var danger = false
    var small = false
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(prominent ? Theme.onSolid : danger ? Theme.danger : Theme.text)
            .padding(.horizontal, small ? 8 : 12)
            .frame(height: small ? 24 : 28)
            .background(prominent ? Theme.solid.opacity(hovering ? 0.88 : 1) : hovering ? Theme.fillHover : Theme.fill, in: .rect(cornerRadius: 8))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// Small toggling button, dark when on.
struct ChipStyle: ButtonStyle {
    var isOn = false
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(isOn ? Theme.onSolid : Theme.text)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(isOn ? Theme.solid : hovering ? Theme.fillHover : .clear, in: .rect(cornerRadius: 6))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// White strip of chips where one is dark, like NuPhyIO's "FN 0 / FN 1" switch.
struct ChipStrip<Value: Hashable, Label: View>: View {
    let values: [Value]
    @Binding var selection: Value
    var background = Theme.surface
    var itemHelp: ((Value) -> String)? = nil
    @ViewBuilder let label: (Value) -> Label

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { v in
                let button = Button { selection = v } label: { label(v) }
                    .buttonStyle(ChipStyle(isOn: selection == v))
                    .accessibilityAddTraits(selection == v ? .isSelected : [])
                if let tip = itemHelp?(v), !tip.isEmpty {
                    button.help(tip)
                } else {
                    button
                }
            }
        }
        .padding(2)
        .background(background, in: .rect(cornerRadius: 8))
    }
}

/// Row in a left-hand list, dark when it is the current one.
struct NavRow<Leading: View>: View {
    let title: String
    var detail: String?
    let isOn: Bool
    @ViewBuilder let leading: Leading
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                leading
                Text(title).font(.system(size: 12, weight: .bold)).lineLimit(1)
                Spacer(minLength: 0)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(isOn ? Theme.onSolid.opacity(0.7) : Theme.secondary) }
            }
            .foregroundStyle(isOn ? Theme.onSolid : Theme.text)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isOn ? Theme.solid : hovering ? Theme.fill : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Slider with a dark frame and a scale, like NuPhyIO's brightness bar.
struct FrameSlider: View {
    let title: String
    let value: Int
    let max: Int
    let set: (Int) -> Void

    private var part: Double { max > 0 ? Double(value) / Double(max) : 0 }

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(title).cardTitle()
                Spacer()
                Text("\(Int((part * 100).rounded()))%").font(.system(size: 12, weight: .bold)).monospacedDigit()
            }
            HStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { i in
                    Text("\(i * 20)%").font(.system(size: 9)).foregroundStyle(Theme.faint)
                    if i < 5 { Spacer(minLength: 0) }
                }
            }
            GeometryReader { geo in
                let room = geo.size.width - 6 - 10
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.surface)
                    RoundedRectangle(cornerRadius: 5).fill(Theme.fill).frame(width: 10 + room * part).padding(.leading, 3).padding(.vertical, 3)
                    RoundedRectangle(cornerRadius: 3).fill(Theme.text).frame(width: 10).padding(.vertical, 3).offset(x: 3 + room * part)
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.text, lineWidth: 1.5)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    set(Int((Swift.max(0, min(1, (g.location.x - 8) / room)) * Double(max)).rounded()))
                })
            }
            .frame(height: 28)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("百分之 \(Int((part * 100).rounded()))")
        .accessibilityAdjustableAction { direction in
            let step = Swift.max(1, max / 20)
            set(Swift.max(0, min(max, value + (direction == .increment ? step : -step))))
        }
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                    .buttonStyle(.plain).accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Theme.fill, in: .rect(cornerRadius: 8))
    }
}

/// Local-only macro names stored in UserDefaults, shared across Views.
enum MacroNames {
    static let storageKey = "macroNames"

    static func decode(_ data: Data) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    static func customName(for slot: Int, in data: Data) -> String? {
        guard let raw = decode(data)["\(slot)"] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func displayName(for slot: Int, in data: Data) -> String {
        customName(for: slot, in: data) ?? "宏 \(slot + 1)"
    }
}
