import KeyloomCore
import KeyloomDevice
import SwiftUI

/// Keyboard on top, tabs and their panel below, the same arrangement as NuPhyIO.
struct MainView: View {
    @Bindable var model: AppModel
    @AppStorage("keyboardLook") private var look: KeyboardLook = .real
    @AppStorage(MacroNames.storageKey) private var macroNamesData = Data()

    var body: some View {
        VStack(spacing: 0) {
            stage
            ToolRow(model: model, look: $look)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            TabRow(model: model)
            panel
        }
        .background { Backdrop().ignoresSafeArea() }
        .overlay(alignment: .topTrailing) { TopPill(model: model).padding(.top, 10).padding(.trailing, 12) }
        .foregroundStyle(Theme.text)
        .tint(Theme.on)
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 1100, minHeight: 720)
    }

    private var stage: some View {
        GeometryReader { geo in
            let side: CGFloat = 220
            let unit = min((geo.size.width - side - 40) / KeyboardView.width, (geo.size.height - 46) / KeyboardView.height, 70)
            let width = unit * KeyboardView.width
            let x = min((geo.size.width - width) / 2, geo.size.width - side - 16 - width)
            ZStack(alignment: .topLeading) {
                KeyboardView(unit: unit, look: look, lighting: showsLights ? model.snapshot?.lighting : nil,
                             selected: model.page == .keys ? model.selected : nil, highlighted: highlighted,
                             label: { model.capLabel($0, layer: model.layer, macroNames: macroNamesData) }, onTap: tap, frozenAt: frozenClock)
                    .offset(x: max(16, x), y: 40 + max(0, (geo.size.height - 46 - unit * KeyboardView.height) / 2))
                InfoCard(model: model)
                    .frame(width: side - 16)
                    .offset(x: geo.size.width - side + 4, y: 50)
            }
            .overlay(alignment: .bottom) { NoticeView(notice: model.notice).padding(.bottom, 6) }
        }
    }

    @Environment(\.frozenClock) private var frozenClock

    private var showsLights: Bool { model.page == .lights }

    private var highlighted: Set<KeyPosition> {
        guard model.page == .macros else { return [] }
        return Set(model.keysPlaying(macro: model.macroSlot).filter { $0.layer == model.layer }.map(\.key.position))
    }

    private var tap: ((PhysicalKey) -> Void)? {
        guard model.page == .keys, model.snapshot != nil else { return nil }
        return { key in model.selected = model.selected == key.position ? nil : key.position }
    }

    private var panel: some View {
        Group {
            if model.snapshot == nil {
                EmptyState(model: model)
            } else {
                switch model.page {
                case .keys: KeysPage(model: model)
                case .lights: LightsPage(model: model)
                case .macros: MacrosPage(model: model, hasUnsavedChanges: $model.macroDirty)
                case .backups: BackupsPage(model: model)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .frame(height: 352)
        .background(Theme.panel, in: .rect(cornerRadius: 24))
        .padding([.horizontal, .bottom], 8)
    }
}

// MARK: Top right

private struct TopPill: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                HStack(spacing: 4) {
                    LinkIcon(link: model.shownLink).frame(width: 13, height: 11)
                    Text(model.shownLink.name)
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.onSolid)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(Theme.solid, in: .rect(cornerRadius: 6))
                Text("Kick75").font(.system(size: 12, weight: .heavy))
            }
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(Theme.fill, in: .rect(cornerRadius: 10))

            let status = model.status
            if model.link != .none, status.percent != nil {
                HStack(spacing: 5) {
                    Text(status.number).font(.system(size: 12, weight: .heavy)).monospacedDigit().opacity(status.isDimmed ? 0.5 : 1)
                    LightView(light: status.light, size: 8)
                }
                .help("\(status.state)，\(status.updated)更新")
            }
            let undoActive = model.page == .keys
            icon("arrow.uturn.backward", undoActive ? "撤销改键（⌘Z）" : "仅在“按键定义”页可撤销改键", undoActive && model.canUndo) { model.undo() }
            icon("arrow.uturn.forward", undoActive ? "重做改键（⇧⌘Z）" : "仅在“按键定义”页可重做改键", undoActive && model.canRedo) { model.redo() }
        }
        .padding(2)
        .padding(.trailing, 6)
        .background(Theme.surface, in: .rect(cornerRadius: 12))
    }

    private func icon(_ name: String, _ help: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .bold)).frame(width: 24, height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct LinkIcon: View {
    let link: KeyboardLink
    var body: some View {
        Image(nsImage: StatusArt.linkImage(link, height: 12)).renderingMode(.template)
    }
}

/// The floating card on the right: battery, and whether the keyboard can be changed now.
private struct InfoCard: View {
    let model: AppModel

    var body: some View {
        let s = model.status
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                LinkIcon(link: model.shownLink).frame(width: 32, height: 32).background(Theme.fill, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Kick75").font(.system(size: 13, weight: .heavy))
                    Text(model.link == .none ? "未连接" : "\(model.shownLink.name)已连接").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, 2)

            box {
                HStack {
                    Text("电量").cardTitle()
                    Spacer()
                    if model.link != .none { LightView(light: s.light, size: 9) }
                }
                if let percent = s.percent, model.link != .none {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(percent)").font(.system(size: 34, weight: .heavy)).monospacedDigit()
                        Text("%").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.secondary)
                    }
                    .opacity(s.isDimmed ? 0.5 : 1)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.fill)
                            Capsule().fill(Color(nsColor: s.light.color.nsColor)).frame(width: max(6, geo.size.width * CGFloat(percent) / 100))
                        }
                    }
                    .frame(height: 6)
                    Text("\(s.state) · \(s.updated)更新").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    if let hint = model.batteryHint { Text(hint).note() }
                    if percent == 100, model.link == .bluetooth, model.reading?.power == .unknown {
                        Text("充电时会一直显示 100%。").note()
                    }
                    if let resets = model.keyboardStatus?.watchdogResets, resets > 0 {
                        Text("键盘这次开机后卡住过 \(resets) 次，都已自动重启恢复。").note()
                            .help("键盘卡住时会在 4 秒内自己重启。偶尔一次不用管；经常出现的话，记下当时在做什么，方便查原因。")
                    }
                } else {
                    Text(batteryFallbackTitle).font(.system(size: 12, weight: .semibold))
                    Text(batteryFallbackHint).note()
                    if model.needsInputMonitoring {
                        Button("打开输入监控设置") { NSWorkspace.shared.open(URL(string: InputMonitoring.settingsURL)!) }
                            .buttonStyle(PlainActionStyle(prominent: true, small: true))
                    } else if model.link == .bluetooth, model.bluetoothAccess == .denied {
                        Button("打开蓝牙权限设置") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!) }
                            .buttonStyle(PlainActionStyle(prominent: true, small: true))
                    }
                }
            }
            box {
                HStack(spacing: 6) {
                    if model.access == .reading { ProgressView().controlSize(.mini) }
                    Text(title).cardTitle()
                    Spacer()
                    if isFailure { Button("重试") { model.connect() }.buttonStyle(PlainActionStyle(prominent: true, small: true)) }
                }
                if model.access == .reading, let p = model.readProgress {
                    ProgressView(value: p).controlSize(.small).tint(Theme.accentText)
                }
                Text(detail).note()
            }
        }
        .padding(8)
        .background(Theme.panel, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.1), radius: 12, y: 3)
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) { content() }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: .rect(cornerRadius: 14))
    }

    private var batteryFallbackTitle: String {
        switch model.link {
        case .none: "未连接"
        case .wired, .receiver, .bluetooth:
            model.needsInputMonitoring || model.statusRefused || (model.link == .bluetooth && model.bluetoothProblem != nil) ? "读不到" : "等待读数…"
        }
    }

    private var batteryFallbackHint: String {
        model.batteryMissingReason
    }

    private var isFailure: Bool { if case .failed = model.access { true } else { false } }

    private var title: String {
        switch model.access {
        case .ready: "可以修改"
        case .reading: "正在读键盘"
        case .failed: model.asleep ? "键盘在休眠" : "没读到键盘"
        case .offline: model.snapshot == nil ? "还没连上" : "现在只能看"
        }
    }

    private var detail: String {
        switch model.access {
        case .ready:
            switch model.page {
            case .keys: model.shownLink == .wired ? "改了立刻生效，⌘Z 可撤销。" : "无线下改完约 1 秒生效，⌘Z 可撤销。"
            case .lights: model.shownLink == .wired ? "键盘灯马上跟着变，停手 1 秒自动保存。" : "无线下键盘灯约 1 秒后跟着变，停手 1 秒自动保存。"
            case .macros: "排好步骤后，点“写进键盘”生效。"
            case .backups: "恢复前会自动再备份一份。"
            }
        case .reading: model.readProgress == nil ? "稍等一下，读完就能改。" : AppModel.firstWirelessReadHint
        case let .failed(why): model.asleep ? AppModel.wakeHint : why
        case .offline: offlineDetail
        }
    }

    private var offlineDetail: String {
        let tail = model.snapshot == nil ? "" : "下方是上次读到的设置。"
        if model.link == .none {
            return model.snapshot == nil ? "打开键盘，用线、2.4G 接收器或蓝牙连上 Mac 就能改。" : "键盘没连上，连上后才能改。" + tail
        }
        return "正在连接\(model.link.name)键盘。" + tail
    }
}

