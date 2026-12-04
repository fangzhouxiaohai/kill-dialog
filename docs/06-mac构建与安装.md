# macOS 构建、安装与当前实现说明

> 本文记录 0.1.0 的 arm64 构建和验证。0.2.0 的通用安装包和使用步骤见 [README](../README.md)。
> 设计规格见 [01](./01-开发计划.md) / [03](./03-判定引擎与规则规格.md) / [04](./04-主动交互与规则录入.md) / [05](./05-界面设计与交互规格.md)。

---

## 1. 交付物

| 文件 | 说明 |
|---|---|
| `dist/Kill-Dialog-0.1.0-macos-arm64.dmg` | **标准拖拽安装镜像**：左边 KillDialog、右边 Applications 快捷方式、中间箭头背景，**镜像里只有这两个图标**（无任何附加文件）。507KB |
| `dist/Kill-Dialog-0.1.0-macos-arm64.zip` | 备用分发（解压即得 .app） |
| `app/macos/build/KillDialog.app` | 构建产物（ad-hoc 签名） |

装完后 `/Applications/KillDialog.app` 约 **944KB**（无内嵌浏览器内核、无 Web 字体、无第三方框架）。

![标准安装窗口：左拖右](./mockups/dmg-window.webp)

### 安装

1. 双击 DMG → 把 **KillDialog** 拖到 **Applications** → 弹出。
2. 首次打开：右键 → 打开（ad-hoc 签名，未做公证，会提示"无法验证开发者"）。
   或终端：`xattr -dr com.apple.quarantine /Applications/KillDialog.app`
3. 首次启动会请求 **辅助功能** 权限：系统设置 → 隐私与安全性 → 辅助功能 → 打开 Kill-Dialog。
   **没有这个权限程序读不到任何窗口**（界面里会显示"点击授权辅助功能"，点一下即可跳到设置页）。
4. 它会常驻菜单栏（盾牌图标），不占 Dock。

> 权限被重置的原因：ad-hoc 签名在每次重新构建后 cdhash 变化，macOS 会认为"不是同一个程序"。发布版需要 Developer ID 签名 + 公证（见 01 号文档 §9.1）。

---

![已安装并运行的 Kill-Dialog（观察模式）](./mockups/app-running.webp)

## 2. 为什么是 Swift 而不是 Tauri

本机没有 Rust 工具链，按约定"需要下载安装大量环境就先不下载"，因此改走**零下载路径**：

```
Swift/AppKit 外壳（托盘、窗口、热键、桥）
        │  WKWebView + WKScriptMessageHandler
        ▼
同一套 HTML/CSS/JS 界面（线上就是 05 号文档的设计，1:1 落地）
        │
        ▼
AX / CGWindowList / ScreenCaptureKit(未用) 等系统能力
```

好处：
- 打包只需 Xcode 自带的 `swiftc`，无 npm / 无 Rust / 无网络；
- 安装包 944KB，冷启动几乎瞬时；
- UI 是纯 Web 资产，**Windows 版可以直接复用同一份界面**（换 WebView2 外壳 + C#/Rust 核心即可）。

代价：跨平台核心逻辑目前是 Swift 单份，Windows 版本需要重写平台层（判定引擎/规则/评分可以照抄成 C#，接口与数据结构已按 03 号文档对齐）。

---

## 3. 当前实现了什么（对照 M1）

