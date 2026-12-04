import AppKit
import OrbitCore
import SwiftUI

// Design tokens. Neutral greys, system blue only for the main action and selection, light and dark follow the system.
// Surfaces are macOS 26 Liquid Glass. The window ground is NSVisualEffectView (the only way to blur the desktop
// behind a window); offscreen renders use solid fills because they have no window to show the effect.

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// A color that follows the system appearance.
    static func dynamic(dark: (UInt32, Double), light: (UInt32, Double)) -> Color {
        func ns(_ v: (UInt32, Double)) -> NSColor {
            NSColor(srgbRed: CGFloat((v.0 >> 16) & 0xFF) / 255, green: CGFloat((v.0 >> 8) & 0xFF) / 255,
                    blue: CGFloat(v.0 & 0xFF) / 255, alpha: v.1)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }
}

extension Locale {
    /// The language the interface is shown in (follows the system), for dates and names in text we build ourselves.
    static var app: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans") }
}

enum Theme {
    static let window = Color.dynamic(dark: (0x1C1C1E, 1), light: (0xF5F5F7, 1))
    /// Cards, popovers, inspectors.
    static let surface = Color.dynamic(dark: (0x2C2C2E, 1), light: (0xFFFFFF, 1))
    static let sidebar = surface
    static let panel = surface
    /// Control fill (secondary buttons, fields, segmented track).
    static let control = Color.dynamic(dark: (0xFFFFFF, 0.08), light: (0x000000, 0.05))
    /// Hover and selected neutral fill.
    static let controlStrong = Color.dynamic(dark: (0xFFFFFF, 0.14), light: (0x000000, 0.09))
    /// The selected segment: a raised white chip in light mode, a lighter chip in dark mode.
    static let segment = Color.dynamic(dark: (0xFFFFFF, 0.16), light: (0xFFFFFF, 1))
    static let text = Color.dynamic(dark: (0xF5F5F7, 1), light: (0x1D1D1F, 1))
    static let text2 = Color.dynamic(dark: (0x98989D, 1), light: (0x6E6E73, 1))
    static let text3 = Color.dynamic(dark: (0x636366, 1), light: (0xA1A1A6, 1))
    static let line = Color.dynamic(dark: (0xFFFFFF, 0.08), light: (0x000000, 0.08))
    static let edge = line
    static let accent = Color.dynamic(dark: (0x0A84FF, 1), light: (0x007AFF, 1))
    static let accentSoft = Color.dynamic(dark: (0x0A84FF, 0.22), light: (0x007AFF, 0.12))
    static let accentHi = accent
    static let accentLo = accent
    static let danger = Color.dynamic(dark: (0xFF453A, 1), light: (0xFF3B30, 1))
}

// MARK: - Native glass

/// Shared details of the glass surfaces. All system API; the only fallback is for offscreen renders, which have no
/// real window and therefore no glass.
enum GlassLook {
    /// Offscreen verification renders cannot show glass (ImageRenderer has no window, cacheDisplay loses the effect):
    /// draw solid surfaces there instead. `--window-preview` is the opposite: it is the one that shows real glass.
    static var flat: Bool {
        let args = CommandLine.arguments
        return ProcessInfo.processInfo.environment["ORBIT_FLAT"] != nil
            || args.contains("--render-check")
            || args.contains { $0.hasSuffix("-selftest") }
    }

    /// Hairline along the edge of a glass surface.
    static let hairline = Color.dynamic(dark: (0xFFFFFF, 0.13), light: (0x000000, 0.07))
    /// The window's own tint over the desktop blur: keeps text readable without hiding the wallpaper.
    static let windowTint = Color.dynamic(dark: (0x0B0B0F, 0.68), light: (0xE9E9EE, 0.62))
    /// Lifts a glass card off the window backdrop; glass alone nearly disappears over a pale background.
    static let cardTint = Color.dynamic(dark: (0xFFFFFF, 0.07), light: (0xFFFFFF, 0.45))
    /// Solid stand-in for HUD panels in flat renders.
    static let hudFallback = Color(hex: 0x1E1E20)
}

