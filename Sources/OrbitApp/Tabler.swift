import AppKit
import SwiftUI

/// Tabler icons (https://tabler.io/icons, MIT): the outline SVGs in `Resources/Tabler` are parsed once into paths and stroked
/// in the current text colour, so they follow light and dark mode and the stroke width can be tuned (Tabler's own is 2).
enum Tabler {
    /// One parsed icon: its stroked paths and the few that are filled (dots), on Tabler's 24 × 24 grid.
    struct Glyph {
        var stroked = CGMutablePath()
        var filled = CGMutablePath()
    }

    private static var cache: [String: Glyph] = [:]
    private static let lock = NSLock()

    static func glyph(_ name: String) -> Glyph {
        lock.lock(); defer { lock.unlock() }
        if let g = cache[name] { return g }
        var g = Glyph()
        if let url = Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "Tabler"),
           let svg = try? String(contentsOf: url, encoding: .utf8) {
            for element in elements(in: svg) {
                let path = SVGPath.parse(element.d)
                if element.filled { g.filled.addPath(path) } else { g.stroked.addPath(path) }
            }
        } else {
            assertionFailure("Missing Tabler icon \(name)")
        }
        cache[name] = g
        return g
    }

    /// `<path d="…">` elements, skipping Tabler's invisible 24 × 24 bounding path.
    private static func elements(in svg: String) -> [(d: String, filled: Bool)] {
        var out: [(String, Bool)] = []
        var rest = Substring(svg)
        while let start = rest.range(of: "<path") {
            guard let end = rest[start.upperBound...].range(of: ">") else { break }
            let tag = rest[start.lowerBound..<end.upperBound]
            rest = rest[end.upperBound...]
            if tag.contains("stroke=\"none\"") { continue }
            guard let dStart = tag.range(of: " d=\""), let dEnd = tag[dStart.upperBound...].firstIndex(of: "\"") else { continue }
            out.append((String(tag[dStart.upperBound..<dEnd]), tag.contains("fill=\"currentColor\"")))
        }
        return out
    }

    /// The icon as an AppKit image (for menus and the overlays drawn by hand). Template unless a colour is given.
    static func image(_ name: String, size: CGFloat = 16, weight: CGFloat = 1.75, color: NSColor? = nil) -> NSImage {
        let g = glyph(name)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let s = rect.width / 24
            ctx.scaleBy(x: s, y: s)
            let c = (color ?? .black).cgColor
            ctx.setStrokeColor(c); ctx.setFillColor(c)
            ctx.setLineWidth(weight / s)
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.addPath(g.stroked); ctx.strokePath()
            ctx.addPath(g.filled); ctx.fillPath()
            return true
        }
        image.isTemplate = color == nil
        return image
    }
}

/// A Tabler icon in SwiftUI, drawn in the foreground style. `weight` is the stroke width in points at the drawn size.
struct TIcon: View {
    let name: String
    var size: CGFloat = 16
    var weight: CGFloat = 1.6

    init(_ name: String, size: CGFloat = 16, weight: CGFloat = 1.6) {
        self.name = name; self.size = size; self.weight = weight
    }

