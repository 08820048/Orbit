import AppKit
import OrbitCore

/// `smart`: hover to frame a window (or the whole display over the desktop), click to take it, or drag a region; the frame then
/// stays adjustable until it is confirmed. `display`: pick a whole display (full-screen capture on several displays).
enum SelectionMode { case smart, display }

/// What to do with the shot once it is taken.
enum SelectionAction { case save, copy, edit }

enum SelectionResult {
    /// The cropped pixels, ready to save.
    case region(CGImage, scale: Double, area: RegionArea, action: SelectionAction)
    /// A window picked and left as it was: captured on its own, with its rounded corners and shadow.
    case window(CapturableWindow, action: SelectionAction)
    /// A whole display.
    case display(CGImage, scale: Double, action: SelectionAction)
    case cancelled
}

/// Full-screen overlays (one per display) showing the frozen screen, dimmed, where the user picks what to capture.
@MainActor
final class SelectionOverlay {
    enum Handle: CaseIterable { case n, s, e, w, ne, nw, se, sw }

    /// Where the user is in the smart flow.
    enum Phase {
        /// Hovering: a window or the display under the pointer is framed.
        case detecting
        /// Mouse is down but has not moved far enough to be a drag: releasing it takes the framed target.
        case pressing(screen: Int, start: CGPoint)
        /// Dragging out a new region.
        case dragging(screen: Int, start: CGPoint, current: CGPoint, square: Bool)
        /// A selection is waiting to be confirmed; it can still be moved and resized.
        case adjusting
        case moving(start: CGPoint, original: CGRect)
        case resizing(handle: Handle, original: CGRect)
    }

    /// The selection being adjusted, in the coordinates of its screen's overlay view (points, origin bottom-left).
    struct Selection {
        var screen: Int
        var rect: CGRect
        /// Set while the selection is exactly a picked window or display; any change turns it into a plain region.
        var window: CapturableWindow?
        var wholeDisplay: Bool
    }

    private let frozen: [FrozenScreen]
    let windows: [CapturableWindow]
    private(set) var mode: SelectionMode
    private var panels: [OverlayWindow] = []
    private var completion: ((SelectionResult) -> Void)?

    private(set) var phase: Phase = .detecting
    private(set) var selection: Selection?
    private(set) var mouse: NSPoint = NSEvent.mouseLocation

    init(frozen: [FrozenScreen], windows: [CapturableWindow], mode: SelectionMode, completion: @escaping (SelectionResult) -> Void) {
        self.frozen = frozen; self.windows = windows; self.mode = mode; self.completion = completion
    }

    func show() {
        for (i, f) in frozen.enumerated() {
            let panel = OverlayWindow(screen: f.screen)
            let view = OverlayView(frame: NSRect(origin: .zero, size: f.screen.frame.size), index: i, frozen: f, overlay: self)
            panel.contentView = view
            panel.makeKeyAndOrderFront(nil)
            panels.append(panel)
        }
        NSApp.activate(ignoringOtherApps: true)
        refresh()
    }

    /// Called when the mode changes, so the floating menu can follow.
    var onModeChange: ((SelectionMode) -> Void)?

    func setMode(_ new: SelectionMode) {
        guard new != mode else { return }
        mode = new
        phase = .detecting
        selection = nil
        refresh()
        onModeChange?(new)
    }

    // MARK: Queries

    var hoveredScreen: Int? { frozen.firstIndex { $0.screen.frame.contains(mouse) } }
    func displayName(_ index: Int) -> String { frozen[index].screen.localizedName }
    func screenSize(_ index: Int) -> CGSize { frozen[index].screen.frame.size }
    func pixelScale(_ index: Int) -> CGFloat { frozen[index].scale }

