import AppKit
import KeyloomCore
import SwiftUI

struct LightsPage: View {
    let model: AppModel
    @State private var before: Lighting?

    private var light: Lighting { model.snapshot?.lighting ?? Lighting(brightness: 0, effect: 0, speed: 0, hue: 0, saturation: 0) }
    private var effect: LightEffect { .named(light.effect) }

    var body: some View {
        HStack(spacing: 8) {
            effects
            levels.frame(width: 250)
            colors.frame(width: 330)
        }
        .onChange(of: model.access) {
            if model.access == .ready { before = light }
        }
        .task {
            if before == nil { before = light }
            // Picks up changes made on the keyboard itself. Over the air each look costs the keyboard a
            // session, so it looks once when the page opens; over the cable it keeps looking.
            await model.refreshLighting()
            while !Task.isCancelled, model.shownLink == .wired {
                try? await Task.sleep(for: .seconds(3))
                await model.refreshLighting()
            }
        }
    }

    private var effects: some View {
        Card(title: "灯光效果") {
            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(LightEffect.Family.allCases, id: \.self) { family in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(family.rawValue).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 4)], spacing: 4) {
                                ForEach(LightEffect.all.filter { $0.family == family }) { e in
                                    EffectTile(effect: e, lighting: light, isOn: light.effect == e.id) { change { $0.effect = e.id } }.id(e.id)
                                }
                            }
                        }
                    }
                }
                .padding(8)
            }
            .onAppear { scroll.scrollTo(light.effect, anchor: .center) }
            }
            .frame(maxHeight: .infinity)
            .insetBox()
            .disabled(!model.canEdit)
        }
        .frame(maxWidth: .infinity)
    }

    private var levels: some View {
        let isOff = effect.id == 0
        return Card(title: effect.name) {
            if model.canEdit {
                Text(model.lightingSaved ? "已保存" : "停手 1 秒自动保存…")
                    .font(.system(size: 11))
                    .foregroundStyle(model.lightingSaved ? Theme.secondary : Theme.accentText)
            } else {
                Text("\(model.editHint)调").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                FrameSlider(title: "亮度", value: light.brightness, max: Lighting.maxBrightness) { v in change { $0.brightness = v } }
                    .disabled(isOff).opacity(isOff ? 0.35 : 1)
                    .help(isOff ? "当前已关灯，先在左侧选一种灯效" : "调整键盘背光亮度")
                FrameSlider(title: "速度", value: light.speed, max: 255) { v in change { $0.speed = v } }
                    .disabled(!effect.usesSpeed).opacity(effect.usesSpeed ? 1 : 0.35)
                    .help(effect.usesSpeed ? "调整灯效变化速度" : "这个灯效不支持调速度")
                Text("两侧灯条暂不能在这里调，请用键盘上的 Fn + M。").note()
                Spacer(minLength: 0)
                Button { if let before { model.setLighting(before) } } label: { Text("改回进入时的灯光").frame(maxWidth: .infinity) }
                    .buttonStyle(PlainActionStyle())
                    .disabled(before == nil || before == light)
                    .help("撤销本次进入灯效页后的所有调整")
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .insetBox()
        }
        .disabled(!model.canEdit)
    }

    private var colors: some View {
        Card(title: "自定义颜色") {
            if !effect.usesColor {
                Text(effect.id == 0 ? "当前已关灯" : "此效果颜色固定").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
        } content: {
            ColorField(hue: light.hue, saturation: light.saturation, set: { h, s in change { $0.hue = h; $0.saturation = s } }, onCopy: { hex in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                model.say("已复制色值 \(hex)")
            })
                .disabled(!effect.usesColor || !model.canEdit)
                .opacity(effect.usesColor && model.canEdit ? 1 : 0.35)
        }
    }

    private func change(_ edit: (inout Lighting) -> Void) {
        var l = light
        edit(&l)
        model.setLighting(l)
    }
}

private struct EffectTile: View {
    let effect: LightEffect
    let lighting: Lighting
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sample: Lighting {
        Lighting(brightness: effect.id == 0 ? 0 : 230, effect: effect.id, speed: 140, hue: lighting.hue, saturation: max(lighting.saturation, 120))
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if (hovering || isOn), !reduceMotion {
                        TimelineView(.animation(minimumInterval: 1 / 24)) { t in
                            dots(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * 1000)
                        }
                    } else {
                        dots(3900)
                    }
                }
                .frame(height: 30)
                .background(Color(hex: 0x1D1D1F), in: .rect(cornerRadius: 7))
                Text(effect.name).font(.system(size: 11, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOn ? Theme.onSolid : Theme.text)
            .padding(5)
            .background(isOn ? Theme.solid : hovering ? Theme.fillHover : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func dots(_ ms: Double) -> some View {
        let colors = EffectPreview.keyboard.colors(sample, at: ms)
        return Canvas { context, size in
            let w = size.width - 10, h = size.height - 6
            let u = min(w / PhysicalLayout.width, h / PhysicalLayout.height)
            let ox = (size.width - u * PhysicalLayout.width) / 2, oy = (size.height - u * PhysicalLayout.height) / 2
            for (key, c) in zip(PhysicalLayout.keys, colors) {
                let rect = CGRect(x: ox + key.x * u + 0.4, y: oy + key.y * u + 0.4, width: key.width * u - 0.8, height: u - 0.8)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(c.v > 0.02 ? Theme.led(c).opacity(0.25 + 0.75 * c.v) : .white.opacity(0.1)))
            }
        }
    }
}

/// Hue left to right, fuller colour toward the top.
private struct ColorField: View {
    let hue: Int
    let saturation: Int
    let set: (Int, Int) -> Void
    let onCopy: (String) -> Void

    private static let presets: [(String, Int, Int)] = [
        ("红", 0, 255), ("橙", 18, 255), ("黄", 40, 255), ("黄绿", 62, 255), ("绿", 85, 255), ("青绿", 112, 255),
        ("青", 128, 255), ("天蓝", 150, 255), ("蓝", 170, 255), ("紫", 196, 255), ("粉", 226, 200), ("白", 0, 0),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 8) {
                field
                HStack(spacing: 8) {
                    Text("HEX").font(.system(size: 11, weight: .heavy)).padding(.horizontal, 8).frame(height: 26).background(Theme.fill, in: .rect(cornerRadius: 8))
                    HStack(spacing: 4) {
                        Text(hex).font(.system(size: 12, weight: .semibold)).monospaced().textSelection(.enabled)
                        Spacer(minLength: 0)
                        Button { onCopy(hex) } label: {
                            Image(systemName: "doc.on.doc").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 20, height: 20).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("复制色值")
                        .accessibilityLabel("复制色值")
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                    .background(Theme.fill, in: .rect(cornerRadius: 8))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("颜色预设").cardTitle()
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Self.presets, id: \.0) { name, h, s in
                        Button { set(h, s) } label: {
                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(hue: Double(h) / 255, saturation: Double(s) / 255, brightness: 1))
                                .frame(width: 26, height: 26)
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                                .overlay { if s == saturation, h == hue || s == 0 { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.text, lineWidth: 2).padding(-3) } }
                        }
                        .buttonStyle(.plain)
                        .help(name)
                        .accessibilityLabel(name)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(width: 116)
            .insetBox()
        }
        .frame(maxHeight: .infinity)
    }

    private var field: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: stride(from: 0.0, through: 1, by: 1.0 / 12).map { Color(hue: $0, saturation: 1, brightness: 1) }, startPoint: .leading, endPoint: .trailing))
                    .overlay(LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom).clipShape(.rect(cornerRadius: 12)))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
                Circle().fill(color)
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .position(x: max(10, min(geo.size.width - 10, CGFloat(hue) / 255 * geo.size.width)),
                              y: max(10, min(geo.size.height - 10, CGFloat(255 - saturation) / 255 * geo.size.height)))
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                func part(_ v: CGFloat, _ total: CGFloat) -> Int { Int((min(1, max(0, v / total)) * 255).rounded()) }
                set(part(g.location.x, geo.size.width), 255 - part(g.location.y, geo.size.height))
            })
        }
        .accessibilityElement()
        .accessibilityLabel("颜色")
    }

    private var color: Color { Color(hue: Double(hue) / 255, saturation: Double(saturation) / 255, brightness: 1) }

    private var hex: String {
        let c = NSColor(calibratedHue: CGFloat(hue) / 255, saturation: CGFloat(saturation) / 255, brightness: 1, alpha: 1)
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}