// MARK: Between the keyboard and the panel

private struct ToolRow: View {
    @Bindable var model: AppModel
    @Binding var look: KeyboardLook

    var body: some View {
        HStack(spacing: 10) {
            ChipStrip(values: KeyboardLook.allCases, selection: $look) { Text($0.rawValue) }
                .help("切换键盘样式：实物配色或线稿")
            Spacer(minLength: 8)
            if model.page == .keys || model.page == .macros {
                ChipStrip(values: Array(0..<Kick75.layers), selection: $model.layer, itemHelp: { layer in
                    let n = model.changedCount(layer: layer)
                    return "\(PhysicalLayout.layerNames[layer]) 层" + (n > 0 ? "（已改 \(n) 个键）" : "")
                }) { layer in
                    let n = model.changedCount(layer: layer)
                    HStack(spacing: 4) {
                        Text(PhysicalLayout.shortLayerNames[layer])
                        if n > 0 { Text("\(n)").font(.system(size: 10, weight: .heavy)).monospacedDigit().foregroundStyle(model.layer == layer ? Theme.accent : Theme.accentText) }
                    }
                }
            }
        }
        .frame(height: 28)
    }
}

private struct TabRow: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppModel.Page.allCases) { page in
                FolderTabButton(title: page.rawValue, isOn: model.page == page) { model.show(page) }
            }
            Spacer()
        }
        .padding(.leading, 32)
    }
}