    /// While detecting: what a click would take on `index`'s screen — the window under the pointer, or the whole display.
    func hoverTarget(onScreen index: Int) -> (rect: CGRect, window: CapturableWindow?)? {
        guard case .detecting = phase, mode == .smart, hoveredScreen == index else { return nil }
        let screen = frozen[index].screen.frame
        if let w = windows.first(where: { $0.frame.contains(mouse) }) {
            let local = w.frame.offsetBy(dx: -screen.minX, dy: -screen.minY).intersection(CGRect(origin: .zero, size: screen.size))
            if !local.isNull, !local.isEmpty { return (local, w) }
        }
        return (CGRect(origin: .zero, size: screen.size), nil)
    }

    /// The rectangle being dragged out on `index`'s screen.
    func dragRect(onScreen index: Int) -> CGRect? {
        guard case let .dragging(screen, start, current, square) = phase, screen == index else { return nil }
        return Self.rect(from: start, to: current, square: square)
    }

    /// The selection on `index`'s screen, while adjusting.
    func adjustingRect(onScreen index: Int) -> CGRect? {
        guard let s = selection, s.screen == index else { return nil }
        switch phase {
        case .adjusting, .moving, .resizing: return s.rect
        default: return nil
        }
    }

    var isAdjusting: Bool { selection != nil }

    static func rect(from a: CGPoint, to b: CGPoint, square: Bool) -> CGRect {
        var dx = b.x - a.x, dy = b.y - a.y
        if square { let side = max(abs(dx), abs(dy)); dx = dx < 0 ? -side : side; dy = dy < 0 ? -side : side }
        return CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
    }

    static func handlePoints(_ r: CGRect) -> [(Handle, CGPoint)] {
        [(.sw, CGPoint(x: r.minX, y: r.minY)), (.s, CGPoint(x: r.midX, y: r.minY)), (.se, CGPoint(x: r.maxX, y: r.minY)),
         (.w, CGPoint(x: r.minX, y: r.midY)), (.e, CGPoint(x: r.maxX, y: r.midY)),
         (.nw, CGPoint(x: r.minX, y: r.maxY)), (.n, CGPoint(x: r.midX, y: r.maxY)), (.ne, CGPoint(x: r.maxX, y: r.maxY))]
    }

    // MARK: Events (from the views)

    func mouseMoved() {
        mouse = NSEvent.mouseLocation
        refresh()
    }

    func mouseDown(screen: Int, at p: CGPoint, clickCount: Int, handle: Handle?, onToolbar: SelectionAction?) {
        mouse = NSEvent.mouseLocation
        if mode == .display {
            let f = frozen[screen]
            finish(.display(f.image, scale: Double(f.scale), action: .save))
            return
        }
        if let s = selection, s.screen == screen {
            if let onToolbar { confirm(onToolbar); return }
            if let handle { phase = .resizing(handle: handle, original: s.rect); return }
            if s.rect.contains(p) {
                if clickCount >= 2 { confirm(.save); return }
                phase = .moving(start: p, original: s.rect)
                return
            }
        }
        // Anywhere else: start over from this point (a click takes what is under it, a drag draws a new region).
        selection = nil
        phase = .pressing(screen: screen, start: p)
        refresh()
    }

    func mouseDragged(screen: Int, to p: CGPoint, square: Bool) {
        mouse = NSEvent.mouseLocation
        let bounds = CGRect(origin: .zero, size: screenSize(screen))
        switch phase {
        case let .pressing(s, start) where s == screen:
            if hypot(p.x - start.x, p.y - start.y) >= 4 { phase = .dragging(screen: s, start: start, current: p, square: square) }
        case let .dragging(s, start, _, _) where s == screen:
            phase = .dragging(screen: s, start: start, current: clamp(p, in: bounds), square: square)
        case let .moving(start, original):
            guard var sel = selection else { return }
            var r = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            r.origin.x = min(max(0, r.minX), bounds.width - r.width)
            r.origin.y = min(max(0, r.minY), bounds.height - r.height)
            sel.rect = r; sel.window = nil; sel.wholeDisplay = false
            selection = sel
        case let .resizing(handle, original):
            guard var sel = selection else { return }
            sel.rect = Self.resize(original, handle: handle, to: clamp(p, in: bounds))
            sel.window = nil; sel.wholeDisplay = false
            selection = sel
        default:
            break
        }
        refresh()
    }

