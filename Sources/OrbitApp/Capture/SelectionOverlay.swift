import AppKit
import Combine
import OrbitCore
import SwiftUI

/// `smart`: hover to frame a window (or the whole display over the desktop), click to take it, or drag a region; the frame then
/// stays adjustable until it is confirmed. `display`: pick a whole display (full-screen capture on several displays).
enum SelectionMode { case smart, display }

/// What to do with the shot once it is taken.
enum SelectionAction { case save, copy, edit, pin }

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

    /// Marks drawn on the selection before it is taken (the toolbar's tools).
    let annotator = QuickAnnotator()
    /// The selected pixels, cut once a tool is picked; annotations are drawn over these and rendered into them.
    private(set) var annotationBase: CGImage?
    /// Mouse is down with a drawing tool.
    private var annotating = false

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

    /// Once a tool is picked (or something is drawn) the selection stays put, so the marks stay where they were drawn.
    var isLocked: Bool { selection != nil && (annotator.tool != nil || annotator.hasContent) }

    /// A point of `selection`'s overlay view in the annotations' image space (pixels of the selection, origin top-left).
    func imagePoint(_ p: CGPoint) -> CGPoint {
        guard let sel = selection else { return p }
        let s = pixelScale(sel.screen)
        return CGPoint(x: (p.x - sel.rect.minX) * s, y: (sel.rect.maxY - p.y) * s)
    }

    /// A few points, in image pixels: how close the eraser has to come to a mark.
    private var eraseTolerance: Double { Double(selection.map { pixelScale($0.screen) } ?? 2) * 6 }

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

    /// `location` is the pointer in global points (passed in only by the self-test).
    func mouseMoved(at location: NSPoint = NSEvent.mouseLocation) {
        mouse = location
        refresh()
    }

    // MARK: Colour picker

    /// The magnifier with the colour under the pointer: shown while choosing and while dragging or resizing a frame,
    /// not while a selection just sits there or is being drawn on.
    var loupeVisible: Bool {
        guard mode == .smart, !isLocked else { return false }
        switch phase {
        case .detecting, .pressing, .dragging, .resizing: return true
        case .adjusting, .moving: return false
        }
    }

    var colorUsesHex = ColorLoupe.usesHex

    func toggleColorFormat() {
        colorUsesHex.toggle()
        ColorLoupe.usesHex = colorUsesHex
        refresh()
    }

    /// The colour under the pointer, as shown in the loupe.
    func colorUnderMouse() -> ColorLoupe.Sample? {
        guard let i = hoveredScreen else { return nil }
        let f = frozen[i]
        let local = CGPoint(x: mouse.x - f.screen.frame.minX, y: mouse.y - f.screen.frame.minY)
        let (x, y) = ColorLoupe.pixel(at: local, in: f.image, scale: f.scale, viewHeight: f.screen.frame.height)
        return ColorLoupe.sample(f.image, x: x, y: y)
    }

    /// `C`: copies the colour under the pointer and ends the capture, like Snipaste.
    func copyColor() {
        guard loupeVisible, let sample = colorUnderMouse() else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(sample.text(hex: colorUsesHex), forType: .string)
        cancel()
    }

    func mouseDown(screen: Int, at p: CGPoint, clickCount: Int, handle: Handle?, onToolbar: SelectionAction?) {
        mouse = NSEvent.mouseLocation
        if mode == .display {
            let f = frozen[screen]
            finish(.display(f.image, scale: Double(f.scale), action: .save))
            return
        }
        if isLocked, let s = selection {
            guard s.screen == screen, s.rect.contains(p) else { return }
            if annotator.tool == nil {
                if clickCount >= 2 { confirm(.save) }
                return
            }
            annotating = true
            annotator.begin(at: imagePoint(p), tolerance: eraseTolerance)
            refresh()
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
        if annotating {
            annotator.drag(to: imagePoint(p), constrain: square, tolerance: eraseTolerance)
            refresh()
            return
        }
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
        if annotating {
            annotating = false
            annotator.end()
            refresh()
            return
        }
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

    /// Right-click: puts the drawing tool down; with nothing drawn, back to choosing while a selection is up; otherwise leave.
    func rightClick() {
        if annotator.tool != nil { setTool(nil); return }
        if annotator.hasContent { return }
        if selection != nil { selection = nil; phase = .detecting; refresh() } else { cancel() }
    }

    /// Picks a drawing tool (the same one again puts it down). The first pick cuts the selected pixels to draw on.
    func setTool(_ tool: QuickAnnotator.Tool?) {
        guard var sel = selection else { return }
        let next = annotator.tool == tool ? nil : tool
        if next != nil, annotationBase == nil {
            // Snap to whole points so the pixels cut now are exactly the ones taken later.
            let f = frozen[sel.screen]
            let r = sel.rect.integral.intersection(CGRect(origin: .zero, size: f.screen.frame.size))
            guard let base = f.crop(r) else { return }
            if r != sel.rect { sel.rect = r; sel.window = nil; sel.wholeDisplay = false; selection = sel }
            annotationBase = base
            annotator.pixelScale = Double(f.scale)
            annotator.imageBounds = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        }
        annotator.tool = next
        phase = .adjusting
        releaseBaseIfUnused()
        refresh()
    }

    func undo() { annotator.undo(); releaseBaseIfUnused(); refresh() }
    func redo() { annotator.redo(); refresh() }

    /// Nothing drawn and no tool: the selection can be adjusted again, so the cut pixels are stale.
    private func releaseBaseIfUnused() {
        if annotator.tool == nil, !annotator.hasContent { annotationBase = nil }
    }

    func returnKey() { if selection != nil { confirm(.save) } }

    func nudge(dx: CGFloat, dy: CGFloat) {
        guard !isLocked, var sel = selection, case .adjusting = phase else { return }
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
        if annotator.hasContent, let base = annotationBase {
            // Marked up: the selected pixels with the marks drawn in (a picked window is then taken as it is on screen).
            guard let out = annotator.render(on: base) else { finish(.cancelled); return }
            if sel.wholeDisplay { finish(.display(out, scale: Double(f.scale), action: action)); return }
            let area = RegionArea(rect: sel.rect.offsetBy(dx: f.screen.frame.minX, dy: f.screen.frame.minY), screenFrame: f.screen.frame)
            finish(.region(out, scale: Double(f.scale), area: area, action: action))
            return
        }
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

    func refresh() {
        for p in panels {
            p.contentView?.needsDisplay = true
            (p.contentView as? OverlayView)?.layoutToolbar()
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
        // The selection UI is a dark HUD whatever the system appearance: that is also what makes the glass toolbar dark.
        appearance = NSAppearance(named: .darkAqua)
        setFrame(screen.frame, display: false)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayView: NSView, NSTextFieldDelegate {
    private let index: Int
    private let frozen: FrozenScreen
    private unowned let overlay: SelectionOverlay
    /// The toolbar under the selection (only on the display that has the selection).
    private var toolbar: NSHostingView<QuickToolbar>!
    private var toolbarFrame: CGRect? { toolbar.isHidden ? nil : toolbar.frame }
    private var watcher: AnyCancellable?
    /// The box being typed into with the text tool.
    private var textField: NSTextField?
    private var blurCache: [BlurKey: CGImage] = [:]

    private struct BlurKey: Hashable {
        var rect: [Double]; var strength: Int
    }

    init(frame: NSRect, index: Int, frozen: FrozenScreen, overlay: SelectionOverlay) {
        self.index = index; self.frozen = frozen; self.overlay = overlay
        super.init(frame: frame)
        toolbar = NSHostingView(rootView: makeToolbar())
        toolbar.isHidden = true
        addSubview(toolbar)
        // Style picks change what a new mark looks like.
        watcher = overlay.annotator.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.needsDisplay = true }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Toolbar

    private func makeToolbar() -> QuickToolbar {
        QuickToolbar(annotator: overlay.annotator, tool: overlay.annotator.tool) { [weak self] in self?.perform($0) }
    }

    private func perform(_ action: QuickToolbarAction) {
        commitText()
        switch action {
        case let .tool(t): overlay.setTool(t)
        case .undo: overlay.undo()
        case .redo: overlay.redo()
        case .edit: overlay.confirm(.edit)
        case .pin: overlay.confirm(.pin)
        case .copy: overlay.confirm(.copy)
        case .save: overlay.confirm(.save)
        case .cancel: overlay.cancel()
        }
        window?.makeFirstResponder(self)
    }

    /// Puts the toolbar under the selection's bottom-right corner (or above it, or inside it, whichever fits).
    func layoutToolbar() {
        guard let r = overlay.adjustingRect(onScreen: index) else {
            if !toolbar.isHidden { toolbar.isHidden = true; window?.invalidateCursorRects(for: self) }
            return
        }
        // A new tool shows or hides the options row: hand SwiftUI the new view so the size below is already the new one.
        if toolbar.rootView.tool != overlay.annotator.tool { toolbar.rootView = makeToolbar() }
        let size = toolbar.fittingSize
        var origin = CGPoint(x: r.maxX - size.width, y: r.minY - 8 - size.height)
        if origin.y < 8 { origin.y = r.maxY + 8 + size.height < bounds.height - 8 ? r.maxY + 8 : r.minY + 8 }
        origin.x = min(max(8, origin.x), bounds.width - size.width - 8)
        let frame = CGRect(origin: origin, size: size).integral
        if toolbar.frame != frame { toolbar.frame = frame }
        if toolbar.isHidden { toolbar.isHidden = false }
        window?.invalidateCursorRects(for: self)
    }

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
            if overlay.isLocked {
                addCursorRect(r, cursor: overlay.annotator.tool == .text ? .iBeam : overlay.annotator.tool == nil ? .arrow : .crosshair)
                if let t = toolbarFrame { addCursorRect(t, cursor: .arrow) }
                return
            }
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

    /// Shift on its own switches the loupe between HEX and RGB; while the mouse is down it locks the ratio instead.
    private var shiftDown = false
    override func flagsChanged(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        defer { shiftDown = shift }
        guard shift, !shiftDown, NSEvent.pressedMouseButtons == 0 else { return }
        MainActor.assumeIsolated { if overlay.loupeVisible { overlay.toggleColorFormat() } }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            // A click anywhere finishes the text being typed; with the text tool, a click in the selection starts a new one.
            let wasTyping = textField != nil
            commitText()
            if overlay.annotator.tool == .text, let r = overlay.adjustingRect(onScreen: index), r.contains(p) {
                if !wasTyping { beginText(at: p) }
                return
            }
            let handle = overlay.isLocked ? nil : overlay.adjustingRect(onScreen: index).flatMap { r in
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
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        let command = event.modifierFlags.contains(.command), shift = event.modifierFlags.contains(.shift)
        MainActor.assumeIsolated {
            if command {
                switch chars {
                case "z": if shift { overlay.redo() } else { overlay.undo() }
                case "c": if overlay.isAdjusting { overlay.confirm(.copy) }
                case "s": if overlay.isAdjusting { overlay.confirm(.save) }
                default: break
                }
                return
            }
            if chars == "c", overlay.loupeVisible {
                overlay.copyColor()
                return
            }
            if overlay.isAdjusting, let tool = QuickAnnotator.Tool.allCases.first(where: { $0.key == chars }) {
                overlay.setTool(tool)
                return
            }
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
    private static let blue = NSColor(srgbRed: 10/255.0, green: 132/255.0, blue: 1, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        MainActor.assumeIsolated {
            ctx.draw(frozen.image, in: bounds)
            if overlay.mode == .display { drawDisplayPicker(); return }

            if let r = overlay.adjustingRect(onScreen: index) {
                dim(except: r)
                drawAnnotations(in: r, ctx)
                drawSelection(r, adjustable: !overlay.isLocked)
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
            drawLoupe()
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
        for (_, p) in adjustable ? SelectionOverlay.handlePoints(r) : [] {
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

    /// The marks on the selection, drawn in its image space (pixels, origin top-left, y down) like the editor's canvas.
    private func drawAnnotations(in r: CGRect, _ ctx: CGContext) {
        let a = overlay.annotator
        guard let base = overlay.annotationBase, !a.items.isEmpty || a.draft != nil else { return }
        let s = CGFloat(a.pixelScale)
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1 / s, y: -1 / s)
        ctx.interpolationQuality = .high
        for item in a.items { drawAnnotation(item, base: base, ctx) }
        if let d = a.draft {
            if a.isTyping, case let .text(origin, _) = d.shape {
                // While typing only the coloured pill is drawn; the text field shows the text.
                var pill = d
                pill.shape = .text(origin: origin, string: "")
                AnnotationRenderer.draw(pill, in: ctx)
            } else if case let .blur(rect) = d.shape {
                // Still being dragged: a light placeholder instead of a filter pass on every mouse move.
                ctx.setFillColor(CGColor(gray: 0.5, alpha: 0.35))
                ctx.fill(rect)
            } else {
                AnnotationRenderer.draw(d, in: ctx)
            }
        }
        ctx.restoreGState()
    }

    private func drawAnnotation(_ item: Annotation, base: CGImage, _ ctx: CGContext) {
        guard case let .blur(rect) = item.shape else { AnnotationRenderer.draw(item, in: ctx); return }
        let key = BlurKey(rect: [rect.minX, rect.minY, rect.width, rect.height], strength: item.blurStrength)
        if blurCache[key] == nil {
            blurCache[key] = AnnotationRenderer.blurredPatch(of: base, rect: rect, annotation: item, imageWidth: Double(base.width))
            if blurCache.count > 60 { blurCache = blurCache.filter { $0.key == key } }
        }
        if let patch = blurCache[key] {
            AnnotationRenderer.drawImage(patch, in: rect.integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height)), ctx)
        }
    }

    // MARK: Text tool

    private func beginText(at viewPoint: CGPoint) {
        let a = overlay.annotator.beginText(at: overlay.imagePoint(viewPoint))
        let s = CGFloat(overlay.annotator.pixelScale)
        let field = NSTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = AnnotationRenderer.font(size: a.fontSize / s)
        field.textColor = a.color.luminance > 0.7 ? NSColor(white: 0.08, alpha: 1) : .white
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        addSubview(field, positioned: .below, relativeTo: toolbar)
        textField = field
        positionTextField()
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    /// Lines the field's text up with where the annotation will draw it (inside the pill's padding).
    private func positionTextField() {
        guard let field = textField, let r = overlay.adjustingRect(onScreen: index),
              let a = overlay.annotator.draft, case let .text(origin, _) = a.shape else { return }
        let s = CGFloat(overlay.annotator.pixelScale)
        let pad = CGSize(width: a.fontSize * 0.45 / s, height: a.fontSize * 0.28 / s)
        let measured = AnnotationRenderer.measureText(field.stringValue.isEmpty ? " " : field.stringValue, fontSize: a.fontSize, background: false)
        let height = measured.height / s
        let top = r.maxY - origin.y / s - pad.height
        field.frame = CGRect(x: r.minX + origin.x / s + pad.width, y: top - height, width: max(measured.width / s + 24, 80), height: height)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = textField else { return }
        overlay.annotator.updateText(field.stringValue)
        positionTextField()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) { closeTextField(); overlay.annotator.cancelText(); return true }
        return false
    }

    /// Finishes the text being typed, if any (empty text is dropped).
    private func commitText() {
        guard let field = textField else { return }
        let text = field.stringValue
        closeTextField()
        overlay.annotator.commitText(text)
    }

    private func closeTextField() {
        guard let field = textField else { return }
        textField = nil
        field.delegate = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func drawLoupe() {
        guard overlay.loupeVisible, overlay.hoveredScreen == index else { return }
        let f = frozen.screen.frame
        let p = CGPoint(x: overlay.mouse.x - f.minX, y: overlay.mouse.y - f.minY)
        if let t = toolbarFrame, t.contains(p) { return }
        ColorLoupe.draw(at: p, image: frozen.image, scale: frozen.scale, bounds: bounds, useHex: overlay.colorUsesHex)
    }

    private func drawHint() {
        let locked = MainActor.assumeIsolated { overlay.isLocked }
        let parts: [(String, Bool)] = locked
            ? [("⌘Z", true), (String(localized: "撤销"), false), ("↩", true), (String(localized: "保存"), false), ("⌘C", true), (String(localized: "复制"), false),
               (String(localized: "右键"), true), (String(localized: "放下工具"), false), ("Esc", true), (String(localized: "取消"), false)]
            : MainActor.assumeIsolated { overlay.isAdjusting }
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
        NSColor(srgbRed: 30/255.0, green: 30/255.0, blue: 32/255.0, alpha: 0.92).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        text.draw(at: NSPoint(x: rect.minX + 13, y: rect.minY + (height - size.height) / 2))
    }
}

