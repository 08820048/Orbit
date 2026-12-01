import AppKit
import OrbitCore

/// Annotating right on the capture overlay, before the shot is taken, so quick marks need no trip to the editor.
/// Coordinates are pixels of the selected area, origin top-left, y down — the editor's image space — so the result is
/// rendered by `AnnotationRenderer` exactly like an edited screenshot.
@MainActor
final class QuickAnnotator: ObservableObject {
    enum Tool: String, CaseIterable, Identifiable {
        case rectangle, ellipse, arrow, pen, highlight, mosaic, text, marker, eraser
        var id: String { rawValue }

        var title: String {
            switch self {
            case .rectangle: String(localized: "矩形")
            case .ellipse: String(localized: "椭圆")
            case .arrow: String(localized: "箭头")
            case .pen: String(localized: "画笔")
            case .highlight: String(localized: "荧光笔")
            case .mosaic: String(localized: "马赛克")
            case .text: String(localized: "文字")
            case .marker: String(localized: "序号")
            case .eraser: String(localized: "橡皮擦")
            }
        }

        var symbol: String {
            switch self {
            case .rectangle: "square"
            case .ellipse: "circle"
            case .arrow: "arrow-up-right"
            case .pen: "pencil"
            case .highlight: "highlight"
            case .mosaic: "grid-4x4"
            case .text: "letter-t"
            case .marker: "circle-number-1"
            case .eraser: "eraser"
            }
        }

        /// Single-key shortcut while a selection is up (the same letters as in the editor where the tool exists there).
        var key: String {
            switch self {
            case .rectangle: "r"
            case .ellipse: "o"
            case .arrow: "a"
            case .pen: "p"
            case .highlight: "h"
            case .mosaic: "b"
            case .text: "t"
            case .marker: "n"
            case .eraser: "e"
            }
        }

        /// Which style controls the options bar shows for this tool.
        enum Options { case stroke, text, marker, highlight, mosaic, eraser }
        var options: Options {
            switch self {
            case .rectangle, .ellipse, .arrow, .pen: .stroke
            case .text: .text
            case .marker: .marker
            case .highlight: .highlight
            case .mosaic: .mosaic
            case .eraser: .eraser
            }
        }
    }

    @Published var tool: Tool?
    @Published var color: AnnotationColor = .red
    @Published var lineLevel: LineLevel = .medium
    @Published var textLevel: TextLevel = .medium
    @Published var highlightColor: AnnotationColor = AnnotationColor.highlighters[0]
    @Published var mosaicStrength = 2

    @Published private(set) var history = EditHistory()
    /// The shape being drawn (or the text being typed); not in the history until the gesture ends.
    @Published private(set) var draft: Annotation?
    /// The list while the eraser is dragged, so a whole sweep is one undo step.
    @Published private(set) var erasing: [Annotation]?
    /// Set while a text box is open for typing; its annotation is the `draft`.
    @Published private(set) var isTyping = false

    /// Pixels per point of the area being annotated. Sizes are chosen in points so marks look the same on any display.
    var pixelScale: Double = 2
    /// The annotated area in pixels; drawing is kept inside it.
    var imageBounds: CGRect = .zero

    private var start: CGPoint = .zero

    var items: [Annotation] { erasing ?? history.current.items }
    var hasContent: Bool { !history.current.items.isEmpty }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    // MARK: Sizes

    func lineWidth(_ level: LineLevel) -> Double { [2, 4, 7][level.rawValue - 1] * pixelScale }
    func fontSize(_ level: TextLevel) -> Double { [15, 20, 28][level.rawValue - 1] * pixelScale }

    private func make(_ shape: AnnotationShape) -> Annotation {
        var a = Annotation(shape: shape)
        a.color = color
        a.lineWidth = lineWidth(lineLevel)
        a.fontSize = fontSize(textLevel)
        switch shape {
        case .highlight:
            a.color = highlightColor
            a.shadow = false
        case .blur:
            a.blurMode = .pixelate
            a.blurStrength = mosaicStrength
            a.shadow = false
        case .marker:
            a.markerNumber = items.filter { if case .marker = $0.shape { return true }; return false }.count + 1
        default:
            break
        }
        return a
    }

    // MARK: Gestures (image space)

