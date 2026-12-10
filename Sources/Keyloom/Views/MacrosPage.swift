import AppKit
import KeyloomCore
import SwiftUI

struct EditableStep: Identifiable, Equatable {
    let id = UUID()
    var step: MacroStep
}

struct MacrosPage: View {
    @Bindable var model: AppModel
    @Binding var hasUnsavedChanges: Bool
    @State private var steps: [EditableStep] = []
    @State private var recorder = KeyRecorder()
    @State private var recordDelays = false
    @AppStorage(MacroNames.storageKey) private var namesData = Data()

    private var slot: Int { model.macroSlot }
    private var saved: [MacroStep] { model.macros[slot] }
    private var edited: [MacroStep] { steps.map(\.step) }
    private var isDirty: Bool { edited != saved }

    private var usedBytes: Int {
        var all = model.macros
        all[slot] = edited
        return MacroCodec.usedBytes(all)
    }

    private var overLimit: Bool { usedBytes >= model.macroCapacity }

    var body: some View {
        HStack(spacing: 8) {
            slotList.frame(width: 196)
            settings.frame(width: 250)
            editor
        }
        .onAppear(perform: load)
        .onChange(of: model.macroSlot) { load() }
        .onChange(of: model.snapshot?.macros) {
            // Keep what is being edited (after a failed write, say); otherwise show what the keyboard has.
            if recorder.isRecording { return }
            if hasUnsavedChanges { hasUnsavedChanges = isDirty } else { load() }
        }
        .onChange(of: steps) { hasUnsavedChanges = isDirty }
        .onDisappear {
            recorder.stop()
            hasUnsavedChanges = false
        }
    }

    private func load() {
        recorder.stop()
        steps = saved.map { EditableStep(step: $0) }
        hasUnsavedChanges = false
    }

    private var slotList: some View {
        Card(padding: 6) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(0..<Kick75.macroSlots, id: \.self) { i in
                        let detail = (slot == i && isDirty) ? "未保存" : (model.macros[i].isEmpty ? "空" : "\(model.macros[i].count) 步")
                        NavRow(title: name(i), detail: detail, isOn: slot == i) {
                            Text("M\(i + 1)").font(.system(size: 10, weight: .heavy)).monospacedDigit()
                                .foregroundStyle(slot == i ? Theme.solid : Theme.onSolid)
                                .frame(width: 30, height: 18)
                                .background(slot == i ? Theme.onSolid : Theme.solid, in: .rect(cornerRadius: 6))
                        } action: {
                            if isDirty, i != slot {
                                model.say(model.unsavedMacro(name(slot)), error: true)
                            } else {
                                model.macroSlot = i
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private var settings: some View {
        Card(title: "名字") {
            Text("仅本机显示").font(.system(size: 11)).foregroundStyle(Theme.secondary)
        } content: {
            TextField("宏 \(slot + 1)", text: nameBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Theme.fill, in: .rect(cornerRadius: 8))
                .help("只在这台 Mac 上显示，方便分辨，不会写进键盘")
                .accessibilityLabel("宏的名字")
            Text("录制时的停顿").cardTitle().padding(.top, 4)
            ChipStrip(values: [true, false], selection: $recordDelays, background: Theme.fill) { Text($0 ? "记下停顿" : "不记停顿").frame(maxWidth: .infinity) }
                .disabled(recorder.isRecording || !model.canEdit)
                .help("开启后，会记录每次按键之间的间隔时间")
            Text("谁来播放").cardTitle().padding(.top, 4)
            let uses = model.keysPlaying(macro: slot)
            if uses.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("还没绑到按键。到“按键定义”选一个键，设为“宏 \(slot + 1)”。").note()
                    if !isDirty {
                        Button("去按键定义绑定") { model.page = .keys }
                            .buttonStyle(PlainActionStyle(small: true))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .insetBox()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(uses.enumerated()), id: \.offset) { _, u in
                            Button { model.layer = u.layer } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "scope").font(.system(size: 10, weight: .semibold))
                                    Text("\(PhysicalLayout.shortLayerNames[u.layer]) 层 · \(u.key.isKnob ? "旋钮按下" : u.key.legend)")
                                        .font(.system(size: 11, weight: .semibold))
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(model.layer == u.layer ? Theme.accentText : Theme.text)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(model.layer == u.layer ? Theme.accent.opacity(0.12) : Theme.fill, in: .rect(cornerRadius: 6))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help("点一下在上方键盘高亮显示")
                        }
                    }
                }
                .frame(maxHeight: 82)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .insetBox()
            }
            Spacer(minLength: 0)
            usage
        }
    }

