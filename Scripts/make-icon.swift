import AppKit

// Draws the app icon: one orange keycap with a small green light.
let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
func hex(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(px) / 1024)
    transform.concat()
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    NSGradient(starting: hex(0x3A4048), ending: hex(0x181B1F))!.draw(in: box(100, 100, 824, 824, 186), angle: -90)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = hex(0xFF7A3D).withAlphaComponent(0.75)
    glow.shadowBlurRadius = 120 * CGFloat(px) / 1024
    glow.set()
    hex(0xA8400F).setFill()
    box(262, 232, 500, 520, 104).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: hex(0xFF9A63), ending: hex(0xF0662A))!.draw(in: box(296, 306, 432, 420, 84), angle: -90)
    let font = NSFont.systemFont(ofSize: 290, weight: .bold)
    let rounded = NSFont(descriptor: font.fontDescriptor.withDesign(.rounded)!, size: 290)!
    let k = NSAttributedString(string: "K", attributes: [.font: rounded, .foregroundColor: hex(0x2A1206)])
    k.draw(at: NSPoint(x: 512 - k.size().width / 2, y: 516 - k.size().height / 2))
    hex(0x3DDC6B).setFill()
    NSBezierPath(ovalIn: NSRect(x: 760, y: 760, width: 74, height: 74)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}
