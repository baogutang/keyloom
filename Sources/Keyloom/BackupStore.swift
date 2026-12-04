import Foundation
import KeyloomCore

struct BackupItem: Identifiable, Hashable {
    let url: URL
    let date: Date
    let label: String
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
        let url = folder.appending(path: "\(stamp.string(from: now))-\(label).json")
        try BackupFile(createdAt: now.ISO8601Format(), snapshot: snapshot).encoded().write(to: url, options: .atomic)
        return url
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
            let label = switch name.dropFirst(16) {
            case "auto": "修改前自动备份"
            case "manual": "手动备份"
            case "restore": "恢复前自动备份"
            case "import": "导入的备份"
            case "check": "自检前备份"
            case "first": "最初的设置"
            default: String(name.dropFirst(16))
            }
            return BackupItem(url: url, date: date, label: label)
        }
        .sorted { $0.date > $1.date }
    }

    static func load(_ url: URL) throws -> BackupFile {
        try BackupFile.decode(Data(contentsOf: url))
    }
}
