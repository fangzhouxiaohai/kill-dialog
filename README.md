# 弹窗终结者（Kill-Dialog）

弹窗终结者常驻菜单栏或系统托盘，识别促销、升级推介、教程、调查和网页浮层，也可以登记特定弹窗供下次自动处理。

[下载 Mac 安装包 0.2.5（含 Safari 扩展）](https://github.com/fangzhouxiaohai/kill-dialog/releases/download/v0.2.5/Kill-Dialog-0.2.5-macos-universal.dmg) · [下载 Chrome / Edge 扩展 0.2.4](https://github.com/fangzhouxiaohai/kill-dialog/releases/download/v0.2.5/Kill-Dialog-0.2.4-browser.zip) · [macOS 与浏览器发行说明及 SHA-256 校验值](https://github.com/fangzhouxiaohai/kill-dialog/releases/tag/v0.2.5)

[下载 Windows x64 0.2.6](https://github.com/fangzhouxiaohai/kill-dialog/releases/download/v0.2.6/Kill-Dialog-0.2.6-win-x64-self-contained.zip) · [下载 Windows ARM64 0.2.6](https://github.com/fangzhouxiaohai/kill-dialog/releases/download/v0.2.6/Kill-Dialog-0.2.6-win-arm64-self-contained.zip) · [Windows 发行说明与 SHA-256 校验值](https://github.com/fangzhouxiaohai/kill-dialog/releases/tag/v0.2.6)

## 开源协议与免责声明

弹窗终结者采用 MIT-0（MIT 无署名许可）。个人和企业均可免费使用、复制、修改、合并、发布、分发、再许可或销售本软件，也可以将其集成到闭源商业产品中。无需署名，无需公开修改后的源码。完整条款见 [LICENSE](./LICENSE)。

本软件按现状提供，作者和版权所有者不提供任何明示或默示的担保。使用者应遵守适用法律，并对自己的使用、修改和分发行为负责。在适用法律允许的最大范围内，作者和版权所有者对因本软件或其使用、修改、分发等行为引起的索赔、损害或其他责任概不负责。

## 安装与使用

### macOS 0.2.5

打开下载的 DMG，将 `KillDialog.app` 拖入「应用程序」并从那里启动。支持 macOS 13 及以上版本，兼容 Intel 和 Apple Silicon。此版本使用本地签名，尚未经过 Apple 公证，首次启动时系统可能提示无法验证开发者。[Apple 首次打开说明](https://support.apple.com/zh-cn/102445)

打开菜单栏的设置，选择「自动关闭」，即可逐项控制桌面提示。在 Chromium 系浏览器中，「已弹出的翻译面板」和「保存或更新密码提示」都需要显式开启。识别后仅使用该气泡内的关闭控件。

再次打开应用会显示当前实例。Mac 同机只保留一个监视器，包括从 Finder、命令行或另一份程序副本启动。辅助功能设置变更后可点「重新检查」，程序也会自动刷新状态。

弹窗出现时用 ⌘⇧S 框选，或在「自动关闭名单」中选择「导入截图」。截图文字在本机识别，登记的规则绑定应用。桌面窗口操作使用 macOS 辅助功能权限。从旧的临时签名版切到 0.2.4 时，macOS 可能要求对新版确认一次辅助功能权限。本机后续构建复用同一份代码签名证书。

Mac 包内含 Safari 网页扩展。Safari 网页处理默认自动选择：扩展已启用时由扩展处理，未启用时由桌面程序通过辅助功能使用网页提供的关闭控件。在没有中性关闭按钮的页面，可恢复地隐藏元素需要网页扩展。

### Chrome / Edge / Chromium 0.2.4

将下载的扩展 ZIP 解压到固定目录。打开 Chrome 的 `chrome://extensions` 或 Edge 的 `edge://extensions`，启用「开发者模式」，点击「加载已解压的扩展程序」，选择含 `manifest.json` 的文件夹。更新时保留同一目录。网页处理默认使用自动模式，已有的模式选择会保留。

打开扩展菜单，在「阻止浏览器主动询问」中分别选择「是否翻译网页」或「是否保存账号密码」。这两项默认关闭，在支持相应浏览器接口的 Chromium 上可用。启用会由浏览器直接抑制该类询问；暂停自动模式或取消勾选会解除扩展的覆盖，恢复用户原有偏好。扩展无需读取已保存的账号或密码。[Chrome 浏览器设置接口](https://developer.chrome.com/docs/extensions/reference/api/privacy)

「网页浮层」提供十一项独立开关，覆盖 Cookie 通知、邮件订阅、地区与语言建议、推送邀请、下载应用、登录或注册邀请、会员推广、反馈调查、客服邀约、教程引导和营销广告。遇到遗漏，可通过扩展菜单点选特定浮层登记。切到停用或移除对应规则可恢复本地隐藏的浮层。已由网站原生按钮关闭的浮窗取决于网站自己的再次展示逻辑。

Safari 可在桌面应用设置中切换网页处理方式。其他 Chromium 系浏览器默认交给扩展处理。桌面上按截图明确登记的规则单独生效。

### Windows 0.2.6

下载对应架构的 Windows ZIP，将所有文件解压到同一个文件夹，然后运行 `KillDialog.exe`。压缩包自带 .NET 10 桌面运行时，无需另行安装。此版本为可执行文件、系统托盘和弹窗登记窗口添加了应用图标。同一台电脑只保留一个实例，同一账号再次打开时显示原实例的托盘菜单。在托盘菜单进入「自动关闭」及分类开关。可登记当前弹窗或导入截图并框选图案。原生 UI 自动点击仍待 Windows 实机验证。

### 构建

```bash
app/macos/build.sh && app/macos/make-dmg.sh
app/browser/build.sh
dotnet publish app/windows/KillDialog.csproj -c Release -r win-x64 --self-contained true
dotnet publish app/windows/KillDialog.csproj -c Release -r win-arm64 --self-contained true
```

本机 Mac 构建会复用用户专属的签名钥匙串，保存在 `~/Library/Application Support/KillDialog-Signing`。迁移构建机时需安全迁移该目录或使用原分发证书。`KD_MAC_SIGN_IDENTITY` 可指定已有的分发身份。本地签名包尚未进行 Apple 公证。

## 文档索引

| 文档 | 内容 |
|---|---|
| [01-开发计划](./docs/01-开发计划.md) | 目标与边界、多载体问题拆解、总体架构、五层传感器技术方案、技术选型、数据模型、性能预算、权限与安全合规、M0–M5 里程碑排期、风险清单、MVP 裁剪、验收指标 |
| [02-弹窗场景与关闭策略矩阵](./docs/02-弹窗场景与关闭策略矩阵.md) | 把"弹窗"穷举成 6 类载体 / 70+ 具体场景（含识别信号、关闭手段、风险等级）、覆盖优先级、**SDK 指纹库**、关键词库、硬保护清单、弹窗位置分布统计 |
| [03-判定引擎与规则规格](./docs/03-判定引擎与规则规格.md) | "非必要"的判定算法：L0 硬保护 → L1 开关 → L2 结构 → L3 时序 → L4 内容 → L5 评分、状态机、熔断器、规则 DSL、配置模型、学习模式、评测方法与 CI 门槛、单元测试清单 |
| [04-主动交互与规则录入](./docs/04-主动交互与规则录入.md) | 两个用户主动入口：**一键探测**（全量扫描 + HUD 标注 + 批量登记）、**一键截取**（框选 → 五路特征 → 三档匹配严格度 → 试关一下 → 入名单）、自动关闭名单管理、实现拆解与验收标准 |
| [06-mac构建与安装](./docs/06-mac构建与安装.md) | **实现现状**：交付物与安装步骤、为什么用 Swift 而非 Tauri、已实现/未实现清单、构建命令、本机验证记录、7 个实测踩出来的坑 |
| [05-界面设计与交互规格](./docs/05-界面设计与交互规格.md) | **可视化界面**：设计原则、色板/字体/间距 tokens（含对比度）、信息架构、5 个页面与 6 类浮层的布局与状态、12 个组件的状态矩阵、键盘与无障碍、实现映射、排期与验收 |

## 界面预览

![主窗口 · 概览](./docs/mockups/ui-main.png)

> 可运行原型：[`docs/mockups/ui-board.html`](./docs/mockups/ui-board.html)（浏览器直接打开，纯静态）· 另见 [探测面板与托盘](./docs/mockups/ui-panels.png) · [整板](./docs/mockups/ui-board.png)
> 出图：`swift tools/render/render.swift docs/mockups/ui-board.html docs/mockups/ui-main.png 1424 940 only-main`（WKWebView 无头渲染，屏幕外，不抢焦点）

## 五个核心判断

1. **没有单一 API 能抓全弹窗。** 弹窗有 6 类完全不同的技术载体（独立窗口 / 应用自绘 / 网页 DOM / iframe与Shadow DOM / Electron 内嵌网页 / 系统通知）。所以架构是四路传感器融合（无障碍树 + 浏览器扩展 + 截图OCR + 通知 API），按精度和成本分层降级。
2. **"非必要"必须靠五层漏斗判，且必须先钉死红线。** 系统权限、UAC/TCC、支付、未保存确认这类弹窗一旦被误关，代价是用户数据或安全，所以硬保护写在代码里、不参与评分、不受任何规则包与用户配置影响。
3. **真正的风险不是技术，而是"看起来像恶意软件"。** 枚举所有窗口、读界面文本、模拟点击、截屏——这组行为与木马高度重合。对策写进了计划：代码签名 + 安全软件白名单申报（提前 6 周启动）+ 不装键盘钩子/不注入/不联网 + 全本地推理 + 日志可审计。
4. **界面是"安不安全"的第一判断依据。** 这类工具最容易被当成流氓软件，所以界面必须像系统设置而不是营销页：中性灰阶、单一青绿强调色、1px 描边、无渐变、无 emoji 图标；硬保护项用"灰 + 锁 + 文字解释"而非红色。首屏 ≤ 300ms、对比度 ≥ 4.5:1、纯键盘可用，三条都是验收线。
5. **只靠自动判定一定不够，必须给用户两个"主动教程序"的入口。** 自动判定被刻意做得保守（宁漏不错），长尾弹窗只能靠用户补：**一键探测**（把当前屏幕上的弹窗一次性扫出来，批量加入自动关闭名单）与**一键截取**（框选一个弹窗，就地生成规则）。这既是覆盖长尾的手段，也是新用户 30 秒上手的核心体验——装完当天就能见效，不用等规则包慢慢覆盖。

## 推荐技术栈

Tauri 2（Rust 核心 + React 设置界面）+ 平台原生胶水（Windows: `windows`/`uiautomation` crate；macOS: Swift `AXBridge` + `ScreenCaptureKit`/`Vision`）+ 浏览器扩展（MV3，Chrome/Edge/Firefox）+ 系统 OCR 免模型推理 + 自训小分类器。安装包 ~20MB，空闲内存目标 40–80MB。

## 测试

[0.2.5 权限与单实例实测](docs/10-0.2.5-权限与单实例实测.md)

[0.2.4 原 20 项复查、140 站与 Mac 安装验收](docs/09-0.2.4-实测.md)

[0.2.3 真实网站和分类开关实测](docs/08-0.2.3-实测.md)

[0.2.2 真实网页、桌面和安装包实测结果](docs/07-0.2.2-实测.md)

`tools/test-macos.swift` 覆盖 macOS 的分类、阈值和保护规则。`tools/test-browser.mjs` 使用 Playwright 和 Chromium 加载真实扩展，检查关闭行为和关键反例。真实环境的跨软件覆盖率需要在独立标注样本上验收，当前固定样本用于回归测试。