/// An AppKit visual-effect view. The window backdrop needs this: SwiftUI materials cannot blur what is behind the
/// window, only what is inside it.
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState
    var emphasized = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        apply(to: view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { apply(to: view) }

    private func apply(to view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blending
        view.state = state
        view.isEmphasized = emphasized
    }
}

/// Makes the enclosing window transparent, so the backdrop can show the desktop through it. Most visible on the main
/// window and the editor; floating panels already do this themselves.
struct WindowGlassConfigurator: NSViewRepresentable {
    final class Probe: NSView {
        var configure: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { configure?(window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.configure = { window in
            guard !GlassLook.flat else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
        }
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {}
}

/// The window ground: the desktop, blurred and tinted by the system. Solid in offscreen renders.
struct WindowBackdrop: View {
    var body: some View {
        ZStack {
            if GlassLook.flat {
                Theme.window
            } else {
                // Desaturate the wallpaper a little: a screenshot library reads better on a neutral frosted ground.
                VisualEffectView(material: .underWindowBackground, blending: .behindWindow)
                    .saturation(0.2)
                GlassLook.windowTint
            }
        }
        .ignoresSafeArea()
    }
}

/// A glass-filled shape: Liquid Glass, or a solid fill in flat renders.
private struct GlassSurfaceModifier: ViewModifier {
    var shape: AnyShape
    var tint: Color?
    var interactive: Bool
    var elevated: Bool

    func body(content: Content) -> some View {
        if GlassLook.flat {
            content
                .background(Theme.surface, in: shape)
                .overlay(shape.stroke(Theme.line, lineWidth: 0.5))
        } else {
            content
                .glassEffect(Glass.regular.tint(tint ?? GlassLook.cardTint).interactive(interactive), in: shape)
                .overlay(shape.stroke(GlassLook.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(elevated ? 0.10 : 0), radius: elevated ? 16 : 0, y: elevated ? 7 : 0)
        }
    }
}

/// A dark, blurred panel that floats over the desktop (screenshot tools, the corner thumbnail).
private struct HUDGlassModifier: ViewModifier {
    var radius: CGFloat
    /// Panels blur what is behind their own window; the selection toolbar is a view inside the full-screen overlay and
    /// has to blur that window's own content (the frozen screenshot) instead.
    var blursDesktop: Bool

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    func body(content: Content) -> some View {
        if GlassLook.flat {
            content
                .background(GlassLook.hudFallback, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        } else {
            // A dark frosted material, not Liquid Glass: the light variant of glass disappears over a white
            // screenshot, and the dark variant goes opaque; both hide either the icons or the backdrop.
            content
                .background {
                    ZStack {
                        // `.active` keeps the frosted look even when the panel's window is not key.
                        VisualEffectView(material: .hudWindow,
                                         blending: blursDesktop ? .behindWindow : .withinWindow,
                                         state: .active)
                        shape.fill(Color.black.opacity(0.42))
                    }
                    .clipShape(shape)
                }
                .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
        }
    }
}

extension View {
    /// A glass card / toolbar / pill.
    func glassSurface(radius: CGFloat = 12, tint: Color? = nil, interactive: Bool = false,
                      elevated: Bool = false) -> some View {
        glassSurface(shape: AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)),
                     tint: tint, interactive: interactive, elevated: elevated)
    }

    func glassSurface(shape: AnyShape, tint: Color? = nil, interactive: Bool = false,
                      elevated: Bool = false) -> some View {
        modifier(GlassSurfaceModifier(shape: shape, tint: tint, interactive: interactive, elevated: elevated))
    }

    /// A floating HUD panel over the desktop. Pass `blursDesktop: false` for a HUD living inside a bigger window.
    func hudGlass(radius: CGFloat = 12, blursDesktop: Bool = true) -> some View {
        modifier(HUDGlassModifier(radius: radius, blursDesktop: blursDesktop))
    }

    /// Let the desktop show through this view's window.
    func glassWindow() -> some View {
        background(WindowGlassConfigurator().frame(width: 0, height: 0))
    }
}

/// Indices into the Glass icon pack (file number = index).
///
/// The Glass icons are third-party and are NOT part of the open-source repository (see THIRD_PARTY_NOTICES.md).
/// Without the PNGs in `Resources/GlassIcons/`, every index falls back to an SF Symbol (`GlassIcons.symbols`).
enum GI {
    static let timer = 13, trend = 14, pie = 34, calendar = 28, stats = 27, orbit = 18
    static let share = 32, gear = 39, layout = 19, shield = 10, megaphone = 16, eye = 1
    static let sliders = 30, tag = 25, background = 22, swap = 29, download = 8, docs = 15
    static let search = 35, terminal = 2
    /// Not in the Glass pack: always an SF Symbol.
    static let capture = 100
}

enum GlassIcons {
    private static var cache: [Int: NSImage] = [:]

    /// SF Symbol standing in for each icon when the Glass PNG is not bundled.
    static let symbols: [Int: String] = [
        GI.timer: "timer", GI.trend: "chart.line.uptrend.xyaxis", GI.pie: "chart.pie", GI.calendar: "calendar",
        GI.stats: "chart.bar", GI.orbit: "atom", GI.share: "square.and.arrow.up", GI.gear: "gearshape",
        GI.layout: "square.grid.2x2", GI.shield: "checkmark.shield", GI.megaphone: "megaphone", GI.eye: "eye",
        GI.sliders: "slider.horizontal.3", GI.tag: "tag", GI.background: "photo", GI.swap: "arrow.left.arrow.right",
        GI.download: "arrow.down.circle", GI.docs: "doc.text", GI.search: "magnifyingglass", GI.terminal: "terminal", GI.capture: "camera.viewfinder",
    ]

    static func image(_ index: Int) -> NSImage {
        if let hit = cache[index] { return hit }
        let url = Bundle.module.url(forResource: "glass-\(index)", withExtension: "png", subdirectory: "GlassIcons")
        let image = url.flatMap(NSImage.init(contentsOf:)) ?? symbolImage(symbols[index] ?? "circle.fill")
        cache[index] = image
        return image
    }

    /// A blue SF Symbol rasterized into a square so it goes through the same pipeline as the PNG icons.
    private static func symbolImage(_ name: String) -> NSImage {
        let side: CGFloat = 256
        let config = NSImage.SymbolConfiguration(pointSize: 180, weight: .regular)
            .applying(.init(paletteColors: [NSColor(srgbRed: 0.36, green: 0.62, blue: 1, alpha: 1)]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return NSImage() }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let fit = min(rect.width * 0.82 / symbol.size.width, rect.height * 0.82 / symbol.size.height)
            let w = symbol.size.width * fit, h = symbol.size.height * fit
            symbol.draw(in: NSRect(x: (rect.width - w) / 2, y: (rect.height - h) / 2, width: w, height: h))
            return true
        }
    }
}

struct GlassIcon: View {
    let index: Int
    var size: CGFloat = 28

    var body: some View {
        SharpIcon(GlassIcons.image(index), size)
            .shadow(color: Color(hex: 0x0A3CAA, opacity: 0.28), radius: size * 0.12, y: size * 0.08)
            .accessibilityHidden(true)
    }
}

/// Frosted panel used for cards.
struct GlassPanel: ViewModifier {
    var radius: CGFloat = 20
    func body(content: Content) -> some View {
        content.glassSurface(radius: radius, elevated: true)
    }
}

extension View {
    func glassPanel(radius: CGFloat = 20) -> some View { modifier(GlassPanel(radius: radius)) }
}

struct GlassButtonStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        FlatButtonBody(configuration: configuration, primary: primary)
    }
}

/// Push button: flat fill, 28 pt tall. Primary is solid system blue; the rest a neutral fill that darkens on hover.
private struct FlatButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(primary ? Color.white : Theme.text)
            .padding(.horizontal, 12).frame(height: 28)
            .background { fill(pressed: pressed) }
            .opacity(enabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering = $0 }
    }

    @ViewBuilder private func fill(pressed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        if primary {
            shape.fill(Theme.accent)
                .brightness(pressed ? -0.08 : hovering && enabled ? 0.05 : 0)
        } else {
            shape.fill(.thinMaterial)
                .overlay(shape.fill(hovering && enabled ? Theme.controlStrong : Theme.control))
                .overlay(shape.stroke(GlassLook.hairline, lineWidth: 0.5))
                .brightness(pressed ? -0.03 : 0)
        }
    }
}