    func mouseUp(screen: Int) {
        switch phase {
        case let .pressing(s, _) where s == screen:
            // A click: take the framed window or display, still adjustable.
            let screenRect = CGRect(origin: .zero, size: screenSize(s))
            if let w = windows.first(where: { $0.frame.contains(mouse) }) {
                let f = frozen[s].screen.frame
                let local = w.frame.offsetBy(dx: -f.minX, dy: -f.minY).intersection(screenRect)
                selection = Selection(screen: s, rect: local.isNull ? screenRect : local, window: w, wholeDisplay: false)
            } else {
                selection = Selection(screen: s, rect: screenRect, window: nil, wholeDisplay: true)
            }
            phase = .adjusting
        case let .dragging(s, start, current, square) where s == screen:
            let r = Self.rect(from: start, to: current, square: square)
            if r.width >= 4, r.height >= 4 {
                selection = Selection(screen: s, rect: r, window: nil, wholeDisplay: false)
                phase = .adjusting
            } else {
                phase = .detecting
            }
        case .moving, .resizing:
            phase = .adjusting
        default:
            break
        }
        refresh()
    }

    /// Right-click: back to choosing while a selection is up; otherwise leave.
    func rightClick() {
        if selection != nil { selection = nil; phase = .detecting; refresh() } else { cancel() }
    }

    func returnKey() { if selection != nil { confirm(.save) } }

    func nudge(dx: CGFloat, dy: CGFloat) {
        guard var sel = selection, case .adjusting = phase else { return }
        let bounds = CGRect(origin: .zero, size: screenSize(sel.screen))
        var r = sel.rect.offsetBy(dx: dx, dy: dy)
        r.origin.x = min(max(0, r.minX), bounds.width - r.width)
        r.origin.y = min(max(0, r.minY), bounds.height - r.height)
        sel.rect = r; sel.window = nil; sel.wholeDisplay = false
        selection = sel
        refresh()
    }

    func cancel() { finish(.cancelled) }

    /// Takes the selection: as a window (untouched window), a display (untouched display) or a cropped region.
    func confirm(_ action: SelectionAction) {
        guard let sel = selection else { return }
        let f = frozen[sel.screen]
        if let w = sel.window { finish(.window(w, action: action)); return }
        if sel.wholeDisplay { finish(.display(f.image, scale: Double(f.scale), action: action)); return }
        let rect = sel.rect.integral.intersection(CGRect(origin: .zero, size: f.screen.frame.size))
        guard rect.width >= 1, rect.height >= 1, let cropped = f.crop(rect) else { finish(.cancelled); return }
        let area = RegionArea(rect: rect.offsetBy(dx: f.screen.frame.minX, dy: f.screen.frame.minY), screenFrame: f.screen.frame)
        finish(.region(cropped, scale: Double(f.scale), area: area, action: action))
    }

    private func finish(_ result: SelectionResult) {
        guard let done = completion else { return }
        completion = nil
        for p in panels { p.orderOut(nil) }
        panels.removeAll()
        done(result)
    }