    private var editor: some View {
        Card(title: "宏键录制") {
            if !model.canEdit {
                Text("\(model.editHint)编辑").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            Menu {
                Button("打一段文字") { add(.text("")) }
                Button("按一下某个键") { add(.tap(0x04)) }
                Button("按住某个键") { add(.down(0xE3)) }
                Button("松开某个键") { add(.up(0xE3)) }
                Button("等一会儿") { add(.delay(100)) }
            } label: { Text("加一步") }
                .menuStyle(.button)
                .buttonStyle(PlainActionStyle())
                .fixedSize()
                .disabled(recorder.isRecording || !model.canEdit)
            Button { toggleRecording() } label: {
                Label(recorder.isRecording ? "停止录制" : "开始录制", systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
            }
            .buttonStyle(PlainActionStyle(prominent: !recorder.isRecording, danger: recorder.isRecording))
            .disabled(!model.canEdit && !recorder.isRecording)
        } content: {
            Group {
                if steps.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: recorder.isRecording ? "record.circle" : "keyboard.badge.ellipsis").font(.system(size: 28, weight: .medium)).foregroundStyle(recorder.isRecording ? Theme.danger : Theme.faint)
                        Text(recorder.isRecording ? "正在录制，请按键盘" : (model.canEdit ? "这个宏还是空的" : "这个宏是空的")).font(.system(size: 14, weight: .heavy))
                        Text(recorder.isRecording ? "录好后点右上角“停止录制”。" : (model.canEdit ? "点“开始录制”直接按一遍，或点“加一步”手动排。" : "\(model.editHint)录制或加步骤。")).note()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        if recorder.isRecording {
                            HStack(spacing: 6) {
                                Circle().fill(Theme.danger).frame(width: 7, height: 7)
                                Text("正在录制，新按键会追加到末尾，录好点“停止录制”")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.danger)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.danger.opacity(0.08))
                        }
                        List {
                            ForEach($steps) { $step in
                                StepRow(step: $step.step, canEdit: model.canEdit && !recorder.isRecording) { steps.removeAll { $0.id == step.id } }
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Color.clear)
                                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                            }
                            .onMove { from, to in
                                guard model.canEdit, !recorder.isRecording else { return }
                                steps.move(fromOffsets: from, toOffset: to)
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .insetBox()
            HStack(spacing: 8) {
                footerStatus
                Spacer()
                if !steps.isEmpty, model.canEdit {
                    Button("清空") { steps.removeAll() }
                        .buttonStyle(PlainActionStyle())
                        .disabled(recorder.isRecording)
                        .help("清空当前步骤，写进键盘前点“放弃修改”可还原")
                }
                Button("放弃修改") { load() }.buttonStyle(PlainActionStyle()).disabled(!isDirty || recorder.isRecording)
                Button(model.macrosSaving ? "正在写进…" : "写进键盘") { save() }.buttonStyle(PlainActionStyle(prominent: true)).disabled(!isDirty || !model.canEdit || recorder.isRecording || overLimit || model.macrosSaving)
                    .keyboardShortcut("s")
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var footerStatus: some View {
        if recorder.isRecording {
            Text("录制中，停止录制后才能写进键盘").font(.system(size: 12)).foregroundStyle(Theme.danger)
        } else if overLimit {
            Text("步骤太长放不下，请删几步").font(.system(size: 12)).foregroundStyle(Theme.danger)
        } else if model.macrosSaving {
            Text("正在写进键盘，稍等一下").font(.system(size: 12)).foregroundStyle(Theme.secondary)
        } else if isDirty {
            Text(model.canEdit ? "有改动，还没写进键盘" : "有改动，\(model.editHint)写进键盘").font(.system(size: 12)).foregroundStyle(Theme.accentText)
        }
    }

    private var usage: some View {
        let netUsed = max(0, usedBytes - Kick75.macroSlots)
        let netLimit = max(1, model.macroCapacity - Kick75.macroSlots - 1)
        let part = min(1, Double(netUsed) / Double(netLimit))
        let percent = min(100, Int((part * 100).rounded()))
        let warn = overLimit || percent >= 90
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("共用空间（16 个宏）").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                Spacer()
                Text(overLimit ? "放不下了" : "已用 \(percent)%").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(warn ? Theme.danger : Theme.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fill)
                    Capsule().fill(warn ? Theme.danger : Theme.solid).frame(width: geo.size.width * part)
                }
            }
            .frame(height: 5)
        }
        .help("16 个宏共用容量：已用 \(netUsed) / \(netLimit) 字节")
    }

    private func add(_ step: MacroStep) { steps.append(EditableStep(step: step)) }

    private func toggleRecording() {
        if recorder.isRecording {
            recorder.stop()
            steps = MacroRecorder.tidy(edited).map { EditableStep(step: $0) }
        } else {
            recorder.start(delays: recordDelays) { add($0) }
        }
    }

    private func save() {
        steps.removeAll { if case let .text(s) = $0.step { s.isEmpty } else { false } } // empty text does nothing
        guard isDirty else { return }
        var all = model.macros
        all[slot] = edited
        model.saveMacros(all)
    }

    private var names: [String: String] { MacroNames.decode(namesData) }
    private func name(_ i: Int) -> String { MacroNames.displayName(for: i, in: namesData) }
    private var nameBinding: Binding<String> {
        Binding { names["\(slot)"] ?? "" } set: { new in
            var n = names
            n["\(slot)"] = new
            namesData = (try? JSONEncoder().encode(n)) ?? Data()
        }
    }
}

private struct StepRow: View {
    @Binding var step: MacroStep
    let canEdit: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if canEdit {
                Image(systemName: "line.3.horizontal").foregroundStyle(Theme.faint).help("拖动调整顺序")
            }
            switch step {
            case let .text(s):
                tag("打字")
                TextField("输入英文、数字或英文标点", text: Binding { s } set: { step = .text($0) })
                    .textFieldStyle(.roundedBorder)
                    .disabled(!canEdit)
                if hasUnsupportedChar(s) {
                    Text("仅支持英文和符号")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                        .fixedSize()
                }
            case let .tap(k): tag("按一下"); picker(k) { step = .tap($0) }.disabled(!canEdit); Spacer()
            case let .down(k): tag("按住"); picker(k) { step = .down($0) }.disabled(!canEdit); Spacer()
            case let .up(k): tag("松开"); picker(k) { step = .up($0) }.disabled(!canEdit); Spacer()
            case let .delay(ms):
                tag("等待")
                TextField("毫秒", value: Binding { ms } set: { step = .delay(min(60_000, max(0, $0))) }, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 80).disabled(!canEdit)
                Text("毫秒").foregroundStyle(Theme.secondary).help("1000 毫秒 = 1 秒")
                Spacer()
            }
            if canEdit {
                Button(action: remove) {
                    Image(systemName: "xmark").foregroundStyle(Theme.faint).frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("删除这一步")
                .accessibilityLabel("删掉这一步")
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        .background(Theme.surface, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }

    private func hasUnsupportedChar(_ s: String) -> Bool {
        s.contains { c in
            guard let a = c.asciiValue else { return true }
            return !((0x20...0x7E).contains(a) || a == 0x0A || a == 0x09)
        }
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.onSolid).frame(width: 48, height: 20).background(Theme.solid, in: .rect(cornerRadius: 6))
    }

    private func picker(_ current: UInt8, _ set: @escaping (UInt8) -> Void) -> some View {
        Menu(Keycodes.describe(UInt16(current)).title) {
            ForEach([KeycodeGroup.basic, .control, .modifier, .media, .numpad]) { g in
                Menu(g.rawValue) {
                    ForEach(Keycodes.groups.first { $0.group == g }?.codes.filter { (0x04...0xFF).contains($0.code) } ?? []) { k in
                        Button(k.title) { set(UInt8(k.code)) }
                    }
                }
            }
        }
        .frame(width: 190)
    }
}

/// Records keys typed into Keyloom's own window, only while the record button is on.
@Observable
final class KeyRecorder {
    private(set) var isRecording = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var last: TimeInterval = 0
    @ObservationIgnored private var held: Set<UInt8> = []
    @ObservationIgnored private var add: ((MacroStep) -> Void)?

    func start(delays: Bool, add: @escaping (MacroStep) -> Void) {
        stop()
        self.add = add
        isRecording = true
        last = 0
        NSApp.keyWindow?.makeFirstResponder(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, isRecording else { return event }
            guard let key = MacKeys.usage(forVirtualKey: event.keyCode), !(event.type == .keyDown && event.isARepeat) else { return nil }
            let goingDown = event.type == .flagsChanged ? !held.contains(key) : event.type == .keyDown
            if !goingDown, !held.contains(key) { return nil }
            if delays, last > 0, event.timestamp - last > 0.03 { add(.delay(Int((event.timestamp - last) * 1000))) }
            last = event.timestamp
            if goingDown { held.insert(key) } else { held.remove(key) }
            add(goingDown ? .down(key) : .up(key))
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        // Keys still held when recording stops are let go, or playing the macro would leave them down.
        for key in held.sorted(by: >) { add?(.up(key)) }
        held = []
        add = nil
        isRecording = false
    }
}
