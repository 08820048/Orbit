import AppKit
import OrbitCore
import SwiftUI

// Design tokens from the approved Doop canvas 1P9XWTp5lc (UI v2): native macOS look, neutral greys, system blue only for the main
// action and selection, light and dark follow the system. Flat everywhere: no gradients, bevels or glows.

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
    /// The unified title bar strip.
    static let toolbar = Color.dynamic(dark: (0x252527, 1), light: (0xECECEE, 1))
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

    // Kept for older call sites; all flat now.
    static let glassHairline = line
    static let trough = control

    /// Window background as an AppKit colour (for NSWindow).
    static let nsWindow = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1)
        : NSColor(srgbRed: 0xF5 / 255.0, green: 0xF5 / 255.0, blue: 0xF7 / 255.0, alpha: 1) }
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
        content
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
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
            .background(primary ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(hovering && enabled ? Theme.controlStrong : Theme.control),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .brightness(primary ? (pressed ? -0.08 : hovering && enabled ? 0.05 : 0) : (pressed ? -0.03 : 0))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering = $0 }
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
            .background(on ? Theme.controlStrong : hovering && enabled ? Theme.control : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .opacity(enabled ? 1 : 0.35)
        .onHover { hovering = $0 }
        .help(help ?? "")
    }
}

/// Flat window ground.
struct WindowBackground: View {
    var body: some View { Theme.window.ignoresSafeArea() }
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
        .background(Theme.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
    static var flat: Bool { ProcessInfo.processInfo.environment["ORBIT_FLAT"] != nil }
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
