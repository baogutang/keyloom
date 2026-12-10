import AppKit
import KeyloomCore
import Observation
import SwiftUI

final class StatusItemController: NSObject {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var host: NSHostingController<PanelView>?
    private var timer: Timer?
    private var shown: (display: StatusDisplay, opacity: Double, dark: Bool)?
    private var appearanceWatch: NSKeyValueObservation?

    init(model: AppModel, openWindow: @escaping () -> Void) {
        self.model = model
        super.init()
        let panel = PanelView(model: model, openWindow: { [weak self] in
            self?.popover.performClose(nil)
            openWindow()
        })
        let host = NSHostingController(rootView: panel)
        // Let the popover do the resizing, so it stays pinned under the icon.
        host.sizingOptions = [.preferredContentSize]
        self.host = host
        popover.contentViewController = host
        popover.behavior = .transient
        item.button?.target = self
        item.button?.action = #selector(toggle)
        appearanceWatch = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.draw() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(settingsChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        follow()
    }

    @objc private func settingsChanged() { follow() }

    @objc func toggle() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            // Measure first: a popover that shrinks after it opens leaves a gap under the menu bar.
            if let view = host?.view {
                view.layoutSubtreeIfNeeded()
                popover.contentSize = view.fittingSize
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// Redraws whenever the status changes; runs a timer only while the light has to move.
    private func follow() {
        let display = withObservationTracking { model.status } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        timer?.invalidate()
        timer = nil
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let interval = frameInterval(display.light.motion) {
            let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw() }
            }
            t.tolerance = interval / 4
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        draw()
    }

    private func frameInterval(_ motion: StatusLight.Motion) -> TimeInterval? {
        switch motion {
        case .steady: nil
        case .blink: 0.1
        case .breathe: 1 / 10
        }
    }

    private func draw() {
        guard let button = item.button else { return }
        let display = model.status
        let moving = timer != nil
        let opacity: Double = switch display.light.motion {
        case let .blink(period), let .breathe(period): moving ? LightMotion.opacity(display.light.motion, Date().timeIntervalSinceReferenceDate, period) : 1
        case .steady: 1
        }
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if let shown, shown.display == display, abs(shown.opacity - opacity) < 0.02, shown.dark == dark { return }
        shown = (display, opacity, dark)
        button.image = StatusArt.image(display, lightOpacity: opacity, appearance: button.effectiveAppearance)
        button.toolTip = [display.link.name, display.percent.map { "\($0)%" }, display.state].compactMap(\.self).joined(separator: " · ")
    }
}
