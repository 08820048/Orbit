import OrbitCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmErase = false

    private enum Tab: String, CaseIterable { case capture = "截图", shortcuts = "快捷键", general = "通用", privacy = "数据与隐私" }
    @State private var tab: Tab = .capture

    var body: some View {
        OScroll {
            VStack(alignment: .leading, spacing: 0) {
                GlassSegmented(options: Tab.allCases, label: \.rawValue, selection: $tab).frame(maxWidth: .infinity)
                content.padding(.top, 20)
            }
            .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 48)
            .frame(maxWidth: 660).frame(maxWidth: .infinity)
        }
        .confirmationDialog("清除 Orbit 里的所有使用记录？", isPresented: $confirmErase) {
            Button("清除", role: .destructive) { model.eraseAllData() }
        } message: { Text("不会影响系统的屏幕使用时间。此操作无法撤销。") }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .capture: CaptureSettingsSections(part: .capture, settings: model.captureSettings, capture: model.capture)
        case .shortcuts: CaptureSettingsSections(part: .shortcuts, settings: model.captureSettings, capture: model.capture)
        case .general:
            VStack(alignment: .leading, spacing: 24) {
                CaptureSettingsSections(part: .general, settings: model.captureSettings, capture: model.capture)
                UpdateSection(updater: model.updater)
            }
        case .privacy: privacy
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsGroup(title: "数据与隐私") {
                SettingRow(label: "数据来源", hint: "屏幕使用时间（本机），加上 Orbit 自己的前台应用记录") { EmptyView() }
                SettingRow(label: "读取权限") {
                    Text(accessText).font(.system(size: 13)).foregroundStyle(Theme.text2)
                    if model.access != .granted {
                        Button("打开系统设置授权") { model.openFullDiskAccessSettings() }.glassButton(primary: true)
                    }
                }
                SettingRow(label: "本地记录") {
                    Text(String(localized: "\(model.sessionCount) 条，最早 \(model.earliest?.formatted(date: .abbreviated, time: .omitted) ?? "—")"))
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
                SettingRow(label: "上次导入") {
                    Text(model.lastImport?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "还没有")).font(.system(size: 13)).foregroundStyle(Theme.text2)
                    Button("刷新数据") { Task { await model.refresh() } }.glassButton()
                }
            }
            if let err = model.lastError {
                Text(err).font(.system(size: 12)).foregroundStyle(.orange).padding(.leading, 2)
            }
            HStack {
                Text("除检查更新外，Orbit 不联网。所有数据只存在这台 Mac 的 ~/Library/Application Support/Orbit。")
                    .font(.system(size: 12)).foregroundStyle(Theme.text2)
                Spacer(minLength: 12)
                Button { confirmErase = true } label: { Text("清除所有记录…").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.danger) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        }
    }

    private var accessText: String {
        switch model.access {
        case .granted: String(localized: "已授权")
        case .denied: String(localized: "未授权（完全磁盘访问权限）")
        case .unavailable: String(localized: "没有找到屏幕使用时间数据库")
        }
    }

}

/// "更新" group of the settings page.
private struct UpdateSection: View {
    @ObservedObject var updater: UpdateModel

    var body: some View {
        SettingsGroup(title: "更新") {
            SettingRow(label: "当前版本") { Text(UpdateModel.versionText).font(.system(size: 13)).foregroundStyle(Theme.text2) }
            if updater.isAvailable {
                SettingRow(label: "自动检查", hint: "每天检查一次。只请求版本信息，不发送任何使用数据，也不发送你的系统信息。") { GlassToggle(isOn: $updater.automatic) }
                SettingRow(label: LocalizedStringKey(statusText)) {
                    Button("检查更新…") { updater.checkForUpdates() }.glassButton().disabled(!updater.canCheck)
                }
            } else {
                SettingRow(label: "这是开发版本，不会自动更新。") { EmptyView() }
            }
        }
    }

    private var statusText: String {
        guard let last = updater.lastCheck else { return String(localized: "还没有检查过") }
        let when = last.formatted(date: .abbreviated, time: .shortened)
        return updater.lastResult.map { String(localized: "上次检查：\(when)，\($0)") } ?? String(localized: "上次检查：\(when)")
    }
}
