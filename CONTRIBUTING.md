# 参与贡献

谢谢你愿意帮忙。先说清楚项目的边界，省得你白做工。

## 范围

Orbit 正在从「Mac 软件分享」扩展为「截图工具」：菜单栏常驻、全局快捷键、捕获、标注、美化、分享，原有的软件分享作为第二个页签保留。完整的范围、阶段和「不做什么」见 [docs/PRD.md](docs/PRD.md)。

下面这些不在范围内，相关 PR 大概率不会合并：

- 滚动长截图、屏幕录制、GIF、OCR、贴图（第一版不做）
- 统计仪表盘
- 云端上传、在线链接（保持完全本地）

想做范围之外的东西，请先开 Issue 讨论。

## 开发环境

需要 Xcode 26 或更新版本（见 README）。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build
swift test
```

改界面后，可以用离屏渲染检查，不用动桌面（离屏渲染是实色，看不到玻璃）：

```sh
BIN="$(swift build --show-bin-path)/Orbit"
ORBIT_FLAT=1 "$BIN" --render-check /tmp/orbit-dark                 # 深色
ORBIT_LIGHT=1 ORBIT_FLAT=1 "$BIN" --render-check /tmp/orbit-light  # 浅色
```

玻璃质感必须看真窗口：`--window-preview` 会真的打开主窗口（以及编辑器和各个页面），用 WindowServer 截图：

```sh
ORBIT_STORE_PATH=/tmp/orbit-preview.sqlite ORBIT_SAMPLE_SHOTS=1 "$BIN" --window-preview /tmp/orbit-glass
ORBIT_LIGHT=1 ORBIT_STORE_PATH=/tmp/orbit-preview.sqlite ORBIT_SAMPLE_SHOTS=1 "$BIN" --window-preview /tmp/orbit-glass-light
```

深色和浅色模式都要看一遍。

## 提交 PR 前

- `swift build` 和 `swift test` 都要通过。
- 核心逻辑（`OrbitCore`）的改动请带单元测试。
- 界面改动请附截图（深色、浅色各一张），最好说明为什么这样改。
- 一个 PR 只做一件事，保持小而聚焦。
- 提交信息用 [Conventional Commits](https://www.conventionalcommits.org/) 风格：`feat:`、`fix:`、`polish:`、`refactor:`、`docs:`。

## 设计约定

- 不要提交 Glass 图标文件（`Resources/GlassIcons/*.png`、`Design/`），它们受作者许可证限制，已被 git 忽略。需要新图标时，先在 `GlassIcons.symbols` 里给它配一个 SF Symbol。
- 界面质感统一走 `Theme.swift` 的玻璃层，不要手写半透明底色：窗口用 `WindowBackdrop()` + `.glassWindow()`，卡片/工具栏/控件用 `.glassSurface(…)`，浮在桌面上的截图工具栏和角标用 `.hudGlass(…)`。
- 界面用 macOS 26 的 Liquid Glass（`glassEffect`）和系统材质，不再为旧系统写材质回退。
- 浮动 HUD 用系统 HUD 毛玻璃（`NSVisualEffectView.hudWindow` + 深色遮罩），不用 Liquid Glass：Liquid Glass 在浅色截图上会变浅（白图标看不见），在深色上又会发实，无法同时保证通透和对比度。
- 不要把玻璃加在内容的 `.background` 里：Liquid Glass 会合成到内容上方并把图标折射模糊；玻璃要么包住内容本身，要么只用于窗口背景。
- `ORBIT_FLAT` 的离屏渲染用实色，保证验证图可读。
- 玻璃只用在界面外壳上。分享图、截图本身、编辑器里的画布要导出成不透明的像素，不要带玻璃或桌面模糊。
- 不加无意义的描边、分割线和渐变装饰；控件（按钮、分段控件、开关）的质感也统一在 `Theme.swift` 里。
- 完整支持系统深色和浅色模式，颜色用 `Theme` 里随系统外观变化的颜色，不要写死。
- 分享图里所有视觉选项默认可调，不要写死。
- 所有数据只在本机处理，不要加任何网络请求。

## 报告问题

请使用 Issue 模板，并写明 macOS 版本。涉及屏幕使用时间读不到的问题，请说明是否已授予完全磁盘访问。

## Localization

The UI is Simplified Chinese (source language) and English; it follows the system language. Chinese text in code is the key:
SwiftUI `Text("…")` and `String(localized: "…")` look it up in `Packaging/Localization/en.lproj/Localizable.strings`,
which `scripts/build-app.sh` copies into the app. Enum raw values that are shown in the UI are looked up through
`LocalizedStringKey(rawValue)`, so they need an entry too (the compiler can't see them).

- Add the English line for every new Chinese string. Use positional specifiers (`%1$@`) when word order differs.
- `scripts/i18n-scan.py` lists Chinese literals the compiler did not extract; `scripts/i18n-check.py <dir>` compares
  extracted keys with the `.strings` file (see the scripts for usage).
- Check the result with `build/Orbit.app/Contents/MacOS/Orbit -AppleLanguages "(en)" --render-check <dir>`.