    private func clamp(_ p: CGPoint, in r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    static func resize(_ r: CGRect, handle: Handle, to p: CGPoint) -> CGRect {
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        switch handle {
        case .w, .nw, .sw: minX = p.x
        case .e, .ne, .se: maxX = p.x
        default: break
        }
        switch handle {
        case .s, .sw, .se: minY = p.y
        case .n, .nw, .ne: maxY = p.y
        default: break
        }
        let out = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        return CGRect(x: out.minX, y: out.minY, width: max(4, out.width), height: max(4, out.height))
    }

    private func refresh() {
        for p in panels {
            p.contentView?.needsDisplay = true
            if let v = p.contentView { p.invalidateCursorRects(for: v) }
        }
    }
}

final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .screenSaver
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class OverlayView: NSView {
    private let index: Int
    private let frozen: FrozenScreen
    private unowned let overlay: SelectionOverlay
    /// Where the confirm toolbar's buttons were last drawn, for hit testing.
    private var toolbarButtons: [(rect: CGRect, action: SelectionAction?)] = []
    private var toolbarFrame: CGRect?

    init(frame: NSRect, index: Int, frozen: FrozenScreen, overlay: SelectionOverlay) {
        self.index = index; self.frozen = frozen; self.overlay = overlay
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        MainActor.assumeIsolated {
            if overlay.mode == .display { addCursorRect(bounds, cursor: Self.cameraCursor); return }
            addCursorRect(bounds, cursor: .crosshair)
            guard let r = overlay.adjustingRect(onScreen: index) else { return }
            addCursorRect(r, cursor: .openHand)
            for (h, p) in SelectionOverlay.handlePoints(r) {
                let cursor: NSCursor = switch h {
                case .n, .s: .resizeUpDown
                case .e, .w: .resizeLeftRight
                default: .crosshair
                }
                addCursorRect(CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12), cursor: cursor)
            }
            if let t = toolbarFrame { addCursorRect(t, cursor: .arrow) }
        }
    }

