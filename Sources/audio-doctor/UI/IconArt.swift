import AppKit

/// The Audio Doctor mark: a pair of headphones with a heartbeat running
/// between the ear cups. One drawing feeds the menu-bar glyph and the app
/// icon, so the two can never drift apart.
enum IconArt {
    /// Draw the mark into `rect` with the current fill/stroke colour.
    static func drawGlyph(in rect: NSRect) {
        let s = min(rect.width, rect.height)
        let o = NSPoint(x: rect.midX - s / 2, y: rect.midY - s / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: o.x + x * s, y: o.y + y * s) }

        let band = NSBezierPath()
        band.appendArc(withCenter: p(0.5, 0.48), radius: 0.36 * s, startAngle: 172, endAngle: 8, clockwise: true)
        band.lineWidth = 0.085 * s
        band.lineCapStyle = .round
        band.stroke()

        for x in [0.08, 0.70] as [CGFloat] {
            NSBezierPath(roundedRect: NSRect(origin: p(x, 0.14), size: NSSize(width: 0.22 * s, height: 0.38 * s)),
                         xRadius: 0.08 * s, yRadius: 0.08 * s).fill()
        }

        let pulse = NSBezierPath()
        pulse.move(to: p(0.33, 0.33))
        pulse.line(to: p(0.42, 0.33))
        pulse.line(to: p(0.47, 0.50))
        pulse.line(to: p(0.53, 0.12))
        pulse.line(to: p(0.58, 0.33))
        pulse.line(to: p(0.67, 0.33))
        pulse.lineWidth = 0.065 * s
        pulse.lineCapStyle = .round
        pulse.lineJoinStyle = .round
        pulse.stroke()
    }

    /// The menu-bar image. Plain state is a template so macOS tints it; a
    /// warning adds a coloured dot, and healing off dims the glyph.
    static func menuBarImage(badge: NSColor?, dimmed: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        if badge == nil {
            let img = NSImage(size: size, flipped: false) { r in
                NSColor.black.withAlphaComponent(dimmed ? 0.45 : 1).set()
                drawGlyph(in: r.insetBy(dx: 1.5, dy: 0.5))
                return true
            }
            img.isTemplate = true
            return img
        }
        // Not a template, so the dot keeps its colour; the glyph uses the
        // label colour, which resolves against the menu bar's appearance at draw time.
        return NSImage(size: size, flipped: false) { r in
            NSColor.labelColor.withAlphaComponent(dimmed ? 0.45 : 1).set()
            drawGlyph(in: r.insetBy(dx: 1.5, dy: 0.5))
            NSColor.windowBackgroundColor.set()
            NSBezierPath(ovalIn: NSRect(x: r.maxX - 8, y: r.maxY - 8, width: 8, height: 8)).fill()
            badge!.set()
            NSBezierPath(ovalIn: NSRect(x: r.maxX - 7, y: r.maxY - 7, width: 6, height: 6)).fill()
            return true
        }
    }

    /// The full-colour app icon at any pixel size.
    static func appIcon(pixels: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let n = CGFloat(pixels)
        // Apple's icon grid: the tile sits inside a ~10% margin.
        let tile = NSRect(x: n * 0.1, y: n * 0.1, width: n * 0.8, height: n * 0.8)
        let shape = NSBezierPath(roundedRect: tile, xRadius: n * 0.18, yRadius: n * 0.18)

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = n * 0.025
        shadow.shadowOffset = NSSize(width: 0, height: -n * 0.012)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.black.set()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGradient(colors: [NSColor(srgbRed: 0.13, green: 0.78, blue: 0.72, alpha: 1),
                            NSColor(srgbRed: 0.27, green: 0.33, blue: 0.86, alpha: 1)])!
            .draw(in: shape, angle: -60)
        // A soft top sheen gives the tile some depth.
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
            .draw(in: NSBezierPath(roundedRect: tile, xRadius: n * 0.18, yRadius: n * 0.18), angle: -90)

        NSColor.white.set()
        drawGlyph(in: tile.insetBy(dx: tile.width * 0.17, dy: tile.height * 0.17))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Drawn once: a picture this size is 4 MB, and the panel asks for it each time it is redrawn.
    static func appIconImage() -> NSImage { shared }
    private static let shared: NSImage = {
        let img = NSImage(size: NSSize(width: 512, height: 512))
        for pixels in [128, 1024] { img.addRepresentation(appIcon(pixels: pixels)) }
        return img
    }()

    /// `audio-doctor --render-icon <dir>`: write an .iconset for iconutil.
    static func writeIconset(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                let data = appIcon(pixels: base * scale).representation(using: .png, properties: [:])!
                try data.write(to: dir.appendingPathComponent(name))
            }
        }
    }
}