/// A borderless icon (+ optional text) button for toolbars: grey, a neutral fill on hover, highlighted when `on`.
struct IconButton: View {
    let icon: String
    var title: LocalizedStringKey?
    var on = false
    var help: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                TIcon(icon, size: 16)
                if let title { Text(title).font(.system(size: 13, weight: .medium)) }
            }
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 30).frame(height: 28)
            .foregroundStyle(on ? Theme.text : Theme.text2)
            .background {
                let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                if on || (hovering && enabled) {
                    shape.fill(.thinMaterial)
                        .overlay(shape.fill(on ? Theme.controlStrong : Theme.control))
                        .overlay(shape.stroke(GlassLook.hairline, lineWidth: 0.5))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .opacity(enabled ? 1 : 0.35)
        .onHover { hovering = $0 }
        .help(help ?? "")
    }
}

/// The window ground: native desktop vibrancy, or a solid colour for offscreen renders.
struct WindowBackground: View {
    var body: some View { WindowBackdrop() }
}

/// Segmented control: a neutral track with a raised chip for the selection, like the system's.
struct GlassSegmented<T: Hashable>: View {
    let options: [T]
    let label: (T) -> String
    @Binding var selection: T
    var fill = false
    var icon: ((T) -> String?)? = nil

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let on = selection == option
                HStack(spacing: 6) {
                    if let name = icon?(option) { TIcon(name, size: 14) }
                    Text(LocalizedStringKey(label(option))).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(on ? Theme.text : Theme.text2)
                .padding(.horizontal, 10)
                .frame(minWidth: 36, maxWidth: fill ? .infinity : nil).frame(height: 24)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.segment)
                            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { selection = option } }
            }
        }
        .padding(2)
        .glassSurface(radius: 8, interactive: true)
    }
}

