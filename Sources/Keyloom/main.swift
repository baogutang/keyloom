import AppKit

let arguments = CommandLine.arguments
if arguments.contains("--check") || arguments.contains("--check-write") {
    let write = arguments.contains("--check-write")
    Task { exit(await DeviceCheck.run(write: write)) }
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    if let i = arguments.firstIndex(of: "--pictures"), i + 1 < arguments.count {
        Pictures.render(to: URL(filePath: arguments[i + 1], directoryHint: .isDirectory))
        exit(0)
    }
    app.run()
}
