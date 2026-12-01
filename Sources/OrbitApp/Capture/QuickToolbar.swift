import OrbitCore
import SwiftUI

/// What a button on the selection toolbar asks for.
enum QuickToolbarAction {
    case tool(QuickAnnotator.Tool)
    case undo, redo, edit, pin, cancel, copy, save
}

/// The toolbar under a selection: drawing tools, undo / redo, then what to do with the shot. Picking a tool opens a second
/// row with its colour and size.
struct QuickToolbar: View {
    @ObservedObject var annotator: QuickAnnotator
    /// The picked tool, passed in rather than observed: it decides whether the options row is there, and the overlay needs
    /// the toolbar's new size right away to place it.
    let tool: QuickAnnotator.Tool?
    let perform: (QuickToolbarAction) -> Void

    private static let surface = Color(red: 30/255, green: 30/255, blue: 32/255).opacity(0.96)
    private static let accent = Color(red: 10/255, green: 132/255, blue: 1)

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            mainBar
            if let tool { optionsBar(tool) }
        }
        .foregroundStyle(.white)
        .fixedSize()
    }

    // MARK: Main row

    private var mainBar: some View {
        HStack(spacing: 2) {
            ForEach(QuickAnnotator.Tool.allCases) { t in
                button(t.symbol, help: "\(t.title)  \(t.key.uppercased())", selected: t == tool) { perform(.tool(t)) }
            }
            divider
            button("arrow-back-up", help: String(localized: "撤销") + "  ⌘Z", enabled: annotator.canUndo) { perform(.undo) }
            button("arrow-forward-up", help: String(localized: "重做") + "  ⇧⌘Z", enabled: annotator.canRedo) { perform(.redo) }
            divider
            button("photo-edit", help: String(localized: "在编辑器中打开：更多工具与美化")) { perform(.edit) }
            button("pin", help: String(localized: "贴到屏幕上")) { perform(.pin) }
            divider
            button("x", help: String(localized: "取消截图") + "  Esc") { perform(.cancel) }
            button("copy", help: String(localized: "复制") + "  ⌘C") { perform(.copy) }
            Button { perform(.save) } label: {
                HStack(spacing: 6) {
                    TIcon("check", size: 16, weight: 1.75)
                    Text("保存").font(.system(size: 13, weight: .medium))
                }
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(Self.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text("保存") + Text("  ↩"))
        }
        .padding(5)
        .background(Self.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 18).padding(.horizontal, 4)
    }

    private func button(_ symbol: String, help: String, selected: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            TIcon(symbol, size: 17, weight: 1.6)
                .frame(width: 32, height: 32)
                .background(selected ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(QuickButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.32)
        .help(help)
    }

    // MARK: Options row

    private func optionsBar(_ tool: QuickAnnotator.Tool) -> some View {
        HStack(spacing: 12) {
            switch tool.options {
            case .stroke:
                levels(LineLevel.allCases, selection: annotator.lineLevel) { level in
                    Circle().frame(width: [4, 7, 11][level.rawValue - 1], height: [4, 7, 11][level.rawValue - 1])
                } pick: { annotator.lineLevel = $0 }
                separator
                swatches(AnnotationColor.palette, selection: annotator.color) { annotator.color = $0 }
            case .text:
                levels(TextLevel.allCases, selection: annotator.textLevel) { level in
                    Text("A").font(.system(size: [11, 14, 18][level.rawValue - 1], weight: .semibold))
                } pick: { annotator.textLevel = $0 }
                separator
                swatches(AnnotationColor.palette, selection: annotator.color) { annotator.color = $0 }
            case .marker:
                levels(TextLevel.allCases, selection: annotator.textLevel) { level in
                    Circle().frame(width: [7, 10, 13][level.rawValue - 1], height: [7, 10, 13][level.rawValue - 1])
                } pick: { annotator.textLevel = $0 }
                separator
                swatches(AnnotationColor.palette, selection: annotator.color) { annotator.color = $0 }
            case .highlight:
                swatches(AnnotationColor.highlighters, selection: annotator.highlightColor) { annotator.highlightColor = $0 }
            case .mosaic:
                levels([1, 2, 3], selection: annotator.mosaicStrength) { v in
                    Text([String(localized: "弱"), String(localized: "中"), String(localized: "强")][v - 1]).font(.system(size: 12, weight: .medium))
                } pick: { annotator.mosaicStrength = $0 }
            case .eraser:
                Text("点击或拖过标注即可擦除").font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).padding(.horizontal, 6)
            }
        }
        .padding(5)
        .frame(height: 38)
        .background(Self.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
    }

    private var separator: some View { Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 16) }

    private func levels<V: Hashable, C: View>(_ values: [V], selection: V, @ViewBuilder content: @escaping (V) -> C, pick: @escaping (V) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { v in
                Button { pick(v) } label: {
                    content(v)
                        .frame(width: 28, height: 28)
                        .background(v == selection ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuickButtonStyle())
            }
        }
    }

    private func swatches(_ colors: [AnnotationColor], selection: AnnotationColor, pick: @escaping (AnnotationColor) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                let on = c == selection
                Button { pick(c) } label: {
                    Circle().fill(Color(.sRGB, red: c.r, green: c.g, blue: c.b))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
                        .padding(3)
                        .overlay(Circle().strokeBorder(on ? Color.white : .clear, lineWidth: 1.5))
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuickButtonStyle())
            }
        }
    }
}

/// Plain button with a light hover and press tint, for the dark toolbar.
private struct QuickButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuickButtonBody(configuration: configuration) }
}

private struct QuickButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        configuration.label
            .background((configuration.isPressed ? Color.white.opacity(0.14) : hover && enabled ? Color.white.opacity(0.08) : .clear),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hover = $0 }
    }
}
