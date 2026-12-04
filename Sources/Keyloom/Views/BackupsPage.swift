import AppKit
import KeyloomCore
import SwiftUI
import UniformTypeIdentifiers

struct BackupsPage: View {
    let model: AppModel
    @State private var restoring: BackupItem?
    @State private var importing = false

    var body: some View {
        HStack(spacing: 8) {
            Card(title: "备份") {
                HStack(spacing: 8) {
                    if !model.canEdit {
                        Text("插上线后才能备份和恢复").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                    Text("\(model.backups.count) 份").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            } content: {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.backups) { item in
                            BackupRow(item: item, summary: summary(item), canRestore: model.canEdit,
                                      restore: { restoring = item }, trash: { model.trashBackup(item) })
                        }
                    }
                    .padding(6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .insetBox()
                .overlay { if model.backups.isEmpty { Text("还没有备份，插上线后会自动存第一份。").note() } }
            }
            .frame(maxWidth: .infinity)
            Card(title: "自动备份") {
                Text("第一次连接、每次连上后第一次修改前、每次恢复前，都会自动备份。备份里有按键、宏和灯光。").note()
                Spacer(minLength: 0)
                Button { model.backUpNow() } label: { Text("现在备份").frame(maxWidth: .infinity) }
                    .buttonStyle(PlainActionStyle(prominent: true)).disabled(!model.canEdit)
                    .help(model.canEdit ? "立刻存一份当前键盘的完整设置" : "插上线后才能备份")
                Button { importing = true } label: { Text("导入备份…").frame(maxWidth: .infinity) }.buttonStyle(PlainActionStyle())
                    .help("从 JSON 文件导入备份，不会立刻写进键盘")
                Button { NSWorkspace.shared.open(BackupStore.folder) } label: { Text("打开备份文件夹").frame(maxWidth: .infinity) }.buttonStyle(PlainActionStyle())
                    .help("在访达中打开存放备份的文件夹")
            }
            .frame(width: 250)
        }
        .alert("恢复这份备份？", isPresented: Binding { restoring != nil } set: { if !$0 { restoring = nil } }, presenting: restoring) { item in
            Button("恢复") { model.restore(item) }
            Button("取消", role: .cancel) {}
        } message: { item in
            let diff = summary(item).map { "\($0)。" } ?? ""
            Text("键盘会变回 \(item.date.formatted(.dateTime.month().day().hour().minute())) 的设置。\(diff)\n现在的设置会先自动备份一份。")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if case let .success(url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                model.importBackup(url)
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
        }
    }

    private func summary(_ item: BackupItem) -> String? {
        guard let now = model.snapshot, let old = try? BackupStore.load(item.url).snapshot else { return nil }
        let keys = zip(now.keymap, old.keymap).count { $0 != $1 }
        var parts: [String] = []
        if keys > 0 { parts.append("\(keys) 个键") }
        if !MacroCodec.sameMacros(now.macros, old.macros) { parts.append("宏") }
        if now.lighting != old.lighting { parts.append("灯光") }
        return parts.isEmpty ? "和现在完全一样" : "和现在不同：" + parts.joined(separator: "、")
    }
}

private struct BackupRow: View {
    let item: BackupItem
    let summary: String?
    let canRestore: Bool
    let restore: () -> Void
    let trash: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.date.formatted(.dateTime.year().month().day().hour().minute())).font(.system(size: 13, weight: .heavy)).monospacedDigit()
                Text([item.label, summary].compactMap(\.self).joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Button("移到废纸篓", action: trash).buttonStyle(PlainActionStyle()).opacity(hovering ? 1 : 0).allowsHitTesting(hovering)
            Button("恢复", action: restore).buttonStyle(PlainActionStyle()).disabled(!canRestore)
                .help(canRestore ? "将键盘恢复成这份备份的设置" : "插上线后才能恢复")
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(hovering ? Theme.fill : Theme.surface, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}
