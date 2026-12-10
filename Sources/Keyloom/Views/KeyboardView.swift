import KeyloomCore
import SwiftUI

struct CapLabel: Equatable {
    var face = KeyFace()
    var isFaint = false
    var isChanged = false
    var help = ""
}

/// How the keyboard is drawn: in the colours the Kick75 is sold in, or as NuPhyIO's line drawing.
enum KeyboardLook: String, CaseIterable {
    case real = "实物", lines = "线稿"
}

/// The Kick75 drawn from above. Sizes come from NuPhyIO's own drawing, in key widths.
struct KeyboardView: View {
    let unit: CGFloat
    let look: KeyboardLook
    let lighting: Lighting?
    var selected: KeyPosition?
    var highlighted: Set<KeyPosition> = []
    let label: (PhysicalKey) -> CapLabel
    var onTap: ((PhysicalKey) -> Void)?
    /// A fixed moment instead of a running clock, for pictures and Reduce Motion.
    var frozenAt: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames = GlowFrames()

    static let width = 17.5, height = 7.64
    /// Where the Esc key's corner is.
    static let keysX = 0.61, keysY = 0.82

    var body: some View {
        ZStack(alignment: .topLeading) {
            if look == .real {
                RoundedRectangle(cornerRadius: 1.12 * unit, style: .circular)
                    .fill(.black.opacity(0.35))
                    .frame(width: 17.2 * unit, height: 7.2 * unit)
                    .blur(radius: unit * 0.16)
                    .offset(x: 0.16 * unit, y: 0.5 * unit)
                    .accessibilityHidden(true)
            }
            CaseView(unit: unit, look: look)
            glow(front: false)
            ForEach(PhysicalLayout.keys) { key in
                CapView(key: key, unit: unit, look: look, label: label(key), isSelected: key.position == selected,
                        isHighlighted: highlighted.contains(key.position), onTap: onTap)
                    .frame(width: key.width * unit, height: unit)
                    .offset(x: (Self.keysX + key.x) * unit, y: (Self.keysY + key.y) * unit)
            }
            glow(front: true).allowsHitTesting(false)
        }
        .frame(width: Self.width * unit, height: Self.height * unit, alignment: .topLeading)
    }

