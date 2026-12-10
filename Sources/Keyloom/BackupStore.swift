import Foundation
import KeyloomCore

struct BackupItem: Identifiable, Hashable {
    let url: URL
    let date: Date
    let label: String
    /// As in the file name: auto, manual, restore…
    var kind = ""
    var id: URL { url }
}

enum BackupStore {
    static let supportFolder = URL.applicationSupportDirectory.appending(path: "Keyloom", directoryHint: .isDirectory)
    static let folder = supportFolder.appending(path: "Backups", directoryHint: .isDirectory)

    static let lastRead = supportFolder.appending(path: "last-read.json")

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    @discardableResult
    static func save(_ snapshot: KeyboardSnapshot, label: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        var url = folder.appending(path: "\(stamp.string(from: now))-\(label).json")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { // two in the same second
            url = folder.appending(path: "\(stamp.string(from: now))-\(label)-\(n).json")
            n += 1
        }
        try BackupFile(createdAt: now.ISO8601Format(), snapshot: snapshot).encoded().write(to: url, options: .atomic)
        if label == "auto" { pruneAutomatic() }
        return url
    }

    /// Keeps the newest 30 automatic backups; older ones go to the Trash. Others are never touched.
    private static func pruneAutomatic(keeping count: Int = 30) {
        for item in list().filter({ $0.kind == "auto" }).sorted(by: { $0.date > $1.date }).dropFirst(count) {
            try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        }
    }

    static func saveLastRead(_ snapshot: KeyboardSnapshot) {
        try? FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true)
        try? BackupFile(createdAt: Date().ISO8601Format(), snapshot: snapshot).encoded().write(to: lastRead, options: .atomic)
    }

    static func list() -> [BackupItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            let name = url.deletingPathExtension().lastPathComponent
            guard name.count > 15, let date = stamp.date(from: String(name.prefix(15))) else { return nil }
            // A "-2" after the kind marks a second backup in the same second.
            let kind = String(name.dropFirst(16)).replacing(/-\d+$/, with: "")
            let label = switch kind {
            case "auto": "修改前自动备份"
            case "manual": "手动备份"
            case "restore": "恢复前自动备份"
            case "import": "导入的备份"
            case "check": "自检前备份"
            case "first": "最初的设置"
            default: kind
            }
            return BackupItem(url: url, date: date, label: label, kind: kind)
        }
        .sorted { $0.date > $1.date }
    }

    nonisolated static func load(_ url: URL) throws -> BackupFile {
        try BackupFile.decode(Data(contentsOf: url))
    }
}