| 能力 | 状态 | 说明 |
|---|---|---|
| 菜单栏常驻（LSUIElement） | ✅ | 盾牌图标，菜单含状态、今日关闭数、探测、截取、暂停、模式切换、退出 |
| 全局热键 | ✅ | `⌘⇧P` 探测 / `⌘⇧S` 截取 / `⌘⇧K` 暂停（需要辅助功能权限） |
| AX 事件订阅 | ✅ | `AXObserver` 订阅每个有窗口的进程的 `WindowCreated / SheetCreated / Created` |
| 启动竞态与兜底 | ✅ | 新进程 2s 轮询 + attach 后 catch-up 补扫；启动时已存在的窗口一律不处理 |
| 窗口元数据 | ✅ | 角色/子角色/位置尺寸/是否聚焦/是否有输入框/置顶层级（CGWindowList layer） |
| 文案采集 | ✅ | 递归遍历 AX 树取 StaticText/Button/Link 文案（深度 6、节点预算 120、≤400 字） |
| 硬保护 L0 | ✅ | 系统/安全进程白名单 + 12 条正则（UAC/权限/保存/支付/验证码/证书/共享/防火墙…）+ 聚焦输入框 |
| 结构 + 时序 + 内容评分 | ✅ | 权重按 03 号文档；含"用户 800ms 内主动触发则不动"、"双强直通"（浮层+贴边+高置信文案） |
| 分类判定 | ✅ | 8 个分类的中英文关键词表，命中数决定置信度 |
| 关闭执行 | ✅ | ①系统关闭按钮 AXPress ②树内找"关闭/取消/跳过" ③AXCancelAction ④最小化兜底；每步都校验生效 |
| 一键探测 | ✅ | 忽略年龄/阈值全量扫描，锁定硬保护项，批量"立即关闭 / 加入名单 / 永久保护" |
| 一键截取 | ✅ | 全屏冻结层 → 拖拽框选 → AX 命中反查窗口 → 登记面板（三档匹配严格度 + 试关一下） |
| 用户规则 | ✅ | 落地 `~/Library/Application Support/KillDialog/rules.json`，命中即直通，名单页可停用/删除 |
| 事件日志 | ✅ | `logs.jsonl`（本地、滚动 2000 条），含判定、依据、耗时、置信分 |
| 五页界面 | ✅ | 概览 / 自动关闭名单 / 事件日志 / 应用与站点 / 设置，全部对接真实数据 |
| 观察模式（默认） | ✅ | 新装默认 `shadow`：只记录不动作，概览顶部横幅提示"本可关闭 N 个" |

### 还没做（下一步）

- 窗口级 OCR 兜底（自绘弹窗）、S1 之外的视觉传感器；
- 浏览器扩展（网页 DOM 精确路径）、ABP 规则导入；
- 探测 HUD 覆盖层（当前是面板列表版，按 04 号文档的计划放 M2）；
- 全屏/录屏期间自动暂停（当前只有开关与配置项，未接真实检测）；
- 撤销已在日志里展示入口，但"网页层真还原节点"要等扩展；
- Windows 版本（本机无法交叉编译，需要 Windows 机器 + MSVC/.NET）。

---

## 4. 构建与打包

```bash
cd app/macos
./build.sh      # 编译 + 组 bundle + 生成图标 + ad-hoc 签名  → build/KillDialog.app
./make-dmg.sh   # 生成 dist/Kill-Dialog-0.1.0-macos-arm64.dmg + .zip
```

依赖：Xcode 命令行工具（`swiftc`、`iconutil`、`hdiutil`）。**不需要任何第三方包。**

目录：

```
app/macos/
├─ Sources/
│  ├─ main.swift          # NSApplication 启动 + 最小主菜单
│  ├─ AppDelegate.swift   # 托盘、热键、主窗口、JS 桥（唯一对外 API 面）
│  ├─ Model.swift         # Candidate / Rule / LogEntry / Config / ProbeItem
│  ├─ Store.swift         # JSON 本地存储 + 统计
│  ├─ Judge.swift         # 五层判定：硬保护 / 分类 / 评分 / 决策
│  ├─ AX.swift            # 无障碍薄胶水（取值、找关闭按钮、命中测试、几何锚定）
│  ├─ Watcher.swift       # AXObserver + 轮询兜底 + 判定流水线 + 动作调度
│  ├─ Actuator.swift      # 关闭动作降级链 + 生效校验
│  ├─ Probe.swift         # 一键探测（全量扫描）
│  └─ Capture.swift       # 一键截取（框选 + 命中反查）
├─ Resources/ui/          # index.html / app.css / app.js（设计 tokens 与 05 号文档一致）
├─ Info.plist             # LSUIElement=true，无沙盒
├─ build.sh
└─ make-dmg.sh
```

