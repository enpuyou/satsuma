import AppKit

/// An app's own icon, trimmed and measured so that every icon sits well in the same small tile.
struct AppIcon: Equatable {
    let image: NSImage
    let fills: Bool    // a rounded square, which becomes the tile itself; anything else sits on a plate
    let light: Bool    // mostly pale, so it needs a dark plate

    static func == (a: AppIcon, b: AppIcon) -> Bool { a.image === b.image }

    static func read(_ path: String) -> AppIcon? {
        guard let source = NSImage(contentsOfFile: path), source.isValid, source.size.width > 0, source.size.height > 0 else { return nil }
        let n = 96
        func draw(_ from: NSRect, _ to: NSRect) -> NSBitmapImageRep? {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                             isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.current?.imageInterpolation = .high
            source.draw(in: to, from: from, operation: .copy, fraction: 1)
            return rep
        }
        let box = NSRect(x: 0, y: 0, width: n, height: n), size = source.size, side = max(size.width, size.height)
        let k = CGFloat(n) / side
        let whole = NSRect(x: (CGFloat(n) - size.width * k) / 2, y: (CGFloat(n) - size.height * k) / 2, width: size.width * k, height: size.height * k)
        guard let first = draw(NSRect(origin: .zero, size: size), whole), let px = first.bitmapData else { return nil }

        // The part that is really drawn, leaving out clear margins and soft shadows.
        var x0 = n, x1 = -1, y0 = n, y1 = -1, solid = 0, bright = 0.0
        for y in 0..<n { for x in 0..<n {
            let i = y * first.bytesPerRow + x * 4
            guard px[i + 3] > 140 else { continue }
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            solid += 1
            bright += (0.3 * Double(px[i]) + 0.59 * Double(px[i + 1]) + 0.11 * Double(px[i + 2])) / 255
        } }
        guard solid > 20 else { return nil }
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        let fills = Double(solid) / Double(w * h) > 0.9 && abs(w - h) <= 4
        // Back to the picture's own measure, where up is up.
        let edge = CGFloat(max(w, h)) / k
        let middle = NSPoint(x: (CGFloat(x0 + x1 + 1) / 2 - whole.minX) / k, y: (CGFloat(n) - CGFloat(y0 + y1 + 1) / 2 - whole.minY) / k)
        guard let rep = draw(NSRect(x: middle.x - edge / 2, y: middle.y - edge / 2, width: edge, height: edge), box) else { return nil }
        let image = NSImage(size: NSSize(width: 18, height: 18))
        image.addRepresentation(rep)
        return AppIcon(image: image, fills: fills, light: bright / Double(solid) > 0.72)
    }
}
