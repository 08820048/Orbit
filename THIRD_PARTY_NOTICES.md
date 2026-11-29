# 第三方素材

Orbit 的**代码**以 MIT 许可证发布（见 [LICENSE](LICENSE)）。下面这些随仓库分发的素材不属于 MIT 许可范围，各自遵循自己的许可证。

## Glass 图标包（不在本仓库中）

- 作者：Vinz（[@hivinz_](https://twitter.com/hivinz_)）
- 内容：40 张 Glass 风格的 3D 图标。Orbit 官方发布的安装包里用了其中的一部分。
- 许可证（作者的原文）：

  > License: Free for personal and commercial use. Use the icons in client work, apps, websites and products you sell. Please don't resell or share the icons themselves as an icon pack. Credit is appreciated but not required.

- **图标文件没有放进本仓库。** 许可证允许在 App 里使用，但不允许把图标本身当作图标包再分享，所以公开仓库不包含它们。没有这些文件时，Orbit 会用 SF Symbols 代替，功能完全一样。
- 如果你有这套图标的合法副本，可以放进 `Sources/OrbitApp/Resources/GlassIcons/`（命名为 `glass-<序号>.png`），这个目录里的 PNG 已被 git 忽略。

## 内置背景图

`Sources/OrbitApp/Resources/Backgrounds/` 里的图片全部来自 [Pexels](https://www.pexels.com/)，遵循 [Pexels License](https://www.pexels.com/license/)：可免费用于商业用途、可修改、无需署名。这里仍列出摄影师，作为致谢。

| 文件 | 内容 | 摄影师 | Pexels ID |
| ---- | ---- | ---- | ---- |
| mist-lake.jpg | 云雾湖山 | Curtis Guppy | 11735178 |
| dark-lake.jpg | 暗色湖面 | Connor Scott McManus | 17366732 |
| milkyway.jpg | 银河山脊 | Pixabay | 355465 |
| alps-night.jpg | 雪山星夜 | Marek Piwnicki | 9202295 |
| horizon.jpg | 海平线 | RUNZE YUAN | 35259393 |
| sunset-sea.jpg | 红霞海面 | Darya Grey_Owl | 27375530 |
| fluid-blue.jpg | 蓝绿流体 | Landiva Weber | 33562120 |
| fjord.jpg | 峡湾暮色 | Pexels | 35671454 |

## 终端工具 logo

`Sources/OrbitApp/Resources/BrandLogos/` 里的 logo 来自 [@lobehub/icons-static-png](https://github.com/lobehub/lobe-icons)（MIT 许可证），缩放到 256 px。

各 logo 的商标权归其所有者所有（Anthropic、OpenAI、Google、Alibaba、Moonshot AI、Cursor、GitHub、Sourcegraph、Block、Ollama、Cline、LM Studio、Windsurf、ByteDance、Tencent、Qoder、JetBrains、DeepSeek 等），仅用于在用户自己生成的分享图中指代对应产品，不代表这些公司与 Orbit 有任何关联或认可。

## Tabler 图标

`Sources/OrbitApp/Resources/Tabler/` 里的界面图标来自 [Tabler Icons](https://tabler.io/icons)（线性 outline 版本），MIT 许可证：

> Copyright (c) 2020-2026 Paweł Kuna. Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files, to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the condition that the above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.

需要新图标时，从 https://github.com/tabler/tabler-icons/tree/main/icons/outline 取同名 SVG 放进这个目录，代码里用 `TIcon("名称")`（SwiftUI）或 `Tabler.image("名称")`（AppKit）。