    var body: some View {
        let g = Tabler.glyph(name)
        let s = size / 24
        let transform = CGAffineTransform(scaleX: s, y: s)
        ZStack {
            Path(g.stroked.copy(using: [transform]) ?? CGMutablePath())
                .stroke(style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
            Path(g.filled.copy(using: [transform]) ?? CGMutablePath())
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Just enough of SVG path syntax for Tabler's outline icons: M L H V C S Q T A Z, absolute and relative.
enum SVGPath {
    static func parse(_ d: String) -> CGPath {
        let path = CGMutablePath()
        var tokens = Tokenizer(d)
        var current = CGPoint.zero, start = CGPoint.zero
        var lastControl: CGPoint?      // for S / T reflections
        var lastCommand: Character = " "
        var command: Character = "M"
        while let c = tokens.nextCommandOrNumber(current: command) {
            command = c
            let rel = command.isLowercase
            func pt() -> CGPoint? {
                guard let x = tokens.number(), let y = tokens.number() else { return nil }
                return rel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            switch Character(command.uppercased()) {
            case "M":
                guard let p = pt() else { return path }
                path.move(to: p); current = p; start = p
                command = rel ? "l" : "L"       // further pairs are line-tos
                lastControl = nil
            case "L":
                guard let p = pt() else { return path }
                path.addLine(to: p); current = p; lastControl = nil
            case "H":
                guard let x = tokens.number() else { return path }
                current = CGPoint(x: rel ? current.x + x : x, y: current.y); path.addLine(to: current); lastControl = nil
            case "V":
                guard let y = tokens.number() else { return path }
                current = CGPoint(x: current.x, y: rel ? current.y + y : y); path.addLine(to: current); lastControl = nil
            case "C":
                guard let c1 = pt(), let c2 = pt(), let p = pt() else { return path }
                path.addCurve(to: p, control1: c1, control2: c2); lastControl = c2; current = p
            case "S":
                let c1 = "CcSs".contains(lastCommand) && lastControl != nil
                    ? CGPoint(x: 2 * current.x - lastControl!.x, y: 2 * current.y - lastControl!.y) : current
                guard let c2 = pt(), let p = pt() else { return path }
                path.addCurve(to: p, control1: c1, control2: c2); lastControl = c2; current = p
            case "Q":
                guard let c1 = pt(), let p = pt() else { return path }
                path.addQuadCurve(to: p, control: c1); lastControl = c1; current = p
            case "T":
                let c1 = "QqTt".contains(lastCommand) && lastControl != nil
                    ? CGPoint(x: 2 * current.x - lastControl!.x, y: 2 * current.y - lastControl!.y) : current
                guard let p = pt() else { return path }
                path.addQuadCurve(to: p, control: c1); lastControl = c1; current = p
            case "A":
                guard let rx = tokens.number(), let ry = tokens.number(), let rot = tokens.number(),
                      let large = tokens.flag(), let sweep = tokens.flag(), let p = pt() else { return path }
                arc(path, from: current, to: p, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
                current = p; lastControl = nil
            case "Z":
                path.closeSubpath(); current = start; lastControl = nil
            default:
                return path
            }
            lastCommand = command
        }
        return path
    }

    /// SVG elliptical arc → cubic Béziers (endpoint to centre parameterisation, W3C SVG implementation notes F.6).
    private static func arc(_ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rxIn: Double, ry ryIn: Double,
                            rotation: Double, large: Bool, sweep: Bool) {
        var rx = abs(rxIn), ry = abs(ryIn)
        guard rx > 0, ry > 0, p0 != p1 else { path.addLine(to: p1); return }
        let phi = rotation * .pi / 180, cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cosP * cx1 - sinP * cy1 + (p0.x + p1.x) / 2
        let cy = sinP * cx1 + cosP * cy1 + (p0.y + p1.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi } else if sweep, delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let step = delta / Double(segments)
        var t = theta1
        for _ in 0..<segments {
            let t2 = t + step
            let k = 4.0 / 3.0 * tan(step / 4)
            func point(_ a: Double) -> CGPoint {
                CGPoint(x: cx + rx * cos(a) * cosP - ry * sin(a) * sinP, y: cy + rx * cos(a) * sinP + ry * sin(a) * cosP)
            }
            func deriv(_ a: Double) -> CGPoint {
                CGPoint(x: -rx * sin(a) * cosP - ry * cos(a) * sinP, y: -rx * sin(a) * sinP + ry * cos(a) * cosP)
            }
            let a = point(t), b = point(t2), da = deriv(t), db = deriv(t2)
            path.addCurve(to: b, control1: CGPoint(x: a.x + k * da.x, y: a.y + k * da.y), control2: CGPoint(x: b.x - k * db.x, y: b.y - k * db.y))
            t = t2
        }
    }

    private struct Tokenizer {
        let chars: [Character]
        var i = 0
        init(_ s: String) { chars = Array(s) }

        mutating func skip() { while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" { i += 1 } }

        /// The next command letter, or (when a number follows) the current command repeated.
        mutating func nextCommandOrNumber(current: Character) -> Character? {
            skip()
            guard i < chars.count else { return nil }
            if chars[i].isLetter, chars[i] != "e", chars[i] != "E" { defer { i += 1 }; return chars[i] }
            return current
        }

        mutating func number() -> Double? {
            skip()
            guard i < chars.count else { return nil }
            var s = ""
            if chars[i] == "-" || chars[i] == "+" { s.append(chars[i]); i += 1 }
            var dot = false, exp = false
            while i < chars.count {
                let c = chars[i]
                if c.isNumber { s.append(c) }
                else if c == ".", !dot, !exp { dot = true; s.append(c) }
                else if (c == "e" || c == "E"), !exp { exp = true; s.append(c); if i + 1 < chars.count, chars[i + 1] == "-" || chars[i + 1] == "+" { i += 1; s.append(chars[i]) } }
                else { break }
                i += 1
            }
            return Double(s)
        }

        /// Arc flags may be written without separators ("a1 1 0 0 1 …" or "a1 1 0 011 …").
        mutating func flag() -> Bool? {
            skip()
            guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { return nil }
            defer { i += 1 }
            return chars[i] == "1"
        }
    }
}
