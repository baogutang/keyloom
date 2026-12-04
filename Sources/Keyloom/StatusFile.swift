import Foundation
import KeyloomCore

/// A small file other scripts can read: link, percent and when it was read.
enum StatusFile {
    private struct Content: Codable, Equatable {
        var version = 1
        var link: KeyboardLink
        var percent: Int?
        var power: BatteryReading.Power?
        var read_at: Date?
        var problem: String?
    }

    private static var last: Content?
    static let url = BackupStore.supportFolder.appending(path: "status.json")

    static func write(_ status: StatusDisplay, reading: BatteryReading?, problem: String?) {
        let content = Content(link: status.link, percent: reading?.percent, power: reading?.power, read_at: reading?.date, problem: problem)
        guard content != last else { return }
        last = content
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: BackupStore.supportFolder, withIntermediateDirectories: true)
        try? encoder.encode(content).write(to: url, options: .atomic)
    }
}