    @ViewBuilder private func glow(front: Bool) -> some View {
        if let lighting, lighting.effect != 0, lighting.brightness > 0 {
            if let t = frozenAt ?? (reduceMotion ? 1300 : nil) {
                canvas(lighting, t, front)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    canvas(lighting, context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * 1000, front)
                }
            }
        }
    }

    /// Behind the caps: light spilling between them. In front: the coloured cap edges NuPhyIO draws.
    private func canvas(_ lighting: Lighting, _ ms: Double, _ front: Bool) -> some View {
        let colors = frames.colors(lighting, at: ms)
        return Canvas { context, _ in
            if !front { context.addFilter(.blur(radius: unit * 0.1)) }
            for (key, color) in zip(PhysicalLayout.keys, colors) where color.v > 0.01 && !key.isKnob {
                let rect = CGRect(x: (Self.keysX + key.x) * unit, y: (Self.keysY + key.y) * unit, width: key.width * unit, height: unit)
                if front {
                    context.stroke(Path(roundedRect: rect.insetBy(dx: unit * 0.03, dy: unit * 0.03), cornerRadius: unit * 0.1),
                                   with: .color(Theme.led(color).opacity(0.3 + 0.7 * color.v)), lineWidth: max(1.5, unit * 0.05))
                } else {
                    context.fill(Path(roundedRect: rect.insetBy(dx: -unit * 0.03, dy: -unit * 0.03), cornerRadius: unit * 0.12),
                                 with: .color(Theme.led(color).opacity(0.25 + 0.65 * color.v)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Colours of the drawing.
struct KeyboardInk {
    let look: KeyboardLook
    let dark: Bool

    var line: Color { look == .real ? Color(hex: 0x1D1D1F).opacity(dark ? 0.75 : 0.62) : dark ? .white.opacity(0.36) : Color(hex: 0x1D1D1F) }
    var capLine: Color { look == .real ? Color(hex: 0x1D1D1F).opacity(0.55) : dark ? .white.opacity(0.26) : Color(hex: 0x1D1D1F) }
    var body: Color { look == .real ? Color(hex: dark ? 0xD3D7D8 : 0xEDF0F1) : dark ? Color(hex: 0x1A1A1C) : .white }
    var rim: Color { look == .real ? Color(hex: dark ? 0xE3E6E7 : 0xFAFBFB) : body }
    var plate: Color { look == .real ? Color(hex: dark ? 0xB9BFC0 : 0xDDE1E2) : body }
}

private struct CaseView: View {
    let unit: CGFloat
    let look: KeyboardLook
    @Environment(\.colorScheme) private var scheme

    private static let groups: [(x: Double, y: Double, w: Double, h: Double)] = [
        (0, 0, 1, 1), (1.25, 0, 4, 1), (5.5, 0, 4, 1), (9.75, 0, 4, 1), (14, 0, 1, 1), (15.25, 1.25, 1, 3),
    ]

    var body: some View {
        Canvas { context, _ in
            let ink = KeyboardInk(look: look, dark: scheme == .dark)
            let thin = max(0.6, unit * 0.014), thick = max(1, unit * 0.026)
            func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> CGRect {
                CGRect(x: (KeyboardView.keysX + x0) * unit, y: (KeyboardView.keysY + y0) * unit, width: (x1 - x0) * unit, height: (y1 - y0) * unit)
            }
            func rounded(_ r: CGRect, _ radius: Double) -> Path { Path(roundedRect: r, cornerRadius: radius * unit, style: .continuous) }

            for (x, w) in [(1.95, 0.78), (13.42, 0.52), (14.38, 0.52)] {
                let bump = rounded(box(x, -0.8, x + w, -0.6), 0.06)
                context.fill(bump, with: .color(look == .real ? Color(hex: 0x9AA1A3) : ink.body))
                context.stroke(bump, with: .color(ink.line), lineWidth: thick)
            }

            let outer = box(-0.6, -0.7, 16.87, 6.8), inner = box(-0.38, -0.4, 16.65, 6.6)
            let shell = Path(roundedRect: outer, cornerRadius: unit * 1.12, style: .circular), well = Path(roundedRect: inner, cornerRadius: unit * 0.9, style: .circular)
            context.fill(shell, with: .color(ink.rim))
            if look == .real {
                // The green strips that show through the clear corners.
                context.drawLayer { layer in
                    layer.clip(to: shell)
                    for corner in [CGPoint(x: outer.minX, y: outer.minY), CGPoint(x: outer.maxX, y: outer.minY), CGPoint(x: outer.minX, y: outer.maxY), CGPoint(x: outer.maxX, y: outer.maxY)] {
                        layer.fill(Path(ellipseIn: CGRect(x: corner.x - unit * 0.6, y: corner.y - unit * 0.6, width: unit * 1.2, height: unit * 1.2)), with: .color(Color(hex: 0x4FB03C).opacity(0.75)))
                    }
                }
            }
            context.fill(well, with: .color(ink.body))
            context.stroke(shell, with: .color(ink.line), lineWidth: thick)
            context.stroke(well, with: .color(ink.line.opacity(0.8)), lineWidth: thin)
            var joints = Path()
            for x in [outer.minX + unit * 1.1, outer.maxX - unit * 1.1] {
                joints.move(to: CGPoint(x: x, y: outer.minY)); joints.addLine(to: CGPoint(x: x, y: inner.minY))
                joints.move(to: CGPoint(x: x, y: inner.maxY)); joints.addLine(to: CGPoint(x: x, y: outer.maxY))
            }
            for y in [outer.minY + unit * 1.15, outer.maxY - unit * 1.05] {
                joints.move(to: CGPoint(x: outer.minX, y: y)); joints.addLine(to: CGPoint(x: inner.minX, y: y))
                joints.move(to: CGPoint(x: inner.maxX, y: y)); joints.addLine(to: CGPoint(x: outer.maxX, y: y))
            }
            context.stroke(joints, with: .color(ink.line.opacity(0.8)), lineWidth: thin)

            // Where the receiver is kept.
            let slot = Path(roundedRect: box(16.3, 4.32, 16.87, 5.42), cornerRadii: .init(topLeading: unit * 0.1, bottomLeading: unit * 0.1))
            let lip = Path(roundedRect: box(16.19, 4.53, 16.3, 5.21), cornerRadii: .init(topLeading: unit * 0.07, bottomLeading: unit * 0.07))
            for part in [slot, lip] {
                context.fill(part, with: .color(look == .real ? Color(hex: 0xC7CCCD) : ink.body))
                context.stroke(part, with: .color(ink.line), lineWidth: thin * 1.4)
            }

            var plates = Self.groups.map { rounded(box($0.x - 0.07, $0.y - 0.07, $0.x + $0.w + 0.07, $0.y + $0.h + 0.07), 0.1) }
            plates.append(mainPlate(box))
            for plate in plates {
                context.fill(plate, with: .color(ink.plate))
                context.stroke(plate, with: .color(ink.line), lineWidth: thin * 1.6)
            }
            let ring = Path(ellipseIn: box(15.18, -0.07, 16.32, 1.07))
            context.fill(ring, with: .color(ink.plate))
            context.stroke(ring, with: .color(ink.line), lineWidth: thin * 1.6)
        }
        .accessibilityHidden(true)
    }

    /// The big opening: letters, the arrows sticking out on the right, and the notch left of the arrows.
    private func mainPlate(_ box: (Double, Double, Double, Double) -> CGRect) -> Path {
        let points: [(Double, Double)] = [
            (-0.07, 1.18), (15.07, 1.18), (15.07, 5.18), (16.07, 5.18), (16.07, 6.32), (12.93, 6.32), (12.93, 5.32), (12.57, 5.32), (12.57, 6.32), (-0.07, 6.32),
        ].map { $0 }
        let at = points.map { box($0.0, $0.1, $0.0, $0.1).origin }
        var path = Path()
        let mid = CGPoint(x: (at[0].x + at[1].x) / 2, y: at[0].y)
        path.move(to: mid)
        for i in 1...at.count {
            path.addArc(tangent1End: at[i % at.count], tangent2End: at[(i + 1) % at.count], radius: unit * 0.1)
        }
        path.closeSubpath()
        return path
    }
}

/// The four little folds between a cap's base and its top.
private nonisolated struct CapFolds: Shape {
    let top: CGRect
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        for right in [false, true] {
            for bottom in [false, true] {
                let sx: CGFloat = right ? -1 : 1, sy: CGFloat = bottom ? -1 : 1
                let c = CGPoint(x: right ? rect.maxX : rect.minX, y: bottom ? rect.maxY : rect.minY)
                let t = CGPoint(x: right ? top.maxX : top.minX, y: bottom ? top.maxY : top.minY)
                let from = CGPoint(x: c.x + sx * radius * 0.16, y: c.y + sy * radius * 0.16)
                p.move(to: from)
                p.addQuadCurve(to: CGPoint(x: t.x + sx * radius * 0.06, y: t.y + sy * radius * 1.25), control: CGPoint(x: c.x + sx * radius * 0.2, y: c.y + sy * radius * 0.75))
                p.move(to: from)
                p.addQuadCurve(to: CGPoint(x: t.x + sx * radius * 1.25, y: t.y + sy * radius * 0.06), control: CGPoint(x: c.x + sx * radius * 0.75, y: c.y + sy * radius * 0.2))
            }
        }
        return p
    }
}

private struct CapView: View {
    let key: PhysicalKey
    let unit: CGFloat
    let look: KeyboardLook
    let label: CapLabel
    let isSelected: Bool
    let isHighlighted: Bool
    let onTap: ((PhysicalKey) -> Void)?
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let cap = Group { if key.isKnob { knob } else { keycap } }
            .overlay { marks }
            .overlay(alignment: .topTrailing) { changedDot }
            .onHover { hovering = $0 && onTap != nil }
        if let onTap {
            Button { onTap(key) } label: { cap.contentShape(.rect) }
                .buttonStyle(.plain)
                .help(helpText)
                .accessibilityLabel(accessibilityText)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else if isHighlighted {
            cap.help(helpText).accessibilityHidden(true)
        } else {
            cap.accessibilityHidden(true)
        }
    }

    private var keyName: String {
        switch key.legend {
        case "空格": "空格键"
        case "⌫": "退格键"
        default: "\(key.legend) 键"
        }
    }

    private var helpText: String {
        if key.isKnob {
            return label.help.isEmpty ? "旋钮按下（转动暂不能改）" : "旋钮按下：\(label.help)（转动暂不能改）"
        }
        return label.help.isEmpty ? keyName : "\(keyName)：\(label.help)"
    }

    private var accessibilityText: String {
        key.isKnob ? "旋钮按下，现在是 \(label.help)" : "\(keyName)，现在是 \(label.help)"
    }

    private enum Tone { case white, gray, green, blue, yellow }

    /// The colours the Kick75 is sold in.
    private var tone: Tone {
        switch key.legend {
        case "Esc": .green
        case "Enter": .blue
        case "空格": .yellow
        case "Tab", "Caps", "Shift", "Ctrl", "Opt", "Cmd", "Fn", "⌫", "Del", "Home", "PgUp", "PgDn", "↑", "↓", "←", "→", "F5", "F6", "F7", "F8": .gray
        default: .white
        }
    }

    private var paint: (top: Color, side: Color, text: Color) {
        let dark = scheme == .dark
        if look == .lines {
            return dark ? (Color(hex: 0x1A1A1C), Color(hex: 0x1A1A1C), .white.opacity(0.86)) : (.white, .white, Color(hex: 0x3D3D3F))
        }
        return switch tone {
        case .white: (Color(hex: dark ? 0xF1F2F2 : 0xFDFDFD), Color(hex: dark ? 0xCFD3D4 : 0xE6E9EA), Color(hex: 0x3D3D3F))
        case .gray: (Color(hex: dark ? 0xB3BCBB : 0xC3CBCA), Color(hex: dark ? 0x939D9C : 0xA3ADAC), Color(hex: 0x26292A))
        case .green: (Color(hex: 0x54B23F), Color(hex: 0x3E8F2D), .white)
        case .blue: (Color(hex: 0x3564E6), Color(hex: 0x254BBB), .white)
        case .yellow: (Color(hex: 0xF4C534), Color(hex: 0xD5A41B), Color(hex: 0x3A2C00))
        }
    }

    private var keycap: some View {
        let ink = KeyboardInk(look: look, dark: scheme == .dark)
        let size = CGSize(width: key.width * unit, height: unit)
        let line = max(0.7, unit * 0.02)
        let base = CGRect(origin: .zero, size: size).insetBy(dx: unit * 0.03, dy: unit * 0.03)
        let top = CGRect(x: unit * 0.085, y: unit * 0.065, width: size.width - unit * 0.17, height: unit * 0.83)
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let side = Path(roundedRect: base, cornerRadius: unit * 0.1, style: .continuous)
                let face = Path(roundedRect: top, cornerRadius: unit * 0.24, style: .continuous)
                context.fill(side, with: .color(paint.side))
                context.stroke(side, with: .color(ink.capLine), lineWidth: line)
                context.stroke(CapFolds(top: top, radius: unit * 0.24).path(in: base), with: .color(ink.capLine.opacity(look == .real ? 0.6 : 1)), lineWidth: line * 0.9)
                context.fill(face, with: .color(paint.top))
                if hovering { context.fill(face, with: .color(Theme.accent.opacity(0.14))) }
                context.stroke(face, with: .color(ink.capLine), lineWidth: line)
            }
            KeyFaceView(face: label.face, size: unit * 0.215)
                .foregroundStyle(paint.text.opacity(label.isFaint ? 0.4 : 1))
                .padding(.horizontal, unit * 0.06)
                .frame(width: top.width, height: top.height)
                .offset(x: top.minX, y: top.minY)
        }
        .frame(width: size.width, height: size.height)
    }

    private var knob: some View {
        let ink = KeyboardInk(look: look, dark: scheme == .dark)
        let dark = scheme == .dark
        return Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let disc = Path(ellipseIn: CGRect(x: c.x - unit * 0.46, y: c.y - unit * 0.46, width: unit * 0.92, height: unit * 0.92))
            context.fill(disc, with: .color(look == .real ? Color(hex: dark ? 0xC4C9CA : 0xEDF0F1) : ink.body))
            context.stroke(disc, with: .color(ink.line), lineWidth: max(0.7, unit * 0.02))
            let bar = Path(roundedRect: CGRect(x: -unit * 0.36, y: -unit * 0.115, width: unit * 0.72, height: unit * 0.23), cornerRadius: unit * 0.115)
            func cross(_ scale: CGFloat) -> Path {
                let place = { (angle: CGFloat) in CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle).scaledBy(x: scale, y: scale) }
                return bar.applying(place(.pi / 4)).union(bar.applying(place(-.pi / 4)))
            }
            let outer = cross(1.12), inner = cross(0.94)
            context.fill(outer, with: .color(look == .real ? Color(hex: 0xB9281C) : ink.body))
            context.stroke(outer, with: .color(ink.capLine), lineWidth: max(0.7, unit * 0.02))
            context.fill(inner, with: .color(look == .real ? Color(hex: hovering ? 0xF05A4B : 0xE63E30) : hovering ? Theme.accent.opacity(0.2) : ink.body))
            context.stroke(inner, with: .color(ink.capLine), lineWidth: max(0.7, unit * 0.02))
        }
        .frame(width: unit, height: unit)
    }

    @ViewBuilder private var marks: some View {
        if isSelected || isHighlighted {
            let shape = RoundedRectangle(cornerRadius: key.isKnob ? unit * 0.5 : unit * 0.16, style: .continuous)
            let border = StrokeStyle(lineWidth: max(2, unit * 0.05), dash: isSelected ? [unit * 0.12, unit * 0.07] : [])
            ZStack {
                shape.fill(Theme.accent.opacity(look == .real && tone != .white ? 0.3 : 0.16))
                shape.strokeBorder(Theme.accentText, style: border)
            }
            .padding(unit * -0.01)
        }
    }

    @ViewBuilder private var changedDot: some View {
        if label.isChanged {
            Circle().fill(Theme.accent).frame(width: unit * 0.15, height: unit * 0.15)
                .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                .padding(unit * 0.08)
        }
    }
}

/// The glow behind the caps and the one in front ask for the same frame: work it out once.
final class GlowFrames {
    private var last: (lighting: Lighting, frame: Int, colors: [EffectPreview.HSV])?

    func colors(_ lighting: Lighting, at ms: Double) -> [EffectPreview.HSV] {
        let frame = Int(ms / (1000 / 30))
        if let last, last.lighting == lighting, last.frame == frame { return last.colors }
        let colors = EffectPreview.keyboard.colors(lighting, at: ms)
        last = (lighting, frame, colors)
        return colors
    }
}
