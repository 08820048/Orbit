import AppKit
import Carbon.HIToolbox
import OrbitCore
import ServiceManagement
import SwiftUI

/// A titled group on the settings page: the title above, the rows in one card.
struct SettingsGroup<C: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row in a settings card: the name (and an optional explanation under it) on the left, the control on the right.
struct SettingRow<C: View>: View {
    let label: LocalizedStringKey
    var hint: LocalizedStringKey? = nil
    @ViewBuilder var content: C
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 13))
                if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            content
        }
        .padding(.vertical, 9).frame(minHeight: 44)
    }
}

private struct Hint: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(Theme.text2) }
}

private struct LinkText: View {
    let title: LocalizedStringKey
    let action: () -> Void
    init(_ title: LocalizedStringKey, _ action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent) }.buttonStyle(.plain)
    }
}

/// The screenshot part of the settings page: shortcuts, what happens after a capture, storage, startup, permission.
struct CaptureSettingsSections: View {
    enum Part { case capture, shortcuts, general }
    let part: Part
    @ObservedObject var settings: CaptureSettings
    @ObservedObject var capture: CaptureCoordinator
    @State private var confirmClear = false
    @State private var granted = ScreenPermission.granted
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            switch part {
            case .shortcuts: shortcuts; shortcutsFootnote
            case .capture: afterCapture; storage
            case .general: startup; permission
            }
        }
        .confirmationDialog("清空截图库？", isPresented: $confirmClear) {
            Button("全部移到废纸篓", role: .destructive) { capture.deleteAll() }
        } message: { Text("\(capture.count) 张截图会被移到废纸篓，可以从废纸篓找回。") }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = ScreenPermission.granted
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        SettingsGroup(title: "快捷键") {
            ForEach(CaptureAction.allCases) { action in
                ShortcutRow(action: action, settings: settings, capture: capture)
            }
        }
    }

    private var shortcutsFootnote: some View {
        HStack(spacing: 6) {
            Hint("默认避开了 macOS 自带截图的 ⌘⇧3 / ⌘⇧4 / ⌘⇧5。和其他应用冲突时，这里会提示。")
            LinkText("恢复默认") { settings.resetCombos() }
        }
        .padding(.leading, 2).padding(.top, -12)
    }

    // MARK: After a capture

    private var afterCapture: some View {
        SettingsGroup(title: "截图之后") {
                SettingRow(label: "显示浮窗", hint: "每张截图都会保存，浮窗只是方便你马上操作") {
                    GlassToggle(isOn: $settings.showQuickPanel)
                }
                SettingRow(label: "浮窗停留") {
                    Slider(value: $settings.quickPanelSeconds, in: 2...10, step: 1).frame(width: 160)
                    Text("\(Int(settings.quickPanelSeconds)) 秒").font(.system(size: 12)).foregroundStyle(Theme.text2).frame(width: 36, alignment: .trailing)
                }
                .disabled(!settings.showQuickPanel).opacity(settings.showQuickPanel ? 1 : 0.4)
                SettingRow(label: "自动复制", hint: "截完后同时复制到剪贴板") {
                    GlassToggle(isOn: $settings.autoCopy)
                }
                SettingRow(label: "截图声音") { GlassToggle(isOn: $settings.playSound) }
                SettingRow(label: "包含鼠标指针") { GlassToggle(isOn: $settings.includeCursor) }
        }
    }

    // MARK: Storage

    private var storage: some View {
        SettingsGroup(title: "截图存储") {
                SettingRow(label: "保存位置", hint: LocalizedStringKey(Self.short(settings.folderPath))) {
                    Button { NSWorkspace.shared.open(settings.folderURL) } label: { Label { Text("在 Finder 中显示") } icon: { TIcon("folder", size: 14) } }.glassButton()
                    Button("更改…") { chooseFolder() }.glassButton()
                }
                SettingRow(label: "格式") { GlassSegmented(options: ImageFormat.allCases, label: \.rawValue, selection: $settings.format) }
                SettingRow(label: "文件名", hint: "以「Orbit」开头，后面是日期和时间") {
                    Text(ScreenshotNaming.fileName(date: Date(), ext: settings.format.fileExtension, exists: { _ in false }))
                        .font(.system(size: 12)).foregroundStyle(Theme.text2)
                }
                SettingRow(label: "已保存") {
                    Text("\(capture.count) 张，\(ByteCountFormatter.string(fromByteCount: capture.totalBytes, countStyle: .file))").font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
                SettingRow(label: "自动清理", hint: "旧截图移到废纸篓，可以找回") {
                    GlassSegmented(options: [0, 30, 90, 365], label: { $0 == 0 ? String(localized: "从不") : $0 == 365 ? String(localized: "1 年") : String(localized: "\($0) 天") }, selection: $settings.autoCleanDays)
                }
                SettingRow(label: "清空截图库", hint: "文件移到废纸篓，可以找回") {
                    Button("清空…") { confirmClear = true }.glassButton().disabled(capture.count == 0)
                }
        }
    }

    // MARK: Startup

    private var startup: some View {
        SettingsGroup(title: "菜单栏与启动") {
                SettingRow(label: "开机启动") {
                    GlassToggle(isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                }
                SettingRow(label: "Dock 图标", hint: "关闭后只留菜单栏图标") {
                    GlassToggle(isOn: $settings.showDockIcon)
                }
        }
    }

    // MARK: Permission

    private var permission: some View {
        SettingsGroup(title: "权限") {
            SettingRow(label: "屏幕录制") {
                Text(granted ? "已授权" : String(localized: "未授权")).font(.system(size: 13)).foregroundStyle(Theme.text2)
                if !granted { Button("打开系统设置") { ScreenPermission.request(); ScreenPermission.openSettings() }.glassButton(primary: true) }
            }
        }
    }

    // MARK: Actions

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.folderURL
        panel.prompt = String(localized: "选择")
        if panel.runModal() == .OK, let url = panel.url { settings.folderPath = url.path }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private static func short(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// One shortcut: its keycaps and a "修改" link that records the next key combination.
private struct ShortcutRow: View {
    let action: CaptureAction
    @ObservedObject var settings: CaptureSettings
    @ObservedObject var capture: CaptureCoordinator
    @State private var recording = false
    @State private var monitor: Any?
    @State private var warning: String?

    var body: some View {
        HStack(spacing: 10) {
            Text(action.title).font(.system(size: 13))
            if let warning { Text(warning).font(.system(size: 12)).foregroundStyle(.orange) }
            else if capture.conflicts.contains(action) { Text("这个快捷键已被其他应用占用").font(.system(size: 12)).foregroundStyle(.orange) }
            Spacer(minLength: 12)
            if recording {
                Text("按下新的快捷键…（Esc 取消）").font(.system(size: 12)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                HStack(spacing: 4) {
                    ForEach(Array(settings.combo(action).keycaps.enumerated()), id: \.offset) { _, cap in
                        Text(cap).font(.system(size: 12, weight: .medium)).frame(minWidth: 24, minHeight: 24).padding(.horizontal, 3)
                            .background(Theme.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                Button { startRecording() } label: { Text("修改").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent) }.buttonStyle(.plain)
                    .padding(.leading, 4)
            }
        }
        .padding(.vertical, 9).frame(minHeight: 44)
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        warning = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stopRecording(); return nil }   // Esc
            let mods = KeyCombo.carbonModifiers(from: event.modifierFlags)
            let combo = KeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods)
            // A global shortcut needs ⌃, ⌥ or ⌘, and a key we can name.
            guard mods & (KeyCombo.control | KeyCombo.option | KeyCombo.command) != 0, KeyCombo.keyName(combo.keyCode) != "?" else {
                warning = String(localized: "请至少带上 ⌃、⌥ 或 ⌘")
                NSSound.beep()
                return nil
            }
            if let other = CaptureAction.allCases.first(where: { $0 != action && settings.combo($0) == combo }) {
                warning = String(localized: "已用于「\(other.title)」")
                NSSound.beep()
                return nil
            }
            settings.combos[action] = combo
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}
