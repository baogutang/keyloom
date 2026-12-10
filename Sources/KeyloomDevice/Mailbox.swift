import Foundation

/// Reports handed from an IOKit callback queue to the settings queue, which waits for them.
final class Mailbox<Item>: @unchecked Sendable {
    private let condition = NSCondition()
    private var items: [Item] = []
    private let limit: Int

    /// limit: when nobody reads, only the newest this many are kept.
    init(limit: Int) { self.limit = limit }

    func put(_ new: [Item]) {
        guard !new.isEmpty else { return }
        condition.lock()
        items += new
        if items.count > limit { items.removeFirst(items.count - limit) }
        condition.broadcast()
        condition.unlock()
    }

    /// The oldest item, or nil when none came before `deadline`.
    func take(before deadline: DispatchTime) -> Item? {
        condition.lock()
        defer { condition.unlock() }
        while items.isEmpty {
            let now = DispatchTime.now().uptimeNanoseconds
            guard deadline.uptimeNanoseconds > now else { return nil }
            let seconds = Double(deadline.uptimeNanoseconds - now) / 1_000_000_000
            _ = condition.wait(until: Date(timeIntervalSinceNow: seconds))
        }
        return items.removeFirst()
    }

    func clear() {
        condition.lock()
        items.removeAll()
        condition.unlock()
    }
}
