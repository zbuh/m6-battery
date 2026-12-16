// Renders Resources/AppIcon.icns: `swift scripts/make-icon.swift` (run from the project root).
import AppKit

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Standard macOS icon shape: 824pt rounded square centred on a 1024pt canvas.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowBlurRadius = 24
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.black.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.18, blue: 0.24, alpha: 1),
                    NSColor(srgbRed: 0.05, green: 0.06, blue: 0.09, alpha: 1)])!.draw(in: shape, angle: -90)

// Battery ring, three quarters full.
let center = NSPoint(x: 512, y: 512)
let ring = NSBezierPath()
ring.appendArc(withCenter: center, radius: 290, startAngle: 0, endAngle: 360)
ring.lineWidth = 46
NSColor.white.withAlphaComponent(0.12).setStroke()
ring.stroke()
let level = NSBezierPath()
level.appendArc(withCenter: center, radius: 290, startAngle: 90, endAngle: 90 - 270, clockwise: true)
level.lineWidth = 46
level.lineCapStyle = .round
NSColor(srgbRed: 0.20, green: 0.84, blue: 0.42, alpha: 1).setStroke()
level.stroke()

// Mouse glyph.
let config = NSImage.SymbolConfiguration(pointSize: 300, weight: .medium)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
let glyph = NSImage(systemSymbolName: "computermouse.fill", accessibilityDescription: nil)!
    .withSymbolConfiguration(config)!
let g = glyph.size
glyph.draw(in: NSRect(x: center.x - g.width / 2, y: center.y - g.height / 2, width: g.width, height: g.height))

NSGraphicsContext.restoreGraphicsState()

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
let master = iconset.appendingPathComponent("icon_512x512@2x.png")
try rep.representation(using: .png, properties: [:])!.write(to: master)
func run(_ tool: String, _ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512)] {
    try run("/usr/bin/sips", ["-z", "\(px)", "\(px)", master.path, "--out", iconset.appendingPathComponent("icon_\(name).png").path])
}
try run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"])
print("Wrote Resources/AppIcon.icns")
