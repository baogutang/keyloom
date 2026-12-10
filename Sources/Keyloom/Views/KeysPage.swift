import KeyloomCore
import SwiftUI

struct KeysPage: View {
    @Bindable var model: AppModel
    @State private var section: KeySection = .basic
    @State private var query = ""
    @State private var mods: Set<Int> = []
    @State private var hold: HoldChoice = .none
    @AppStorage(MacroNames.storageKey) private var macroNamesData = Data()

    enum HoldChoice: Hashable { case none, modifier(Int), layer(Int) }

    var body: some View {
        HStack(spacing: 8) {
            sections.frame(width: 132)
            choices
            current.frame(width: 232)
        }
        .onChange(of: model.selected) { mods = []; hold = .none }
        .onChange(of: mods) {
            if !mods.isEmpty, query.isEmpty, section != .basic, visible.isEmpty { section = .basic }
        }
        .onChange(of: hold) {
            if hold != .none {
                mods = []
                if query.isEmpty, section != .basic, visible.isEmpty { section = .basic }
            }
        }
    }

    private var key: PhysicalKey? { model.selected.flatMap { p in PhysicalLayout.keys.first { $0.position == p } } }
    private var code: UInt16? { key.flatMap { model.snapshot?.code(layer: model.layer, $0.position) } }
    private var isWindowsLayer: Bool { model.layer == 2 || model.layer == 3 }
    private var canPick: Bool { model.canEdit && key != nil }
    private var combining: Bool { !mods.isEmpty || hold != .none }
    private var modSymbols: String { [(1, "⌃"), (2, "⇧"), (4, "⌥"), (8, "⌘")].filter { mods.contains($0.0) }.map(\.1).joined() }

    // MARK: Left

    private var sections: some View {
        Card(padding: 6) {
            VStack(spacing: 2) {
                ForEach(KeySection.allCases) { s in
                    NavRow(title: s.rawValue, isOn: query.isEmpty && section == s) {
                        Image(systemName: s.symbol).font(.system(size: 12, weight: .semibold)).frame(width: 16)
                    } action: {
                        section = s
                        query = ""
                    }
                }
                Spacer(minLength: 4)
                SearchField(prompt: "搜索功能", text: $query)
            }
        }
    }

    // MARK: Middle

    private var choices: some View {
        Card(title: query.isEmpty ? section.rawValue : "搜索“\(query)”") {
            if !model.canEdit {
                Text("\(model.editHint)改").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else if key == nil {
                Text("先点上面键盘上的一个键").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else if !mods.isEmpty {
                Text("点下面一个键，组成 \(modSymbols) + 该键").font(.system(size: 12)).foregroundStyle(Theme.accentText)
            } else if hold != .none {
                Text("点下面一个键，作为轻按功能").font(.system(size: 12)).foregroundStyle(Theme.accentText)
            }
        } content: {
            Group {
                if query.isEmpty, section == .basic {
                    BasicBoard(current: picked ?? 0xFFFF, windows: isWindowsLayer, combining: combining) { assign($0) }.padding(8)
                } else {
                    grid
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .insetBox()
            .disabled(!canPick)
        }
        .frame(maxWidth: .infinity)
    }

    private var grid: some View {
        ScrollView {
            let codes = visible
            if codes.isEmpty {
                VStack(spacing: 8) {
                    Text(combining ? "组合键只能搭配基本字符。" : "没有找到“\(query)”，换个词试试。")
                        .note()
                    if combining {
                        Button("切到基本字符") {
                            query = ""
                            section = .basic
                        }
                        .buttonStyle(PlainActionStyle(small: true))
                    }
                }
                .padding(.top, 40)
                .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: section == .layer || section == .macro ? 76 : 60), spacing: 4)], spacing: 4) {
                    ForEach(codes) { k in
                        tile(for: k).frame(height: 46)
                    }
                }
                .padding(8)
            }
        }
        .scrollIndicators(.automatic)
    }

