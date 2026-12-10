import AppKit
import KeyloomCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = AppModel()
    private var statusItem: StatusItemController?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        model.start()
        statusItem = StatusItemController(model: model) { [weak self] in self?.showWindow() }
        if !CommandLine.arguments.contains("--quiet") { showWindow() }
        // Only with KEYLOOM_OPEN_PANEL set, for checking where the panel lands.
        if ProcessInfo.processInfo.environment["KEYLOOM_OPEN_PANEL"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.statusItem?.toggle() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    /// Saves lighting still being previewed and gives Caps Lock back to the keyboard before going.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.model.finishUp() }
                group.addTask { try? await Task.sleep(for: .seconds(3)) } // never hold up quitting for long
                await group.next()
                group.cancelAll()
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 830),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Keyloom"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbar = NSToolbar()
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: MainView(model: model))
            w.center()
            w.setFrameAutosaveName("main2")
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }

    // Undo goes to the text being typed, else to key changes, and those only on the keys page.
    @objc private func undoChange() {
        if window?.firstResponder is NSTextView, let typing = window?.undoManager, typing.canUndo { typing.undo() }
        else if model.page == .keys { model.undo() }
    }

    @objc private func redoChange() {
        if window?.firstResponder is NSTextView, let typing = window?.undoManager, typing.canRedo { typing.redo() }
        else if model.page == .keys { model.redo() }
    }

    @objc private func openWindow() { showWindow() }

    @objc private func showPage(_ sender: NSMenuItem) {
        showWindow()
        model.show(AppModel.Page.allCases[sender.tag])
    }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            items.forEach { item.submenu?.addItem($0) }
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            i.tag = tag
            return i
        }
        add("Keyloom", [
            item("关于 Keyloom", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("隐藏 Keyloom", #selector(NSApplication.hide(_:)), "h"), .separator(),
            item("退出 Keyloom", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("编辑", [
            item("撤销", #selector(undoChange), "z", target: self), item("重做", #selector(redoChange), "z", [.command, .shift], target: self), .separator(),
            item("剪切", #selector(NSText.cut(_:)), "x"), item("拷贝", #selector(NSText.copy(_:)), "c"),
            item("粘贴", #selector(NSText.paste(_:)), "v"), item("全选", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("显示", AppModel.Page.allCases.enumerated().map { item($1.rawValue, #selector(showPage(_:)), "\($0 + 1)", target: self, tag: $0) })
        add("窗口", [
            item("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"), item("关闭", #selector(NSWindow.performClose(_:)), "w"),
            item("打开 Keyloom", #selector(openWindow), "0", target: self),
        ])
        return main
    }
}