    /// A camera in a dark disc: the pointer while choosing which display to capture.
    private static let cameraCursor: NSCursor = {
        let size = NSSize(width: 40, height: 40)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(srgbRed: 0.07, green: 0.09, blue: 0.16, alpha: 0.92).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            NSColor.white.withAlphaComponent(0.5).setStroke()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).stroke()
            let cfg = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold).applying(.init(paletteColors: [.white]))
            if let sym = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = sym.size
                sym.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 20, y: 20))
    }()

    // MARK: Events

    override func mouseMoved(with event: NSEvent) { MainActor.assumeIsolated { overlay.mouseMoved() } }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            // Toolbar first (the close button carries no action and cancels), then the selection's handles.
            if let hit = toolbarButtons.first(where: { $0.rect.contains(p) }) {
                if let action = hit.action { overlay.confirm(action) } else { overlay.cancel() }
                return
            }
            if toolbarFrame?.contains(p) == true { return }
            let handle = overlay.adjustingRect(onScreen: index).flatMap { r in
                SelectionOverlay.handlePoints(r).first { hypot($0.1.x - p.x, $0.1.y - p.y) <= 8 }?.0
            }
            overlay.mouseDown(screen: index, at: p, clickCount: event.clickCount, handle: handle, onToolbar: nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil), square = event.modifierFlags.contains(.shift)
        MainActor.assumeIsolated { overlay.mouseDragged(screen: index, to: p, square: square) }
    }
    override func mouseUp(with event: NSEvent) { MainActor.assumeIsolated { overlay.mouseUp(screen: index) } }
    override func rightMouseDown(with event: NSEvent) { MainActor.assumeIsolated { overlay.rightClick() } }
    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        MainActor.assumeIsolated {
            switch event.keyCode {
            case 53: overlay.cancel()                           // Esc
            case 36, 76: overlay.returnKey()                    // Return
            case 123: overlay.nudge(dx: -step, dy: 0)
            case 124: overlay.nudge(dx: step, dy: 0)
            case 125: overlay.nudge(dx: 0, dy: -step)
            case 126: overlay.nudge(dx: 0, dy: step)
            default: break
            }
        }
    }

    // MARK: Drawing

    private static let ink = NSColor(srgbRed: 0.016, green: 0.03, blue: 0.08, alpha: 0.52)
    private static let blue = NSColor(srgbRed: 0.36, green: 0.62, blue: 1, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        MainActor.assumeIsolated {
            ctx.draw(frozen.image, in: bounds)
            toolbarButtons = []
            toolbarFrame = nil
            if overlay.mode == .display { drawDisplayPicker(); return }

            if let r = overlay.adjustingRect(onScreen: index) {
                dim(except: r)
                drawSelection(r, adjustable: true)
                drawToolbar(below: r)
                drawHint()
            } else if let r = overlay.dragRect(onScreen: index) {
                dim(except: r)
                drawSelection(r, adjustable: false)
                drawHint()
            } else if let target = overlay.hoverTarget(onScreen: index) {
                dim(except: target.rect)
                drawTarget(target.rect, window: target.window)
                drawHint()
            } else {
                // Another display is active, or a selection lives elsewhere.
                Self.ink.setFill()
                bounds.fill()
            }
        }
        window?.invalidateCursorRects(for: self)
    }

    private func dim(except hole: CGRect) {
        let dim = NSBezierPath(rect: bounds)
        dim.appendRect(hole)
        dim.windingRule = .evenOdd
        Self.ink.setFill()
        dim.fill()
    }

    private func drawDisplayPicker() {
        let hovered = overlay.hoveredScreen == index
        if !hovered {
            Self.ink.setFill()
            bounds.fill()
        } else {
            Self.blue.withAlphaComponent(0.12).setFill()
            bounds.fill()
            Self.blue.setStroke()
            let border = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2))
            border.lineWidth = 4
            border.stroke()
            drawPill([(overlay.displayName(index), true), ("\(Int(frozen.image.width)) × \(Int(frozen.image.height))", false)],
                     at: CGPoint(x: bounds.midX - 90, y: bounds.midY + 40), height: 30)
        }
        drawPill([(String(localized: "点击选择要截取的显示器"), false), ("Esc", true), (String(localized: "取消"), false)], at: nil, height: 34)
    }

    /// The window (or the whole display) a click would take.
    private func drawTarget(_ r: CGRect, window w: CapturableWindow?) {
        Self.blue.withAlphaComponent(0.10).setFill()
        let shape = w == nil ? NSBezierPath(rect: r) : NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
        shape.fill()
        Self.blue.setStroke()
        let inset: CGFloat = w == nil ? 2 : 1
        let border = w == nil ? NSBezierPath(rect: r.insetBy(dx: inset, dy: inset)) : NSBezierPath(roundedRect: r.insetBy(dx: inset, dy: inset), xRadius: 10, yRadius: 10)
        border.lineWidth = w == nil ? 4 : 2
        border.stroke()
        let name = w.map { $0.title.isEmpty ? String(localized: "窗口") : $0.title } ?? overlay.displayName(index)
        let size = "\(Int(r.width.rounded())) × \(Int(r.height.rounded()))"
        let y = r.maxY + 8 + 28 > bounds.height ? r.maxY - 8 - 28 : r.maxY + 8
        drawPill([(name, true), (size, false)], at: CGPoint(x: max(8, r.minX + (w == nil ? 12 : 0)), y: y), height: 28)
    }

    private func drawSelection(_ r: CGRect, adjustable: Bool) {
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.5
        border.stroke()
        for (_, p) in SelectionOverlay.handlePoints(r) {
            let h = NSBezierPath(roundedRect: NSRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10), xRadius: 2, yRadius: 2)
            NSColor.white.setFill(); h.fill()
            NSColor.black.withAlphaComponent(0.4).setStroke(); h.lineWidth = 0.5; h.stroke()
        }
        // Size in pixels, as it will be saved.
        let s = overlay.pixelScale(index)
        let label = "\(Int((r.width * s).rounded())) × \(Int((r.height * s).rounded()))"
        let y = r.maxY + 8 + 26 > bounds.height ? r.maxY - 8 - 26 : r.maxY + 8
        drawPill([(label, false)], at: CGPoint(x: max(8, r.minX + (r.maxY + 34 > bounds.height ? 8 : 0)), y: y), height: 26)
    }

    /// 取消 · 标注 · 复制 · 保存, under the selection's bottom-right corner (or above it, or inside it, whichever fits).
    private func drawToolbar(below r: CGRect) {
        let items: [(symbol: String, title: String?, action: SelectionAction?)] = [
            ("xmark", nil, nil),
            ("pencil.tip.crop.circle", String(localized: "标注"), .edit),
            ("doc.on.doc", String(localized: "复制"), .copy),
            ("checkmark", String(localized: "保存"), .save),
        ]
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let pad: CGFloat = 5, h: CGFloat = 34, gap: CGFloat = 2
        let widths: [CGFloat] = items.map { item in
            guard let t = item.title else { return 36 }
            return 16 + 6 + (t as NSString).size(withAttributes: [.font: font]).width + 22
        }
        let w = widths.reduce(0, +) + gap * CGFloat(items.count - 1) + pad * 2
        let height = h + pad * 2
        var origin = CGPoint(x: r.maxX - w, y: r.minY - 8 - height)
        if origin.y < 8 { origin.y = r.maxY + 8 + height < bounds.height - 40 ? r.maxY + 8 : r.minY + 8 }
        origin.x = min(max(8, origin.x), bounds.width - w - 8)
        let frame = CGRect(origin: origin, size: CGSize(width: w, height: height))
        toolbarFrame = frame

        let bg = NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12)
        NSColor(srgbRed: 0.106, green: 0.122, blue: 0.169, alpha: 0.98).setFill()
        bg.fill()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        bg.lineWidth = 0.5
        bg.stroke()

        var x = frame.minX + pad
        for (i, item) in items.enumerated() {
            let b = CGRect(x: x, y: frame.minY + pad, width: widths[i], height: h)
            if item.action == .save {
                NSColor(srgbRed: 0.231, green: 0.51, blue: 0.965, alpha: 1).setFill()
                NSBezierPath(roundedRect: b, xRadius: 8, yRadius: 8).fill()
            }
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [.white]))
            let sym = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.title)?.withSymbolConfiguration(cfg)
            if let t = item.title {
                let symSize = sym?.size ?? .zero
                sym?.draw(in: CGRect(x: b.minX + 11, y: b.midY - symSize.height / 2, width: symSize.width, height: symSize.height))
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
                let ts = (t as NSString).size(withAttributes: attrs)
                (t as NSString).draw(at: CGPoint(x: b.minX + 11 + 16 + 6, y: b.midY - ts.height / 2), withAttributes: attrs)
            } else if let sym {
                sym.draw(in: CGRect(x: b.midX - sym.size.width / 2, y: b.midY - sym.size.height / 2, width: sym.size.width, height: sym.size.height))
            }
            toolbarButtons.append((b, item.action))
            x += widths[i] + gap
        }
    }

    private func drawHint() {
        let parts: [(String, Bool)] = MainActor.assumeIsolated { overlay.isAdjusting }
            ? [(String(localized: "拖动边角调整"), false), (String(localized: "框内拖动移动"), false), ("↩", true), (String(localized: "或双击保存"), false),
               (String(localized: "右键"), true), (String(localized: "重新选择"), false), ("Esc", true), (String(localized: "取消"), false)]
            : [(String(localized: "点击截取此窗口"), false), (String(localized: "拖动自选区域"), false), ("⇧", true), (String(localized: "锁定比例"), false),
               (String(localized: "桌面空白处 = 整块屏幕"), false), ("Esc", true), (String(localized: "取消"), false)]
        drawPill(parts, at: nil, height: 34)
    }

    /// A dark rounded label. Segments flagged `true` are emphasised (keys, titles). `at == nil` centres it near the bottom.
    private func drawPill(_ parts: [(String, Bool)], at origin: CGPoint?, height: CGFloat) {
        let text = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            let key = part.1
            text.append(NSAttributedString(string: (i == 0 ? "" : "  ") + part.0, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: key ? .semibold : .regular),
                .foregroundColor: key ? NSColor.white : NSColor.white.withAlphaComponent(0.78),
            ]))
        }
        let size = text.size()
        let w = size.width + 26
        let o = origin ?? CGPoint(x: (bounds.width - w) / 2, y: 46)
        let rect = NSRect(x: min(max(8, o.x), max(8, bounds.width - w - 8)), y: o.y, width: w, height: height)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.07, green: 0.09, blue: 0.16, alpha: 0.92).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        text.draw(at: NSPoint(x: rect.minX + 13, y: rect.minY + (height - size.height) / 2))
    }
}