    private func tile(for k: Keycode) -> KeyTile {
        if let slot = macroSlot(of: k.code) {
            let empty = model.macros[slot].isEmpty
            let custom = MacroNames.customName(for: slot, in: macroNamesData)
            let face = custom.map { KeyFace(text: "M\(slot + 1)\n\($0)") }
            let title = (custom.map { "宏 \(slot + 1)：\($0)" } ?? k.title) + (empty ? "（空）" : "")
            return KeyTile(code: k.code, isOn: picked == k.code, windows: isWindowsLayer, customFace: face, customTitle: title, isFaint: empty) { assign(k.code) }
        }
        return KeyTile(code: k.code, isOn: picked == k.code, windows: isWindowsLayer) { assign(k.code) }
    }

    private var visible: [Keycode] {
        var base = query.isEmpty ? section.codes : Keycodes.search(query)
        if !query.isEmpty {
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            let existing = Set(base.map(\.code))
            let macroMatches = KeySection.macro.codes.filter { k in
                guard !existing.contains(k.code), let slot = macroSlot(of: k.code),
                      let custom = MacroNames.customName(for: slot, in: macroNamesData) else { return false }
                return custom.lowercased().contains(q)
            }
            base.append(contentsOf: macroMatches)
        }
        return combining ? base.filter { (0x04...0xA4).contains($0.code) } : base
    }

    /// The tile that matches what the key does now, seen through the current combination.
    private var picked: UInt16? {
        guard let code else { return nil }
        if !combining { return code }
        return combined(code & 0xFF) == code ? code & 0xFF : nil
    }

    private func assign(_ c: UInt16) {
        guard let key else { return }
        model.assign(combined(c), layer: model.layer, at: key.position)
    }

    private func combined(_ code: UInt16) -> UInt16 {
        switch hold {
        case let .modifier(bits): 0x2000 | UInt16(bits) << 8 | code
        case let .layer(n): 0x4000 | UInt16(n) << 8 | code
        case .none: UInt16(mods.reduce(0, |)) << 8 | code
        }
    }

    // MARK: Right

