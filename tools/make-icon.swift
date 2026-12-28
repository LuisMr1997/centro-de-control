// Generates the app icon (all macOS sizes) into CentroDeControl/Resources/Assets.xcassets/AppIcon.appiconset.
// Run: swift tools/make-icon.swift
import AppKit

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .semibold) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        .applying(.init(paletteColors: [.white]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
}

func draw(_ px: Int) -> Data {
    let s = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // macOS grid: 824 pt squircle centred in 1024, soft drop shadow
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill(); shape.fill()
    ctx.restoreGState()

    shape.addClip()
    NSGradient(colors: [NSColor(red: 0.07, green: 0.09, blue: 0.24, alpha: 1),
                        NSColor(red: 0.10, green: 0.23, blue: 0.48, alpha: 1),
                        NSColor(red: 0.02, green: 0.55, blue: 0.62, alpha: 1)])!.draw(in: tile, angle: -60)
    // faint grid = "control panel"
    NSColor.white.withAlphaComponent(0.06).setStroke()
    for i in stride(from: 100.0, through: 924.0, by: 68.0) {
        let v = NSBezierPath(); v.move(to: NSPoint(x: i, y: 100)); v.line(to: NSPoint(x: i, y: 924)); v.lineWidth = 2; v.stroke()
        let h = NSBezierPath(); h.move(to: NSPoint(x: 100, y: i)); h.line(to: NSPoint(x: 924, y: i)); h.lineWidth = 2; h.stroke()
    }
    // top highlight
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: 100, y: 600, width: 824, height: 324), angle: -90)

    // projects stack
    let stack = symbol("square.stack.3d.up.fill", size: 380)
    let ss = stack.size
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    stack.draw(in: NSRect(x: 512 - ss.width / 2 - 40, y: 512 - ss.height / 2 + 40, width: ss.width, height: ss.height))
    ctx.restoreGState()

    // code badge with live (green) ring
    let badge = NSRect(x: 590, y: 170, width: 270, height: 270)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 16, color: NSColor.black.withAlphaComponent(0.4).cgColor)
    let circle = NSBezierPath(ovalIn: badge)
    NSGradient(colors: [NSColor(red: 0.20, green: 0.83, blue: 0.47, alpha: 1),
                        NSColor(red: 0.05, green: 0.60, blue: 0.36, alpha: 1)])!.draw(in: circle, angle: -90)
    ctx.restoreGState()
    NSColor.white.withAlphaComponent(0.9).setStroke()
    let ring = NSBezierPath(ovalIn: badge.insetBy(dx: 9, dy: 9)); ring.lineWidth = 10; ring.stroke()
    let code = symbol("chevron.left.forwardslash.chevron.right", size: 110, weight: .bold)
    let cs = code.size
    code.draw(in: NSRect(x: badge.midX - cs.width / 2, y: badge.midY - cs.height / 2, width: cs.width, height: cs.height))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("CentroDeControl/Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
var images: [[String: String]] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try draw(base * scale).write(to: dir.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(base)x\(base)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: dir.appendingPathComponent("Contents.json"))
try #"{"info":{"author":"xcode","version":1}}"#.write(to: dir.deletingLastPathComponent().appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("ok", dir.path)
