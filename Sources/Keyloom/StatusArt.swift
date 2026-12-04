import AppKit
import KeyloomCore

/// Draws the menu bar item: how it's connected, the number, the light.
enum StatusArt {
    static func image(_ s: StatusDisplay, lightOpacity: Double, appearance: NSAppearance) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        let textAlpha: CGFloat = s.isDimmed ? 0.5 : 1
        let height: CGFloat = 18
        let icon = linkImage(s.link, height: 12)
        let text = NSAttributedString(string: s.number, attributes: [.font: font])
        let textSize = text.size()
        let lightSize: CGFloat = s.light.shape == .bolt ? 9 : 8
        let gap: CGFloat = 5
        let width = ceil(icon.size.width + gap + textSize.width + gap + lightSize) + 2

        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        appearance.performAsCurrentDrawingAppearance {
            let ink = NSColor.labelColor.withAlphaComponent(textAlpha)
            var x: CGFloat = 1
            tinted(icon, ink).draw(at: NSPoint(x: x, y: (height - icon.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
            x += icon.size.width + gap
            NSAttributedString(string: s.number, attributes: [.font: font, .foregroundColor: ink])
                .draw(at: NSPoint(x: x, y: (height - textSize.height) / 2 + 0.5))
            x += textSize.width + gap
            drawLight(s.light, in: NSRect(x: x, y: (height - lightSize) / 2, width: lightSize, height: lightSize), opacity: lightOpacity)
        }
        image.unlockFocus()
        image.isTemplate = false
        image.accessibilityDescription = "\(s.link.name)，\(s.percent.map { "电量 \($0)%" } ?? "没有电量读数")，\(s.state)"
        return image
    }

    private static func drawLight(_ light: StatusLight, in rect: NSRect, opacity: Double) {
        let color = light.color.nsColor.withAlphaComponent(opacity)
        switch light.shape {
        case .dot:
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
        case .ring:
            color.setStroke()
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
            path.lineWidth = 1.5
            path.stroke()
        case .bolt:
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
            if let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let size = bolt.size
                tinted(bolt, color).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
            }
        }
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let out = NSImage(size: image.size)
        out.lockFocus()
        image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceIn)
        out.unlockFocus()
        return out
    }

    static func linkImage(_ link: KeyboardLink, height: CGFloat) -> NSImage {
        if link == .bluetooth { return bluetooth(height: height) }
        let name = switch link {
        case .wired: "cable.connector"
        case .receiver: "dot.radiowaves.left.and.right"
        default: "keyboard"
        }
        let config = NSImage.SymbolConfiguration(pointSize: height * (link == .wired ? 1 : 0.92), weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: link.name)?.withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// Apple has no Bluetooth symbol, so draw the rune.
    private static func bluetooth(height: CGFloat) -> NSImage {
        let size = NSSize(width: height * 0.62, height: height)
        let image = NSImage(size: size, flipped: true) { _ in
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * size.width, y: y * size.height) }
            let path = NSBezierPath()
            path.move(to: p(0.1, 0.28))
            path.line(to: p(0.88, 0.72))
            path.line(to: p(0.5, 0.95))
            path.line(to: p(0.5, 0.05))
            path.line(to: p(0.88, 0.28))
            path.line(to: p(0.1, 0.72))
            path.lineWidth = max(1.1, height * 0.1)
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