    @ViewBuilder private var current: some View {
        if let key, let code {
            Card(title: keyTitle(key)) {
                Text(PhysicalLayout.shortLayerNames[model.layer] + " 层").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            } content: {
                HStack(spacing: 10) {
                    KeyFaceView(face: .of(code, windows: isWindowsLayer), size: 14)
                        .frame(width: 52, height: 52)
                        .background {
                            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.accent.opacity(0.1))
                            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    Text(currentTitle(code)).font(.system(size: 14, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.75)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("同时按").cardTitle()
                        Spacer()
                        if combining {
                            Button("清除") {
                                mods = []
                                hold = .none
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach([(1, "⌃", "Control"), (2, "⇧", "Shift"), (4, "⌥", "Option"), (8, "⌘", "Command")], id: \.0) { bit, symbol, name in
                            Button { mods.formSymmetricDifference([bit]); hold = .none } label: { Text(symbol).font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity) }
                                .buttonStyle(ChipStyle(isOn: mods.contains(bit)))
                                .help("\(name)（\(symbol)）：选好后再点中间按键组成组合键")
                        }
                    }
                    HStack {
                        Text("按住时").cardTitle()
                        Spacer()
                        Picker("按住时", selection: $hold) {
                            Text("不变").tag(HoldChoice.none)
                            Divider()
                            ForEach([(1, "⌃ Control"), (2, "⇧ Shift"), (4, "⌥ Option"), (8, "⌘ Command")], id: \.0) { Text($0.1).tag(HoldChoice.modifier($0.0)) }
                            Divider()
                            ForEach(0..<Kick75.layers, id: \.self) { Text("用 \(PhysicalLayout.shortLayerNames[$0]) 层").tag(HoldChoice.layer($0)) }
                        }
                        .labelsHidden()
                        .frame(width: 128)
                        .help("长按此键时触发的功能，选好后再点中间设轻按功能")
                    }
                    Text(combineGuide)
                        .font(.system(size: 11))
                        .foregroundStyle(combining ? Theme.accentText : Theme.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .insetBox()
                if key.isKnob {
                    Text("转动旋钮暂不能改，这里只改按下的功能。").note()
                } else if let slot = macroSlot(of: code), model.macros[slot].isEmpty {
                    Text("这个宏还是空的，可去“宏键设置”录制。").note()
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 6) {
                    if let o = model.original?.code(layer: model.layer, key.position), o != code {
                        Button { model.assign(o, layer: model.layer, at: key.position) } label: { Text("改回最初的 \(short(o))").frame(maxWidth: .infinity) }
                            .buttonStyle(PlainActionStyle(prominent: true))
                            .help("恢复成第一次连接时备份的功能")
                    }
                    HStack(spacing: 6) {
                        Button { model.assign(Keycodes.transparent, layer: model.layer, at: key.position) } label: { Text("沿用下层").frame(maxWidth: .infinity) }
                            .disabled(model.layer == 0 || code == Keycodes.transparent)
                            .help(model.layer == 0 ? "Mac 是最底层，没有下层可沿用" : "不单独设置，沿用基础层这一键的功能")
                        Button { model.assign(Keycodes.none, layer: model.layer, at: key.position) } label: { Text("禁用").frame(maxWidth: .infinity) }
                            .disabled(code == Keycodes.none)
                            .help("按下这个键不会有任何反应")
                    }
                    .buttonStyle(PlainActionStyle())
                }
            }
            .disabled(!model.canEdit)
        } else {
            Card(title: "还没选键") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.canEdit ? "点上面键盘里的一个键，再到中间选新功能。" : "点上面键盘里的一个键，查看它现在的功能。").note()
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(Theme.accent).frame(width: 8, height: 8)
                        Text("带绿点表示和最初设置不同。").note()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var combineGuide: String {
        if !mods.isEmpty { return "再点中间一个键，组成 \(modSymbols) + 该键。" }
        if hold != .none { return "再点中间一个键，设为轻按时的功能。" }
        return "先选这里，再点中间按键即可组合。"
    }

    private func keyTitle(_ key: PhysicalKey) -> String {
        if key.isKnob { return "旋钮按下" }
        switch key.legend {
        case "空格": return "空格键"
        case "⌫": return "退格键"
        default: return "\(key.legend) 键"
        }
    }

    private func macroSlot(of code: UInt16) -> Int? {
        let base: UInt16 = 0x7700
        guard code >= base, Int(code - base) < Kick75.macroSlots else { return nil }
        return Int(code - base)
    }

    private func currentTitle(_ code: UInt16) -> String {
        if let slot = macroSlot(of: code), let custom = MacroNames.customName(for: slot, in: macroNamesData) {
            return "宏 \(slot + 1)：\(custom)"
        }
        return Keycodes.describe(code).title
    }

    private func short(_ code: UInt16) -> String {
        let k = Keycodes.describe(code)
        return k.label.isEmpty ? k.title : k.label == "▽" ? "沿用下层" : k.label
    }
}

/// The lists on the left, in NuPhyIO's order.
enum KeySection: String, CaseIterable, Identifiable {
    case basic = "基本字符", more = "更多按键", media = "多媒体字符", light = "灯效字符", layer = "切换层", system = "连接与系统", macro = "宏", mouse = "鼠标"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .basic: "a.square"
        case .more: "ellipsis.rectangle"
        case .media: "music.note"
        case .light: "circle.lefthalf.filled"
        case .layer: "square.3.layers.3d"
        case .system: "antenna.radiowaves.left.and.right"
        case .macro: "m.square"
        case .mouse: "computermouse"
        }
    }

    var codes: [Keycode] {
        func group(_ g: KeycodeGroup) -> [Keycode] { Keycodes.groups.first { $0.group == g }?.codes ?? [] }
        return switch self {
        case .basic: []
        case .more: [KeycodeGroup.basic, .control, .modifier, .numpad].flatMap(group).filter { !BasicBoard.codes.contains($0.code) }
        case .media: group(.media)
        case .light: group(.light)
        case .layer: group(.layer)
        case .system: group(.wireless)
        case .macro: group(.macro)
        case .mouse: group(.mouse)
        }
    }
}