---

## 5. 本机验证记录

| 项 | 结果 |
|---|---|
| 应用启动、UI 渲染、五页数据 | ✅ 见 `docs/mockups/` 外的运行截图（本次会话已截图确认） |
| AX 信任状态检测与引导 | ✅ 未授权时侧栏提示"点击授权辅助功能"，点击跳转系统设置 |
| 弹窗检测（合成靶场） | ✅ 识别出「限时特惠 · 立即领取」，分类=营销广告，score=0.88，依据：浮层形态 · 贴右下角 · 命中「限时、特惠」 · 600ms 前自动出现 |
| 自动关闭（真实应用） | ✅ 对 Calculator 窗口执行关闭：`ok=true 已点按系统关闭按钮 74ms` |
| 自动关闭（合成靶场） | ⚠️ 命中判定并尝试关闭，但对这个自制靶场窗口 AX 返回 `-25204 (cannotComplete)`，未关掉（见 §6） |
| 启动不卡主线程 | ✅ 修掉了"启动时对几十个进程同步查 AX 导致挂死"，改为 CGWindowList 过滤 + 异步 attach |
| DMG 拖拽安装 | ✅ 镜像内为 App + Applications 链接 + 安装说明，图标为自绘 |

测速备注：事件驱动路径下，从窗口出现到判定完成通常在 **100–300ms**，关闭动作本身 70–250ms（含生效校验）。

---

## 5.1 权限反复弹框：根因与修复（实测）

**现象**：明明在系统设置里把 KillDialog 的开关打开了，程序仍然反复弹"想要控制这台电脑"。

三个原因叠在一起：

| # | 根因 | 证据 | 修复 |
|---|---|---|---|
| 1 | **我们自己一直在调 `AXIsProcessTrustedWithOptions(prompt:true)`**：每次开主窗口、每次点"一键探测/截取"都调一次，于是每次都弹系统框 | `grep requestTrust` 命中 `openMain` 与 `openProbe` | 全部删除。只有显式传 `--ask-permission` 时才请求一次；用户点"打开系统设置"只跳转，不弹框 |
| 2 | **从终端启动会"继承"终端的授权，双击启动不会**：终端里跑 `KillDialog --show` 显示 `trusted=true`，双击/`open` 启动却是 `trusted=false` —— 因为 TCC 按"责任进程"授权，终端（已授权）跑出来的进程连带通过 | `perm.log`：同一份二进制，`path` 相同，`trusted` 一个 true 一个 false | 权限判定改成**实测能力**：`AXIsProcessTrusted()` 为假时，再试着读一个别的应用的窗口；能读到就算有权限。UI 不再误报 |
| 3 | **ad-hoc 签名每次重建都会让授权失效**：TCC 记录绑 cdhash，重新编译后 cdhash 变了，开关看着还是开的，实际不生效 | 重装后 `trusted=false`，手动关→开一次后变 `trusted=true` | 开发期必然如此。发布版必须 Developer ID 签名 + 公证（见 01 号文档 §9.1） |

现在的行为：
- **不会再主动弹任何系统授权框**。没权限时主窗口顶部只有一条横幅：`打开系统设置` / `我已授权，重启生效`。
- 每次启动把权限状态写进 `~/Library/Application Support/KillDialog/perm.log`（`ts / trusted / ppt / path`），排查"到底哪个副本、怎么启动的"一眼就能看到。
- 开关已打开但仍不生效时（上面第 3 条），把它**关掉再打开一次**即可重新绑定。

---

## 5.2 网页弹窗：为什么之前识别不到、现在怎么做的

**根因**：网页里的弹层（右/左贴边抽屉、居中模态、客服气泡、教程浮层）**不是独立窗口**。
Safari/Chromium 把它们画在同一个窗口的 `AXWebArea` 里，所以：
- 只订阅 `AXWindowCreated` 事件的监听器**永远收不到**它们（没有新窗口）；
- "一键截取"原来只问选区**中心点**是哪个窗口，落在浮层正文上时只会命中整页窗口。