private struct FolderTabButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(Theme.text.opacity(isOn || hovering ? 1 : 0.8))
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background { if isOn { FolderTab().fill(Theme.panel).padding(.horizontal, -12) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A tab with round shoulders that flows into the panel below it.
private nonisolated struct FolderTab: Shape {
    func path(in r: CGRect) -> Path {
        let foot: CGFloat = 12, head: CGFloat = 12
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX + foot, y: r.maxY - foot), control: CGPoint(x: r.minX + foot, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + foot, y: r.minY + head))
        p.addQuadCurve(to: CGPoint(x: r.minX + foot + head, y: r.minY), control: CGPoint(x: r.minX + foot, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - foot - head, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - foot, y: r.minY + head), control: CGPoint(x: r.maxX - foot, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - foot, y: r.maxY - foot))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.maxX - foot, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY + 0.5))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY + 0.5))
        p.closeSubpath()
        return p
    }
}

private struct EmptyState: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 10) {
            switch model.access {
            case .reading:
                if let p = model.readProgress {
                    ProgressView(value: p).controlSize(.regular).tint(Theme.accentText).frame(width: 260)
                    Text("正在读键盘… \(Int(p * 100))%").font(.system(size: 15, weight: .heavy)).monospacedDigit()
                    Text(AppModel.firstWirelessReadHint).note()
                } else {
                    ProgressView().controlSize(.regular)
                    Text("正在读键盘…").font(.system(size: 15, weight: .heavy))
                    Text("第一次连接会自动备份键盘现在的设置。").note()
                }
            case let .failed(why):
                Image(systemName: model.asleep ? "moon.zzz" : "exclamationmark.triangle").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.faint)
                Text(model.asleep ? "键盘在休眠" : "没读到键盘").font(.system(size: 15, weight: .heavy))
                Text(model.asleep ? AppModel.wakeHint : why).note()
                HStack(spacing: 8) {
                    if model.needsInputMonitoring {
                        Button("打开输入监控设置") { NSWorkspace.shared.open(URL(string: InputMonitoring.settingsURL)!) }
                            .buttonStyle(PlainActionStyle(prominent: true))
                    }
                    Button("重试") { model.connect() }
                        .buttonStyle(PlainActionStyle(prominent: !model.needsInputMonitoring))
                }
                .padding(.top, 2)
            case .offline, .ready:
                Image(systemName: "keyboard").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.faint)
                Text(model.link == .none ? "打开键盘，用线、2.4G 接收器或蓝牙连上 Mac" : "正在连接\(model.link.name)键盘…").font(.system(size: 15, weight: .heavy))
                Text("第一次连接会自动备份键盘现在的设置。").note()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
    }
}

