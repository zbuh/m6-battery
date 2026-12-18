import AppKit

/// Draws the menu bar item as one template image: mouse glyph, optional percentage and a
/// battery shaped like the system one, filled in proportion to the charge.
enum MenuBarIcon {
    static func image(level: Int?, charging: Bool, dimmed: Bool, showPercent: Bool) -> NSImage {
        let height: CGFloat = 16
        let gap: CGFloat = 4
        let mouse = symbol("computermouse.fill", size: 12)
        let text: NSAttributedString? = showPercent && level != nil
            ? NSAttributedString(string: "\(level!)%", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.black.withAlphaComponent(dimmed ? 0.5 : 1),
            ])
            : nil
        let body = NSSize(width: 22, height: 11)
        let nubWidth: CGFloat = 1.5
        let textWidth = text.map { ceil($0.size().width) + gap } ?? 0
        let width = mouse.size.width + gap + textWidth + body.width + 1 + nubWidth

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            mouse.draw(in: NSRect(x: x, y: (height - mouse.size.height) / 2, width: mouse.size.width, height: mouse.size.height))
            x += mouse.size.width + gap

            if let text {
                let size = text.size()
                text.draw(at: NSPoint(x: x, y: (height - size.height) / 2))
                x += textWidth
            }

            let frame = NSRect(x: x, y: (height - body.height) / 2, width: body.width, height: body.height)
            NSColor.black.withAlphaComponent(0.45).set()
            let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.2, yRadius: 3.2)
            outline.lineWidth = 1
            outline.stroke()
            NSBezierPath(roundedRect: NSRect(x: frame.maxX + 1, y: frame.midY - 2, width: nubWidth, height: 4),
                         xRadius: 0.75, yRadius: 0.75).fill()

            if let level {
                let inner = frame.insetBy(dx: 2, dy: 2)
                let fillWidth = max(inner.width * CGFloat(min(max(level, 0), 100)) / 100, 2)
                NSColor.black.withAlphaComponent(dimmed ? 0.4 : 1).set()
                NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: fillWidth, height: inner.height),
                             xRadius: 1.6, yRadius: 1.6).fill()
            }

            if charging {
                // Punch a slightly larger bolt out of the fill, then draw the bolt itself.
                let halo = symbol("bolt.fill", size: 11)
                let bolt = symbol("bolt.fill", size: 8)
                halo.draw(in: centered(halo.size, in: frame), from: .zero, operation: .destinationOut, fraction: 1)
                bolt.draw(in: centered(bolt.size, in: frame))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func symbol(_ name: String, size: CGFloat) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
    }

    private static func centered(_ size: NSSize, in rect: NSRect) -> NSRect {
        NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }
}
