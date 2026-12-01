import AppKit

/// The magnifier next to the pointer while choosing what to capture: the pixels around the pointer enlarged, its pixel
/// position, and the colour under it, which `C` copies (as HEX or RGB, toggled with Shift).
enum ColorLoupe {
    /// A colour read from the frozen screen, in sRGB.
    struct Sample: Equatable {
        var r: Int, g: Int, b: Int
        var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
        var rgb: String { "rgb(\(r), \(g), \(b))" }
        func text(hex useHex: Bool) -> String { useHex ? hex : rgb }
        var color: NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
    }

    /// Whether the value is shown and copied as HEX (otherwise RGB). Remembered across captures.
    static var usesHex: Bool {
        get { UserDefaults.standard.object(forKey: "orbit.shot.colorHex") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "orbit.shot.colorHex") }
    }

    private static let columns = 19, rows = 15, cell: CGFloat = 8
    private static let infoHeight: CGFloat = 82

    /// The pixel (image space: origin top-left) under `p`, a point in the screen's overlay view (origin bottom-left).
    static func pixel(at p: CGPoint, in image: CGImage, scale: CGFloat, viewHeight: CGFloat) -> (x: Int, y: Int) {
        let x = Int((p.x * scale).rounded(.down)), y = Int(((viewHeight - p.y) * scale).rounded(.down))
        return (min(max(0, x), image.width - 1), min(max(0, y), image.height - 1))
    }

    /// The colour of one pixel, converted to sRGB.
    static func sample(_ image: CGImage, x: Int, y: Int) -> Sample? {
        guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return drawn ? Sample(r: Int(data[0]), g: Int(data[1]), b: Int(data[2])) : nil
    }

    /// Draws the loupe for the pointer at `p` (overlay view points), kept inside `bounds`.
    static func draw(at p: CGPoint, image: CGImage, scale: CGFloat, bounds: CGRect, useHex: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let (px, py) = pixel(at: p, in: image, scale: scale, viewHeight: bounds.height)
        let sample = sample(image, x: px, y: py)
        let w = CGFloat(columns) * cell, zoomH = CGFloat(rows) * cell, h = zoomH + infoHeight

        // Down-right of the pointer; flipped to the other side near an edge.
        var origin = CGPoint(x: p.x + 22, y: p.y - 22 - h)
        if origin.x + w > bounds.maxX - 6 { origin.x = p.x - 22 - w }
        if origin.y < bounds.minY + 6 { origin.y = p.y + 22 }
        let frame = CGRect(origin: origin, size: CGSize(width: w, height: h))
        let zoom = CGRect(x: frame.minX, y: frame.maxY - zoomH, width: w, height: zoomH)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: CGColor(gray: 0, alpha: 0.45))
        ctx.setFillColor(CGColor(srgbRed: 30/255, green: 30/255, blue: 32/255, alpha: 0.96))
        ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()

        // Enlarged pixels, nearest-neighbour. Near the screen edge only part of the grid has pixels; the rest stays dark.
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        let wanted = CGRect(x: px - columns / 2, y: py - rows / 2, width: columns, height: rows)
        let have = wanted.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !have.isNull, let patch = image.cropping(to: have) {
            let top = zoom.maxY - (have.minY - wanted.minY) * cell
            let dst = CGRect(x: zoom.minX + (have.minX - wanted.minX) * cell, y: top - have.height * cell,
                             width: have.width * cell, height: have.height * cell)
            ctx.interpolationQuality = .none
            ctx.draw(patch, in: dst)
        }
        // The pointer's row and column, then the pixel itself.
        let center = CGRect(x: zoom.minX + CGFloat(columns / 2) * cell, y: zoom.maxY - CGFloat(rows / 2 + 1) * cell, width: cell, height: cell)
        ctx.setFillColor(CGColor(srgbRed: 10/255, green: 132/255, blue: 1, alpha: 0.18))
        ctx.fill(CGRect(x: zoom.minX, y: center.minY, width: zoom.width, height: cell))
        ctx.fill(CGRect(x: center.minX, y: zoom.minY, width: cell, height: zoom.height))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.8)); ctx.setLineWidth(1)
        ctx.stroke(center.insetBy(dx: -0.5, dy: -0.5))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.stroke(center.insetBy(dx: 0.5, dy: 0.5))
        ctx.restoreGState()

        // Position, colour, keys.
        let lineH: CGFloat = 18
        var y = zoom.minY - 6 - lineH
        func centered(_ text: NSAttributedString, swatch: NSColor? = nil) {
            let size = text.size()
            let swatchW: CGFloat = swatch == nil ? 0 : 18
            let x = frame.midX - (size.width + swatchW) / 2
            if let swatch {
                let sw = CGRect(x: x, y: y + (lineH - 12) / 2, width: 12, height: 12)
                swatch.setFill(); NSBezierPath(roundedRect: sw, xRadius: 3, yRadius: 3).fill()
                NSColor.white.withAlphaComponent(0.5).setStroke()
                let border = NSBezierPath(roundedRect: sw.insetBy(dx: 0.25, dy: 0.25), xRadius: 3, yRadius: 3); border.lineWidth = 0.5; border.stroke()
            }
            text.draw(at: CGPoint(x: x + swatchW, y: y + (lineH - size.height) / 2))
            y -= lineH
        }
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        centered(NSAttributedString(string: "\(px), \(py)", attributes: [.font: mono, .foregroundColor: NSColor.white.withAlphaComponent(0.72)]))
        if let sample {
            centered(NSAttributedString(string: sample.text(hex: useHex), attributes: [.font: mono, .foregroundColor: NSColor.white]), swatch: sample.color)
        }
        centered(keyLine("C", String(localized: "复制颜色值")))
        centered(keyLine("⇧", String(localized: "切换 RGB/HEX")))
    }

    private static func keyLine(_ key: String, _ label: String) -> NSAttributedString {
        let s = NSMutableAttributedString(string: key, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white])
        s.append(NSAttributedString(string: "  " + label, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white.withAlphaComponent(0.72)]))
        return s
    }
}
