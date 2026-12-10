import AppKit
import KeyloomCore
import SwiftUI

/// `Keyloom --pictures <folder>` draws every page and every menu bar state to PNG files, to check how they look.
enum Pictures {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let file = (try? BackupStore.load(BackupStore.lastRead)) ?? BackupStore.list().first.flatMap({ try? BackupStore.load($0.url) }) else {
            return print("no saved keyboard copy to draw")
        }
        for dark in [false, true] {
            let name = dark ? "dark" : "light"
            for page in AppModel.Page.allCases {
                let model = AppModel()
                var s = file.snapshot
                s.set(0x7E0C, layer: 0, KeyPosition(0, 16))
                s.set(0x0806, layer: 0, KeyPosition(0, 9))
                let sample: [MacroStep] = [.down(0xE3), .tap(0x06), .up(0xE3), .delay(80), .text("Hello from Keyloom!")]
                s.macros = (try? MacroCodec.encode([sample], capacity: s.macros.count)) ?? s.macros
                model.showSample(s, original: file.snapshot, link: .receiver, reading: BatteryReading(percent: 86, power: .battery, date: Date()))
                model.page = page
                model.selected = page == .keys ? KeyPosition(0, 9) : nil
                save(MainView(model: model).environment(\.frozenClock, 1300), CGSize(width: 1280, height: 830), dark, folder.appending(path: "\(name)-\(page).png"))
            }
            let offline = AppModel()
            offline.showSample(file.snapshot, original: file.snapshot, link: .bluetooth, access: .offline, reading: BatteryReading(percent: 64, power: .unknown, date: Date()))
            save(MainView(model: offline).environment(\.frozenClock, 1300), CGSize(width: 1280, height: 830), dark, folder.appending(path: "\(name)-bluetooth.png"))
            save(MainView(model: offline).environment(\.frozenClock, 1300), CGSize(width: 1100, height: 720), dark, folder.appending(path: "\(name)-smallest.png"))
            save(PanelView(model: offline, openWindow: {}).background(Theme.background), CGSize(width: 270, height: 330), dark, folder.appending(path: "\(name)-panel.png"))
            save(StatusSheet(), CGSize(width: 640, height: 420), dark, folder.appending(path: "\(name)-status.png"))
        }
    }

    private static func save(_ view: some View, _ size: CGSize, _ dark: Bool, _ url: URL) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

private struct StatusSheet: View {
    private var rows: [(String, StatusDisplay)] {
        let now = Date()
        func r(_ p: Int, _ power: BatteryReading.Power = .battery, ago: TimeInterval = 0) -> BatteryReading { BatteryReading(percent: p, power: power, date: now.addingTimeInterval(-ago)) }
        func d(_ link: KeyboardLink, _ reading: BatteryReading?) -> StatusDisplay { .make(link: link, reading: reading, level: nil, now: now) }
        return [
            ("51% 以上", d(.bluetooth, r(86))), ("21%–50%", d(.receiver, r(38))), ("11%–20%，2 秒闪一次", d(.receiver, r(16))),
            ("10% 以下，1 秒闪一次", d(.bluetooth, r(7))), ("充电中，慢慢明暗", d(.wired, r(62, .charging))), ("已充满", d(.wired, r(100, .full))),
            ("读数超过 10 分钟", d(.bluetooth, r(73, ago: 900))), ("连着但没有读数", d(.receiver, nil)), ("没连上", d(.none, nil)),
        ]
    }

    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 30, verticalSpacing: 14) {
            ForEach(rows, id: \.0) { name, s in
                GridRow {
                    Text(name)
                    Image(nsImage: StatusArt.image(s, lightOpacity: 1, appearance: NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!)).scaleEffect(1.4, anchor: .leading).frame(width: 130, alignment: .leading)
                    Text(s.state).foregroundStyle(Theme.secondary)
                }
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