/// Text tabs with a thin accent underline under the selected one: a lighter second level below a segmented control.
struct TextTabs<T: Hashable>: View {
    let options: [T]
    let label: (T) -> String
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 22) {
            ForEach(options, id: \.self) { option in
                let on = selection == option
                Text(LocalizedStringKey(label(option)))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(on ? Theme.text : Theme.text2)
                    .frame(height: 26)
                    .overlay(alignment: .bottom) {
                        if on { Capsule().fill(Theme.accent).frame(height: 2).offset(y: 2) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selection = option } }
            }
            Spacer(minLength: 0)
        }
    }
}

/// Switch in the system's proportions: accent track when on, white knob.
struct GlassToggle: View {
    @Binding var isOn: Bool
    var body: some View {
        Capsule()
            .fill(isOn ? Theme.accent : Theme.controlStrong)
            .frame(width: 32, height: 19)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(Color.white).frame(width: 15, height: 15).padding(2)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            }
            .contentShape(Capsule())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } }
            .accessibilityAddTraits(.isButton)
    }
}

/// ScrollView that can be flattened for offscreen verification renders (ImageRenderer skips ScrollView content).
struct OScroll<Content: View>: View {
    static var flat: Bool { GlassLook.flat }
    @ViewBuilder var content: Content
    var body: some View {
        if Self.flat {
            // Offscreen renders: lay the content out at its natural height, pinned to the top and cut off at the bottom,
            // so a long page does not push the title bar out of the picture.
            content.fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).frame(maxWidth: .infinity).clipped()
        } else { ScrollView { content } }
    }
}

extension View {
    /// Glass push button. `focusable(false)` stops macOS drawing the blue keyboard-focus ring on first launch.
    func glassButton(primary: Bool = false) -> some View {
        buttonStyle(GlassButtonStyle(primary: primary)).focusable(false)
    }
}

struct EmptyStateView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            TIcon("chart-bar", size: 44, weight: 1.4).foregroundStyle(Theme.text3)
            Text("这段时间还没有记录").font(.system(size: 18, weight: .bold))
            Text(model.access == .granted
                 ? "换一个时间范围，或者点「刷新」重新读取。"
                 : "没有读取屏幕使用时间的权限。Orbit 正在从现在开始记录，用一会儿再来看。")
                .font(.system(size: 13)).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            if model.access != .granted {
                Button("打开系统设置授权") { model.openFullDiskAccessSettings() }.glassButton(primary: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