private struct NoticeView: View {
    let notice: AppModel.Notice?
    var body: some View {
        ZStack {
            if let notice {
                HStack(spacing: 8) {
                    Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(notice.isError ? Color(hex: 0xFFB38F) : Theme.accent)
                    Text(notice.text).font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(Theme.onSolid)
                .padding(.horizontal, 16)
                .frame(minHeight: 34)
                .background(Theme.solid, in: .rect(cornerRadius: 12))
                .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                .transition(.opacity.combined(with: .offset(y: 8)))
                .id(notice.id)
            }
        }
        .animation(.easeOut(duration: 0.18), value: notice?.id)
    }
}

private struct FrozenClockKey: EnvironmentKey {
    nonisolated static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    var frozenClock: Double? {
        get { self[FrozenClockKey.self] }
        set { self[FrozenClockKey.self] = newValue }
    }
}

extension AppModel {
    /// What a key does on a layer; see-through keys show what they fall back to.
    func capLabel(_ key: PhysicalKey, layer: Int, macroNames: Data = Data()) -> CapLabel {
        guard let snapshot else { return CapLabel(face: KeyFace(text: key.legend.uppercased()), help: key.legend) }
        let windows = layer == 2 || layer == 3
        let code = snapshot.code(layer: layer, key.position)
        let changed = isChanged(key.position, layer: layer)
        func helpTitle(_ c: UInt16) -> String {
            let base: UInt16 = 0x7700
            if c >= base, Int(c - base) < Kick75.macroSlots,
               let custom = MacroNames.customName(for: Int(c - base), in: macroNames) {
                return "宏 \(Int(c - base) + 1)：\(custom)"
            }
            return Keycodes.describe(c).title
        }
        if code == Keycodes.transparent {
            let under = snapshot.code(layer: layer < 4 ? layer / 2 * 2 : 0, key.position)
            let face = under == Keycodes.transparent ? KeyFace() : KeyFace.of(under, windows: windows)
            return CapLabel(face: face, isFaint: true, isChanged: changed, help: "沿用下层：\(helpTitle(under))")
        }
        return CapLabel(face: .of(code, windows: windows), isChanged: changed, help: helpTitle(code))
    }
}