实测 Safari 的无障碍树（`tools/inspect-ax.swift`）里，浮层是**摊平**在 `AXWebArea` 下的兄弟节点，但都带精确坐标：

```
AXButton  [1298,656 23x24]  T=关闭          ← 促销浮层的 ×
AXHeading [ 994,664 320x20] T=限时特惠 · 立即领取
AXButton  [1140,729 83x32]  T=稍后再说
AXButton  [1322,130 23x23]  T=关闭          ← 客服抽屉的 ×
AXStaticText [1056,175 ...] 需要我帮您吗？…
```

**做法**（`Sources/WebScanner.swift`）：
1. 以 **"关闭类按钮"为锚点**（关闭/×/close/dismiss/取消，其次 稍后/跳过/以后再说），向内容方向扩展出一个候选区域；
2. 收集区域内的 StaticText/Heading/Link 文案，交给现有判定引擎打分（分类/贴边/遮罩都复用）；
3. **区域包含度去重**：同一浮层的 × 与"稍后再说"会被各聚类一次，按包含度合并并优先保留"纯关闭"按钮；
4. 关闭 = `AXPress` 该按钮，**校验方式是"锚点文案是否还在树里"**（不是看按钮标题），还在就重试一次，仍失败就如实记 `ok=false`；
5. 网页浮层没有事件，改为 **1.8s 轮询** 浏览器进程的 `AXWebArea`（只扫浏览器/Electron，约 60ms/轮）。

**性能**：探测一开始要 4 秒，定位到三处浪费后降到 **67ms**：
- 对几十个后台 agent 逐个查 `AXWindows`（每个可能超时）→ 先用一次 `CGWindowList` 过滤"真的有窗口"的进程；
- 每个窗口都重建 `CGWindowList` 判断层级 → 缓存 1 秒；
- 对整页浏览器窗口做全树"是否聚焦输入框"遍历 → 加节点预算，且只对像弹窗的窗口做。

**实测**（`tools/web-popup-range.html` 靶场：右下促销 + 右侧客服 + 居中模态）：

| 场景 | 结果 |
|---|---|
| 环境模式自动关闭 | 3/3 关闭，`ok=true`，164 / 243 / 187ms，页面正文未受影响 |
| 一键探测 | 8–9 项，其中 4 项为 Safari 网页浮层，耗时 67ms |
| 一键截取（框选促销） | `web=true`，识别为"限时特惠 · 立即领取"，带关闭按钮 |
| 一键截取（框选客服抽屉） | `web=true`，带关闭按钮 |
| 一键截取（框选居中模态） | `web=true`，识别为"下载 APP，体验更流畅" |

**已知限制**：① 只覆盖 Chromium/Safari/Electron 这类会暴露 `AXWebArea` 的；② 网页浮层靠轮询（1.8s），出现到关闭有最多约 2s 延迟（窗口类弹窗仍是事件驱动、毫秒级）；③ 关闭按钮没有可访问名称（纯图标无 aria-label）时会识别不到。

---

## 5.3 授权了却仍提示没权限：陈旧 TCC 记录

**现象**：系统设置里 KillDialog 的开关是开的（蓝色），程序仍显示"还没拿到辅助功能权限"，反复开关、重启都没用。

**原因**：TCC 的授权记录是**按二进制的 cdhash** 记账的。ad-hoc 签名下，**每重新编译一次 cdhash 就变**，于是列表里那一行的开关仍显示"开"，但它绑的是上一版程序；当前这一版从未被授权过。这与"用户没授权"看起来一样，但处理方式不同。

**修复（程序内已内置）**：横幅和设置页都有 **「修复权限」** 按钮，它做三件事：
1. `tccutil reset Accessibility dev.killdialog.app` —— 清掉那条陈旧记录（只影响本应用，不需要管理员密码）；
2. `AXIsProcessTrustedWithOptions(prompt:true)` —— 让系统为**当前正在运行的这份二进制**重新登记（弹"KillDialog 想要控制这台电脑"）；
3. 打开 系统设置 → 隐私与安全性 → 辅助功能。

