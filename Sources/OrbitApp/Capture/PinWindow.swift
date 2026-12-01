import AppKit

/// Screenshots pinned to the screen: borderless floating windows that stay above other apps until closed.
/// Drag to move, scroll to zoom, double-click or Esc to close; right-click for copy, save and close.
@MainActor
final class PinController {
    private var pins: [PinPanel] = []

    /// Pins `image` (`scale` pixels per point) where `frame` was on screen (global AppKit points), or centred on the screen
    /// under the pointer. `save` stores it in the library.
    func pin(_ image: CGImage, scale: Double, at frame: CGRect?, save: @escaping (CGImage) -> Void) {
        let s = max(scale, 1)
        var size = CGSize(width: CGFloat(image.width) / s, height: CGFloat(image.height) / s)
        let center = frame.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? NSScreen.screens[0]
        // A whole display (or anything bigger than most of one) is pinned smaller, so it does not cover everything.
        let limit = CGSize(width: screen.visibleFrame.width * 0.8, height: screen.visibleFrame.height * 0.8)
        if size.width > limit.width || size.height > limit.height {
            let f = min(limit.width / size.width, limit.height / size.height)
            size = CGSize(width: size.width * f, height: size.height * f)
        }
        var origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        if frame == nil || size != frame?.size {
            let v = screen.visibleFrame
            origin.x = min(max(v.minX, origin.x), v.maxX - size.width)
            origin.y = min(max(v.minY, origin.y), v.maxY - size.height)
        }
        let panel = PinPanel(image: image, frame: CGRect(origin: origin, size: size))
        panel.onSave = { save(image) }
        panel.onClose = { [weak self, weak panel] in self?.pins.removeAll { $0 === panel } }
        pins.append(panel)
        panel.makeKeyAndOrderFront(nil)
    }
}

final class PinPanel: NSPanel {
    var onSave: (() -> Void)?
    var onClose: (() -> Void)?
    private let image: CGImage
    private let naturalSize: CGSize

    init(image: CGImage, frame: CGRect) {
        self.image = image
        naturalSize = frame.size
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isMovable = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = PinView(image: image, panel: self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch (event.keyCode, command, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, _, _): close()                      // Esc
        case (_, true, "c"?): copyImage()
        case (_, true, "s"?): onSave?()
        case (_, true, "w"?): close()
        case (_, true, "0"?): zoom(to: 1)
        default: super.keyDown(with: event)
        }
    }

    override func close() {
        super.close()
        onClose?()
        onClose = nil
    }

    @objc func copyImage() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: image, size: naturalSize)])
    }

    @objc func save() { onSave?() }
    @objc func resetZoom() { zoom(to: 1) }
    @objc func closePin() { close() }

    /// Scales the pin around its centre; 1 is the size it was pinned at.
    func zoom(to factor: CGFloat) {
        let f = min(max(factor, 0.2), 4)
        let size = CGSize(width: max(40, naturalSize.width * f), height: max(40, naturalSize.height * f))
        let c = CGPoint(x: frame.midX, y: frame.midY)
        setFrame(CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height), display: true)
    }

    var zoomFactor: CGFloat { frame.width / naturalSize.width }
}

private final class PinView: NSView {
    private let image: CGImage
    private unowned let panel: PinPanel

    init(image: CGImage, panel: PinPanel) {
        self.image = image; self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .trilinear
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { panel.close(); return }
        panel.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.005 : event.scrollingDeltaY * 0.05
        panel.zoom(to: panel.zoomFactor * (1 + delta))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "复制"), action: #selector(PinPanel.copyImage), keyEquivalent: "c").target = panel
        menu.addItem(withTitle: String(localized: "保存到截图库"), action: #selector(PinPanel.save), keyEquivalent: "s").target = panel
        menu.addItem(withTitle: String(localized: "原始大小"), action: #selector(PinPanel.resetZoom), keyEquivalent: "0").target = panel
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "关闭贴图"), action: #selector(PinPanel.closePin), keyEquivalent: "w").target = panel
        return menu
    }
}