    /// Mouse down inside the area. `tolerance` is how close (in pixels) the eraser has to be to a mark.
    func begin(at p: CGPoint, tolerance: Double) {
        start = p
        switch tool {
        case .rectangle?: draft = make(.rectangle(CGRect(origin: p, size: .zero)))
        case .ellipse?: draft = make(.ellipse(CGRect(origin: p, size: .zero)))
        case .arrow?: draft = make(.arrow(from: p, to: p))
        case .pen?: draft = make(.pen(points: [p]))
        case .highlight?: draft = make(.highlight(CGRect(origin: p, size: .zero)))
        case .mosaic?: draft = make(.blur(CGRect(origin: p, size: .zero)))
        case .marker?: commit(items + [make(.marker(center: p))])
        case .eraser?:
            erasing = history.current.items
            erase(at: p, tolerance: tolerance)
        case .text?, nil:
            break
        }
    }

    func drag(to raw: CGPoint, constrain: Bool, tolerance: Double) {
        let p = CGPoint(x: min(max(raw.x, imageBounds.minX), imageBounds.maxX), y: min(max(raw.y, imageBounds.minY), imageBounds.maxY))
        if erasing != nil { erase(at: p, tolerance: tolerance); return }
        guard var d = draft, !isTyping else { return }
        switch d.shape {
        case .rectangle: d.shape = .rectangle(GeometryTools.rect(from: start, to: p, square: constrain))
        case .ellipse: d.shape = .ellipse(GeometryTools.rect(from: start, to: p, square: constrain))
        case .arrow: d.shape = .arrow(from: start, to: GeometryTools.endpoint(from: start, to: p, snap: constrain))
        case .highlight: d.shape = .highlight(GeometryTools.rect(from: start, to: p, square: false))
        case .blur: d.shape = .blur(GeometryTools.rect(from: start, to: p, square: false))
        case let .pen(points):
            // Samples closer than about half a point add size, not shape.
            if let last = points.last, hypot(p.x - last.x, p.y - last.y) < pixelScale * 0.5 { return }
            d.shape = .pen(points: points + [p])
        default: return
        }
        draft = d
    }

    func end() {
        if let list = erasing {
            erasing = nil
            commit(list)
            return
        }
        guard let d = draft, !isTyping else { return }
        draft = nil
        if isBigEnough(d) { commit(items + [d]) }
    }

    private func erase(at p: CGPoint, tolerance: Double) {
        guard let list = erasing else { return }
        let kept = list.filter { !$0.hit(p, tolerance: tolerance) }
        if kept.count != list.count { erasing = kept }
    }

    private func isBigEnough(_ a: Annotation) -> Bool {
        let min = 3 * pixelScale
        switch a.shape {
        case let .arrow(p, q): return hypot(q.x - p.x, q.y - p.y) >= min * 2
        case let .rectangle(r), let .ellipse(r), let .blur(r), let .highlight(r): return r.width >= min && r.height >= min
        case let .pen(points): return points.count >= 2
        default: return true
        }
    }

    private func commit(_ list: [Annotation]) {
        history.commit(EditSnapshot(items: Annotation.renumbered(list)))
    }

    func undo() {
        cancelGesture()
        history.undo()
    }

    func redo() {
        cancelGesture()
        history.redo()
    }

    private func cancelGesture() {
        draft = nil
        erasing = nil
        isTyping = false
    }

    // MARK: Text

    /// Opens a text box at `p` (its top-left corner) and returns the annotation being typed.
    func beginText(at p: CGPoint) -> Annotation {
        var a = make(.text(origin: p, string: ""))
        a.textBackground = true
        a.textSize = AnnotationRenderer.measureText(" ", fontSize: a.fontSize, background: true)
        draft = a
        isTyping = true
        return a
    }

    func updateText(_ string: String) {
        guard isTyping, var a = draft, case let .text(origin, _) = a.shape else { return }
        a.shape = .text(origin: origin, string: string)
        a.textSize = AnnotationRenderer.measureText(string.isEmpty ? " " : string, fontSize: a.fontSize, background: a.textBackground)
        draft = a
    }

    /// Ends typing: empty text is dropped, anything else becomes one undo step.
    func commitText(_ string: String) {
        guard isTyping, var a = draft, case let .text(origin, _) = a.shape else { return }
        isTyping = false
        draft = nil
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        a.shape = .text(origin: origin, string: string)
        a.textSize = AnnotationRenderer.measureText(string, fontSize: a.fontSize, background: a.textBackground)
        commit(items + [a])
    }

    func cancelText() {
        guard isTyping else { return }
        isTyping = false
        draft = nil
    }

    // MARK: Output

    /// The selected pixels with every mark drawn in.
    func render(on base: CGImage) -> CGImage? {
        AnnotationRenderer.render(base: base, snapshot: history.current)
    }
}