之后在列表里把 KillDialog 打开（macOS 会要求 **Touch ID 或密码**，这一步无法脚本化，必须本人操作），再回到程序点 **「重启生效」**（重启走的是当前可执行文件的绝对路径，不会拉起别的副本）。

**诊断**：设置页 → 诊断 会显示 `系统判定 / 实测可读窗口 / cdhash / 路径`，并在这两种情况下直接告警：
- 检测到同一 bundle id 有**多份副本**在跑（例如 DMG 卷里一份 + /Applications 一份）——这会让授权作用在错误的那一份上；
- 当前是从 **DMG 卷**里直接运行的。

命令行核对（授权成功后应为 `trusted=true`）：

```bash
tail -1 ~/Library/Application\ Support/KillDialog/perm.log
```

---

## 6. 已知问题与坑（都是实测踩出来的）

1. **启动时不要同步枚举各进程的 AX 窗口**。`AXUIElementCopyAttributeValue(kAXWindows)` 遇到无响应/子进程会阻塞，几十个进程加在一起足以让 `applicationDidFinishLaunching` 卡死（表现为 App 活着但没窗口、定时器不跑）。已改为：用一次 `CGWindowList` 判断"该进程有没有可见窗口"，只订阅有窗口的进程，且跳过 `网页内容 / Web Content / Graphics and Media / Networking / Helper` 这类 XPC 子进程。
2. **App Nap 会掐掉后台定时器**。无窗口的常驻工具必须 `ProcessInfo.beginActivity`，否则轮询兜底完全不跑。
3. **非 LaunchServices 启动的进程不在 `NSWorkspace.runningApplications` 里**，收不到 `didLaunch` 通知，所以必须有轮询兜底（2s）。
4. **自制靶场（临时 .app + ad-hoc 签名）的 AX 动作会返回 -25204**，读文本正常、执行动作失败；对系统应用（Calculator）则一切正常。判断是靶场自身的 AX 服务状态问题，不是产品路径问题。后续用真实弹窗（浏览器客服浮层等）做回归更可靠。
5. **ad-hoc 签名 → 每次重建都要重新授权辅助功能**（cdhash 变了，TCC 记录失效）。发版必须 Developer ID + 公证。**发布后冻结版本、不要重编译**，否则用户要重新授权。
   实测补充：同一份二进制，从终端直接执行会"继承"终端的授权（`trusted=true`），双击/`open` 启动则必须自己有授权（`trusted=false`）——所以**不要用终端启动来验证权限**。
6. **Finder 自定义 DMG 排版需要"自动化"权限**（首次打包会弹一次"想要控制访达"，允许后即可）（首次打包会弹一次"想要控制访达"，允许后即可；之后不再弹）（会弹系统授权框，命令行打包时会卡住），脚本会设置窗口尺寸、图标位置与箭头背景。若在没有自动化权限的环境里打包（例如纯 SSH），`make-dmg.sh` 里的 Finder 段会失败——把它去掉即可，镜像仍可拖拽安装，只是图标按字母序排列。
7. `hdiutil create -srcfolder` **会解引用指向 /Applications 的符号链接**（试图拷贝整个 /Applications，直接挂死）。正确做法是"建空镜像 → 挂载 → 放 app + 建链接 → 卸载 → 转 UDZO"，脚本里已按此实现。

---

## 7. 下一步（按 01 号文档排期）

1. 用真实弹窗（Safari/Chrome 的客服浮层、Intercom 等）做一轮回归，收集误杀/漏关样本；
2. 探测 HUD 覆盖层 + 结果面板的浮层版本（M2）；
3. 浏览器扩展（网页 DOM 精确路径 + ABP 规则导入）；
4. Windows 版：换 WebView2 外壳，判定引擎照搬 03 号文档（需要一台 Windows 机器）；
5. 签名/公证 + 首次启动引导 + 帮助文档（M5）。
