# KeepAwake — 设计文档

> 版本 0.4（设计稿 + 实现状态）· 目标平台 macOS 14+ · 原生 Swift / SwiftUI + AppKit
> v2：主应用更名 Agent Helper 并重构为多工具外壳（见 §0）
> 状态：M0 / M1 / M1.5 / M2 已实现并通过 117 项单元测试 + 真机端到端验证（含 OpenCode v2 插件、Human Help 悬浮引导 + MCP 工具）；M3 仅完成本地打包与 ad-hoc 签名（未做公证/DMG）。
> 范围：Keep Awake（防止 Mac 空闲睡眠/息屏）+ AI Agent 工作时自动保持唤醒；架构为后续功能留好扩展点，本期不实现。
> 关联文档：AI Agent Hook 调研与详细设计见 [AGENT-HOOKS.md](./AGENT-HOOKS.md)。

---

## 0. v2 多工具重构（Agent Helper，分支 `feat/extensions`）

> 2.0.0 起主应用更名为 **Agent Helper**（`AgentHelper.app`，bundle id `com.suke.agenthelper`），Keep Awake 变为其第一个工具；产品从"单一 Keep Awake 应用"升级为可挂载多个工具的外壳。

**模块与目录**

| 模块 | 职责 |
|---|---|
| `ToolKit`（原 FeatureKit） | `HelperTool` 协议（元数据 + 状态 + 三个视图工厂 + 生命周期）、`ToolRegistry`、`ToolSelection`（Popover/主窗口/深链共享选中工具） |
| `AppCore` | 领域层与通用设施（Keep Awake 模型/AwakeCoordinator/AgentLeaseStore、SettingsStore、L10n、AppInfo）；`SettingsStore.migrateLegacyDefaultsIfNeeded` 从旧 bundle id 迁移 `ka.*` |
| `AgentHookKit` | IPC（`IPCRequest.tool` 新增）、`AgentHookHandling` 协议、CLI/安装器支持 `--tool` 与 `agenthelper` CLI 名、旧 `keepawake` 命令与旧扩展文件（`keepawake.ts`）自动清理 |
| `IntegrationKit` | socket 与路由：`ping`/`show` 由外壳处理，`event` 按 `tool`（缺省 `keep-awake`）分发给已注册的 `AgentHookHandling` |
| `KeepAwakeFeature` | `KeepAwakeTool: HelperTool, AgentHookHandling`、`AwakeController`（去掉安装器/登录项等外壳职责）、`AwakePanelView`、`KeepAwakeMainView`、`KeepAwakeSettingsView` |
| `AgentsFeature`（新） | `AgentsTool: HelperTool`（id `agents`）、`AgentIntegrationsController`（hooks 安装/状态、Hook 通道健康）、`AgentsPopoverView`、`AgentsMainView`（同时用于设置页） |
| `HumanFeature`（新） | `HumanHelpTool: HelperTool, AgentHookHandling`（id `human`，处理 `op: human` 的 request/status/cancel）、`HumanHelpController`（队列/超时/历史）、`HumanHelpWindowController`（悬浮引导卡片 + 目标高亮圈）、`HumanHelpViews`、`HumanHelpLayout` |
| `AgentHelperApp` | 组合根 `AppEnvironment`、`ShellController`（登录项）、`ShellViews`（`PopoverRootView` / `MainWindowRootView` / `SettingsRootView` / `GeneralSettingsView` / `AboutView`）、窗口/状态栏控制器、URL scheme（`agenthelper://` + 旧 `keepawake://`） |

**UI 变化**

- **Popover**：外壳头部（图标 + Agent Helper + 设置/退出）→ 工具切换条（>1 个工具时：保持唤醒 / Agent 集成，图标+名称胶囊按钮）→ 当前工具固定尺寸面板（Keep Awake 去掉自己的头部；Agents 面板为集成列表 + Hook 通道状态）。`popoverSize` 由 `ShellLayout` 按 `popoverSize(for:toolCount:)` 计算；切换工具时同步 `NSPopover.contentSize` 保持顶部对齐。
- **主窗口**：改为 760×600 侧边栏布局 — 左侧 App 标识、工具列表（图标/名称/一行状态/活跃圆点）、底部设置…与退出 Agent Helper；右侧为选中工具详情（Keep Awake：状态卡+AI Agent 自动保持卡+工作原理；Agent 集成：Agent 列表含安装/重装/卸载+刷新、Hook 通道卡、工作原理）。
- **设置窗口**：改为 720×560 侧边栏布局 — 通用（登录启动、隐藏菜单栏图标）/ 保持唤醒 / Agent 集成 / 关于；Keeep Awake 的 AI Agent 开关与 TTL 等设置保留在 Keep Awake 页。
- **菜单栏**：图标改为 `wrench.and.screwdriver(.fill)`（活跃时填充）；标题取各工具 `menuBarTitle` 第一个非空值（Keep Awake 的倒计时或 `AI` 徽标）；右键菜单新增「打开主窗口」。
- **窗口定位**：`WindowPlacement.restoreOrCenter` 在内容视图布局/尺寸确定后再居中或恢复并钳制到屏幕可见区域（修复 NSHostingController 尚未布局时居中导致窗口偏出屏幕右缘的问题）。
- **状态悬浮窗**（`AppCore.FloatingPosition/FloatingWidgetLayout` 纯布局 + `AgentHelperApp.FloatingStatusController`/`FloatingStatusView`）：`NSPanel`（borderless、non-activating、`.floating` level、跨 Space、不抢焦点）在桌面显示 **Dock 风格外容器 + 圆形图标瓦片**，无文字。
  - 外层为 Dock 风格的磨砂玻璃容器：`RoundedRectangle(cornerRadius: 20)` + `.ultraThinMaterial`、上下高光渐变、亮边描边与内描边；内边距水平/垂直各 8pt，瓦片间距 6pt。面板高度 64pt，宽度 = 瓦片数×48 + (瓦片数−1)×6 + 16（1 瓦片 64pt、2 瓦片 118pt、3 瓦片 172pt）。
  - 瓦片为 **48×48pt 圆形**（与 Dock 应用图标等大，圆形渐变底 + 左上高光 + 细描边、白色 logo、右下角 11pt 状态点）：每个活跃 AI Agent 一个瓦片（`coordinator.leases` 按 agent 聚合：pi=π 橙、codex=`</>` 深灰、opencode=`{}` 青绿、claude-code=`*` 砖橙；绿点=工作中）；手动 Keep Awake 会话追加杯子瓦片（蓝底、绿点）；空闲时为 Agent Helper 扳手瓦片（灰点）；`batteryPaused` / `suppression` 时为 Agent Helper 瓦片（橙点）。悬停 tooltip 给出工具/Agent 名称、会话数或剩余时间；点击瓦片选中 Keep Awake 并打开主窗口。
  - 位置：`left` / `right` → 面板贴屏幕左/右缘（12pt 边距），垂直居中（`visibleFrame.midY`）；`dockLeft` / `dockRight` → 面板垂直居中于 Dock 预留条（`visibleFrame.minY - screenFrame.minY`，预留条高度 ≥ 面板高度时居中，否则退回底部角落）；`free` → 自由坐标（越界钳制，拖动结束后保存）。面板尺寸随瓦片数变化（由 0.4s 定时器检测状态签名变化后重排）；`NSApplication.didChangeScreenParametersNotification` 触发重算。Dock 图标区无免权限公开 API（CGWindowList 中 Dock 为全屏层），64pt 高的面板在 1280pt 屏约 190pt 的右侧空白区内仍可容纳 1–3 个瓦片。
  - 吸附：`isMovableByWindowBackground` 拖动，`windowDidMove` + 0.25s 防抖后由 `FloatingWidgetLayout.snapTarget` 判定：底部区域（高 max(84, dock高度+24)）左/右 12% 外 → dockLeft/dockRight；左右边缘 30pt → left/right；否则 free 并保存坐标。切换 snapped→free / free 状态变化时保持当前坐标。
  - 入口：设置 → 状态悬浮窗（显隐/位置 Picker）、菜单栏右键复选「显示状态悬浮窗」、`agenthelper floating show|hide|status|position …`、`agenthelper://floating?show=&position=`。
- **深链**：`agenthelper://main|settings|floating|icon?show=0/1|hook?...|tool?id=<tool-id>`（`keepawake://` 仍兼容），CLI `agenthelper main|settings|menubar|floating|doctor`。
- **新增工具方式**：实现 `HelperTool`（需要 hook 事件再实现 `AgentHookHandling`）→ 在 `AppEnvironment` 构造并加入 `ToolRegistry` + `registerHandler`；外壳 UI 自动列出，无需改 shell。
- **Human Help（“人类 MCP 工具”）**：`agenthelper mcp` 提供 stdio MCP server（JSON-RPC 2.0，仅暴露 `ask_human`）；参数：`message`（必填）、`title`、`steps[]`、`x/y/width/height`（主显示器左上原点、单位点，点或矩形锚点）、`timeout_seconds`（默认 900，3–7200）。MCP handler 在 `AgentHookKit.MCPProtocol`，通过 `HumanHelpClient` 以 `op: human`（`action: request/status/cancel`）走本地 socket；App 侧 `HumanHelpController` 生成 ticket、排队、超时与历史；`HumanHelpWindowController` 用两个不抢焦点的 borderless `NSPanel`（卡片 + 点击穿透高亮圈）定位：卡片优先在目标下方，放不下则上方，最后钳制到 `visibleFrame`；人类点击完成/取消后写回状态与可选备注，CLI/MCP 轮询到终态并返回 JSON。pi 的 MCP 配置由 `agenthelper mcp install --agent pi` 写入 `~/.pi/agent/mcp.json`（`exposure: direct`、`timeout: 1800`），其他 Agent 手动注册 stdio 命令。

**验证**：117 项单测（新增 `HumanFeatureTests`：请求归一化/排队/超时/取消/IPC 生命周期/布局；`AgentHookKitTests`：MCP 握手、`ask_human` 参数映射与错误、pi MCP 配置合并/卸载/非法 JSON） + 真机端到端验证（含 OpenCode v2 插件；`agenthelper human ask` 拉取 App、目标位置显示引导卡片与高亮圈、超时返回 `timedOut`）。

---


## 1. 目标与非目标

**一句话**：一个常驻菜单栏的原生小工具，一键/定时让 Mac 保持唤醒，可配置模式、时长与自动关闭条件；为将来加入更多「菜单栏小工具」类功能预留模块化结构。

| 目标 (P0) | 非目标（本期不做，仅预留） |
|---|---|
| 菜单栏常驻（无 Dock 图标），左键弹 Popover，右键菜单 | 其他功能（音量/亮度/剪贴板/快捷键等） |
| 保持屏幕常亮 / 仅系统不睡眠 两种模式 | 登录启动的 XPC helper、特权助手 |
| 时长：无限 / 15m / 30m / 1h / 2h / 自定义 | 开机自动恢复上一次会话 |
| 定时结束带倒计时；自动停止时发通知 | App Store 上架、自动更新（Sparkle） |
| 电量低于阈值自动停止（可关） | 全局热键、Shortcuts/App Intents（P1/P2） |
| 登录时启动（`SMAppService`）、中英文、设置窗口 | 修改系统电源设置（`pmset`/`caffeinate` 子进程） |
| **AI Agent 工作时自动保持唤醒**：hook → `keepawake` CLI → 本地 socket → 租约；Codex / pi / OpenCode 优先，崩溃/退出自动释放 | Claude Code 首版仅预留适配器（本机未安装，未真机验证） |
| 无 Xcode / 纯命令行可构建、可打包成 `.app` | 第三方依赖 |

**关键约束（本机环境）**：仅安装 Command Line Tools（无 Xcode），Swift 6.3 / macOS 26。因此构建以 **SwiftPM + 打包脚本** 为主，不依赖 `.xcodeproj`、`actool`、`xcstringstool`。

---

## 2. 产品设计

### 2.1 形态
- `LSUIElement = true` 的 Agent App：不出现在 Dock 和 Cmd-Tab，只在菜单栏显示图标。
- 左键点击状态栏图标 → Popover（`.transient`，约 320pt 宽）；右键 → 原生菜单（`设置…`、`退出`）。
- 「设置…」打开独立窗口（SwiftUI `Settings` scene，`openSettings` 环境动作，macOS 14+）。

### 2.2 Popover（主界面）

```
┌────────────────────────────────────────┐
│ ☕ KeepAwake                     ⚙     │
│                                        │
│   保持唤醒        [ ●━━━ ]             │  ← 大开关（以当前时长立即开始/停止）
│   剩余 1:12:40（或：无限期）           │
│                                        │
│   模式   [ 屏幕常亮 | 仅后台运行 ]      │  ← 分段控件；激活中切换立即生效
│                                        │
│   时长   [无限] [15m] [30m] [1h] [2h]  │  ← chip；空闲时点 chip = 立即开始
│          [ 自定义… ]                   │
│                                        │
│   ────────────────────────────────     │
│   ⚡ 已接电源 · 86%        🔔 通知中    │  ← 状态栏（仅展示）
└────────────────────────────────────────┘
```

- 交互规则：
  - **空闲**：点任意时长 chip → 立即以当前模式开始该时长；大开关 → 以「上次使用的时长」开始（默认无限）。
  - **激活中**：大开关 = 停止；切模式 → 释放旧断言并申请新断言（会话不中断）；改时长 → 重置结束时间；选「无限」→ 去掉倒计时。
  - 底部状态行实时反映电源（外接/电池 + 百分比）；点击整行或 ⚙ 打开设置。
  - **Agent 驱动时**：剩余时间位置显示 `🤖 Codex 正在保持 · 2 个会话`（点击展开租约列表：agent、会话、开始时间）；手动停止会进入 suppression，直到下一个 agent `begin` 事件才解除。
- 菜单栏图标状态：
  - 空闲：`cup.and.saucer`（模板图标）
  - 激活：`cup.and.saucer.fill` + 倒计时文字 `59:12`（等宽数字；无限期只显示图标）；文字可在设置中关闭。
  - 激活中图标不使用动画（省事、不分散注意力）。

### 2.2b 主窗口（点击 App 图标 / Dock / `keepawake main` 打开）

- 触发：默认启动（双击 App、Dock/Finder/Launchpad、`open -a`）、再次点击已运行 App 的图标（`applicationShouldHandleReopen`）、`keepawake://main`、`keepawake main`、第二个实例启动时经 socket 发 `show` 请求。
- 不触发：登录项启动（`keyAELaunchedAsLogInItem`）、URL 启动（`keepawake://settings|hook|icon`）、hook 自动拉起（CLI 传 `--args --background`）。
- 内容（`MainView`，580×660，可滚动）：标题与版本；状态卡（状态/倒计时/开关/模式/时长 chip/电源）；AI Agent 活动卡（活跃租约：agent + 会话 + 开始时间；集成状态列表；跳转设置）；操作行（打开设置…、隐藏菜单栏图标、退出）；工作原理与限制说明、Hook socket 路径。
- 单实例：socket 已被占用时，新进程通过 `op:"show"` 请求已有实例显示主窗口后立即退出（`AgentIntegrationService.onShowRequested`）。
- 窗口关闭后 App 仍为 `LSUIElement`（无 Dock 图标）在后台运行。

### 2.3 设置窗口

| 分组 | 项 | 默认 |
|---|---|---|
| 通用 | 登录时启动（`SMAppService.mainApp()`） | 关 |
| 通用 | 菜单栏显示倒计时 | 开 |
| 通用 | 隐藏菜单栏图标（App 继续后台运行；恢复：`keepawake settings` / `keepawake menubar show` / `keepawake://settings`） | 关 |
| 保持唤醒 | 默认模式（屏幕常亮 / 仅后台运行） | 屏幕常亮 |
| 保持唤醒 | 默认时长（无限/15m/30m/1h/2h） | 无限 |
| 保持唤醒 | 电量保护：低于 阈值(%) 时自动停止（10/20/30） | 关，20% |
| 保持唤醒 | 自动停止时发系统通知 | 开 |
| 关于 | 版本、原理说明（使用系统电源断言，不修改系统设置） | — |
| **AI Agent** | 总开关「Agent 工作时自动保持唤醒」 | 开 |
| AI Agent | Agent 触发时的模式（屏幕常亮 / 仅后台运行） | 屏幕常亮 |
| AI Agent | 空闲超时 TTL（pid 不可得时兜底，5–120 分钟；pid 存活时按 max(2×TTL, 10 分钟) 宽松上限） | 30 分钟 |
| AI Agent | 菜单栏显示 `AI` 标记 | 开 |
| AI Agent | 每个 agent 一行：检测状态（已安装/待信任/未检测到）+ 安装/卸载；Codex 安装后提示去 TUI 里 Trust | — |

### 2.4 通知与提示
- 仅在**非用户主动停止**时通知：「保持唤醒已结束：倒计时结束 / 电量低于 20%」。
- 使用 `UNUserNotificationCenter`，懒请求权限（首次激活会话时）；被拒绝则静默，不影响功能。
- 不播放声音；App 不弹模态提示。

---

## 3. 技术选型

| 维度 | 选择 | 理由 |
|---|---|---|
| 语言/UI | Swift 6（严格并发）+ SwiftUI + 少量 AppKit | 原生、体积小、系统级集成 |
| 状态管理 | Observation（`@Observable`，`@MainActor`） | macOS 14+，无需第三方 |
| 菜单栏宿主 | `NSStatusItem` + `NSPopover(NSHostingController)` | 需要左/右键不同行为、动态标题（倒计时），`MenuBarExtra` 做不到 |
| 核心电源 API | IOKit `IOPMAssertionCreateWithName` / `IOPMAssertionRelease` | 官方公开 API，无需 root，进程退出/崩溃自动释放；`caffeinate` 同源 |
| 电源状态 | IOKit `IOPSCopyPowerSourcesInfo` / `IOPSNotificationCreateRunLoopSource` | 拿 AC/电池与百分比 |
| 登录启动 | `ServiceManagement.SMAppService.mainApp` | macOS 13+ 官方 API，无需 helper |
| 持久化 | `UserDefaults`（类型化封装 `SettingsStore`） | 少量配置，无需数据库 |
| 构建 | SwiftPM（多 target）+ `Scripts/bundle.sh` 组装 `.app` | 无 Xcode 可跑 |
| 依赖 | 无第三方库 | 降低维护成本 |
| 沙盒 | **App Sandbox OFF**（无 entitlements）：App 与 CLI 需共享 `~/Library/Application Support/KeepAwake/ipc.sock`，关沙盒最简；已实现 `keepawake://hook?...` URL scheme 作为备选传输 | 自用/Developer ID 分发无影响；如需上架 App Store 再评估沙盒 + network entitlement |
| AI Agent 集成 | 各 Agent 官方 hook/extension + 薄 `keepawake` CLI + UNIX socket 租约（详见 AGENT-HOOKS.md） | 无 root、无注入、不阻塞 agent；租约带 pid 存活探测 + TTL 兜底 |
| 签名 | 本地 ad-hoc；发布用 Developer ID + Hardened Runtime + 公证 | 两种都能走通 |

**断言类型映射（来自 SDK 头文件 `IOPMLib.h`）**：

| 模式 | IOKit 断言 | 语义 |
|---|---|---|
| 屏幕常亮 `screenOn`（默认） | `kIOPMAssertPreventUserIdleDisplaySleep` | 屏幕不因空闲变暗/熄灭；头文件明确说明此时系统也不会空闲睡眠 |
| 仅后台运行 `systemOnly` | `kIOPMAssertPreventUserIdleSystemSleep` | 允许息屏，系统不因空闲睡眠（下载/编译/渲染场景） |

- 已核实：`PreventSystemSleep` 自 10.9 起已废弃且「不受支持」，**不使用**，因此不提供「强防睡眠」模式。
- 断言 reason 形如 `"KeepAwake: user session (screenOn)"`，便于用 `pmset -g assertions` 排查。
- 若屏幕当前已熄灭，创建断言**不会**点亮屏幕；激活时调用一次 `IOPMAssertionDeclareUserActivity` 仅作为 P1 可选优化，本期可省。
- 不使用 `caffeinate` 子进程、不跑 `pmset`：避免进程管理复杂度和权限问题。

---

## 4. 架构

```
┌──────────────────────────────────────────────────────────────┐
│ KeepAwakeApp（可执行目标）                                     │
│  AppKit main.swift/AppDelegate · StatusItemController · 设置窗口 │
│  FeatureRegistry（本期仅 KeepAwakeFeature 一个）               │
└───────────────┬──────────────────────────────────────────────┘
                │ 依赖
┌───────────────▼──────────────────────────────────────────────┐
│ KeepAwakeFeature（功能模块：UI + 控制器）                      │
│  AwakeController(@Observable, @MainActor) · AwakePanelView    │
│  只依赖 AppCore 的协议，不直接碰 IOKit                          │
└───────────────┬──────────────────────────────────────────────┘
                │ 协议
┌───────────────▼──────────────────────────────────────────────┐
│ AppCore（纯 Swift 领域层，无 AppKit/IOKit 依赖，可测）          │
│  AwakeMode · SessionEnd · StopReason · AwakeSession(状态机)    │
│  SettingsStore · 协议: AssertionDriving / PowerSourceReading /  │
│  Clock · Notifying                                               │
└───────────────▲──────────────────────────────────────────────┘
                │ 实现
┌───────────────┴──────────────────────────────────────────────┐
│ PowerKit（系统集成层）                                         │
│  IOPMAssertionDriver · PowerSourceMonitor ·                   │
│  LaunchAtLoginService · NotificationService                   │
└──────────────────────────────────────────────────────────────┘
        FeatureKit（很薄）：AppFeature 协议 + FeatureRegistry + AppServices 容器
```

**AI Agent 集成链路**（详见 [AGENT-HOOKS.md](./AGENT-HOOKS.md) §3）：Agent hook → `keepawake` CLI（`HookCLI` 目标，同 bundle 内）→ UNIX socket → `AgentLeaseServer`（`IntegrationKit`）→ `AgentLeaseStore` / `LivenessProbe` / TTL → `AwakeCoordinator`。事件→动作的规则表（begin/refresh/end/ignore）在 App 侧的 `AgentHookKit` 里按 agent 分开定义，hook 只转发原文。

### 4.1 分层原则
1. **领域层不认识系统 API**：`AppCore` 只定义状态机与协议，所有副作用（申请断言、读电量、通知、取当前时间）通过协议注入 → 单测全用 Fake。
2. **依赖注入，不用全局单例**：`AppServices` 在 `App` 启动时组装一次，向下传；功能模块通过 `init(services:)` 获取能力。
3. **只保留一个功能时的「扩展点」很薄**：一个 `AppFeature` 协议 + 一个 Registry，**不做**动态插件/XPC/多进程。等第二个功能真正出现时，再把 Popover 根视图从「直接渲染唯一 panel」升级为「分段/列表切换」。

### 4.2 未来功能接入方式（示意，本期不写）
```swift
@MainActor protocol AppFeature: AnyObject {
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    func makePanel() -> AnyView
}
```
新增功能（如「显示器亮度」「音频输出切换」「剪贴板历史」）= 新建 `Sources/XxxFeature` 目标 + 一个 `AppFeature` 实现 + 在 Registry 注册；`FeatureKit` 的 `AppServices` 按需扩展服务协议。`KeepAwake` 本身不感知其他功能。

### 4.3 目录结构

```
KeepAwake/
├── Package.swift                    # swift-tools-version 6.0; platforms: [.macOS(.v14)]
├── App/
│   ├── Info.plist                  # LSUIElement、URL scheme 等（无沙盒 entitlement）
│   └── Resources/zh-Hans.lproj/Localizable.strings  # 英文源串即 key
├── Sources/
│   ├── AppCore/
│   │   ├── AwakeMode.swift          # enum screenOn / systemOnly
│   │   ├── AwakeSession.swift       # 状态机（纯值类型/结构体）
│   │   ├── SessionEnd.swift         # .indefinite / .at(Date)
│   │   ├── StopReason.swift
│   │   ├── Settings.swift           # 设置项 + UserDefaults 封装
│   │   └── Protocols.swift          # AssertionDriving, PowerSourceReading, Clock, Notifying
│   ├── PowerKit/
│   │   ├── IOPMAssertionDriver.swift
│   │   ├── PowerSourceMonitor.swift
│   │   ├── LaunchAtLoginService.swift
│   │   └── NotificationService.swift
│   ├── FeatureKit/
│   │   ├── AppFeature.swift
│   │   ├── FeatureRegistry.swift
│   │   └── AppServices.swift
│   ├── AgentHookKit/                # 纯 Swift：事件模型、事件→动作规则表、租约、安装器（合并/备份/幂等）、NDJSON 协议
│   │   ├── AgentEvent.swift · AgentEventRules.swift
│   │   ├── AgentLease.swift · AgentLeaseStore.swift
│   │   ├── HookInstallers/{CodexHooks,PiExtension,OpenCodePlugin,ClaudeHooks}.swift
│   │   └── IPCMessage.swift
│   ├── IntegrationKit/              # App 侧：AgentLeaseServer(socket)、LivenessProbe、AgentIntegrationService
│   ├── HookCLI/                     # 可执行目标 keepawake：hook / hooks install|uninstall|status / doctor / ping
│   ├── KeepAwakeFeature/
│   │   ├── AwakeController.swift    # @Observable UI 控制器 + 1s ticker
│   │   ├── AppEnvironment.swift     # 组合根
│   │   ├── SettingsView.swift / AwakePanelView.swift
│   │   ├── (AwakeCoordinator 位于 AppCore)
│   │   ├── AwakePanelView.swift
│   │   ├── AgentsSettingsView.swift # 设置 → AI Agent 页
│   │   └── DurationChips.swift / Components.swift
│   └── KeepAwakeApp/
│       ├── main.swift               # AppKit 入口（NSApplication + AppDelegate）
│       ├── AppDelegate.swift        # 组装、URL scheme（settings / hook）
│       ├── StatusItemController.swift
│       └── SettingsWindowController.swift
├── Tests/
│   ├── AppCoreTests/                # Swift Testing
│   ├── AgentHookKitTests/           # 规则表、租约聚合、安装器幂等/回滚、socket 编解码
│   └── KeepAwakeFeatureTests/
├── Scripts/
│   ├── bundle.sh                    # release 构建 + 组装 .app + 图标 + 签名
│   ├── run.sh                       # 构建并 open dist/KeepAwake.app
│   └── notarize.sh                  # 可选：Developer ID 签名 + 公证 + DMG
├── Artwork/AppIcon.png              # 1024 源图；iconset 由脚本生成
└── docs/DESIGN.md
```

> 目标名 `KeepAwakeApp`（可执行）与包名 `KeepAwake` 不同，避免与 `.app` 同名冲突；模块访问级别默认 `internal`，跨 target 需要 `public` 的仅限 `AppCore` 协议与模型。

---

## 5. 核心设计

### 5.1 领域模型与状态机

```swift
enum AwakeMode: String, Codable, Sendable, CaseIterable { case screenOn, systemOnly }

enum SessionEnd: Equatable, Sendable { case indefinite; case at(Date) }

enum StopReason: Equatable, Sendable {
    case manual, timerExpired, batteryLow(Int), failed(String)
    case agentIdle, suppressed, batteryPaused, retentionLimit(agent: String)
}

struct AwakeSession: Equatable, Sendable {
    var mode: AwakeMode
    var startedAt: Date
    var end: SessionEnd          // 绝对时间，避免计时器漂移
    // 不变式：end 必须是未来时间（由调用方裁剪）
}
```

`AwakeCoordinator`（`@MainActor @Observable`）持有 `manualSession: AwakeSession?` 与 `agentLeases: [AgentLease]`，是唯一能改状态的地方。`reconcile()` 取两者并集决定是否申请断言及模式（任一需求要 `screenOn` 则 `screenOn`），仅在目标变化时 acquire/release；agent 租约的事件映射与兜底见 AGENT-HOOKS.md §3.3–3.4。下表以手动会话为例：

| 事件 | 前置 | 动作 |
|---|---|---|
| `start(mode:end:)` | 空闲 | `driver.acquire` → 成功则进入 active；失败保持空闲并暴露错误文案 |
| `stop(reason:)` | active | `driver.release` → 清空 session → 若 `reason != .manual` 且开启通知则发通知 |
| `tick(now)` | active | 若 `.at(end)` 且 `now >= end` → `stop(.timerExpired)` |
| 电源变化 / 每次 tick | active | 电量保护开启 && 电池供电 && 百分比 ≤ 阈值 → `stop(.batteryLow)` |
| `setMode(_:)` | active | 先 acquire 新断言，成功后再 release 旧断言（失败则回滚旧模式），更新 session.mode |
| `setEnd(_:)` | active | 更新 session.end；`.at` 必须 > now |
| `willTerminate` | active | `driver.release`（系统也会在进程退出时兜底释放） |

- **倒计时**：不累加秒数，而是 `remaining = end - now`；用一个 1s `Timer`（`RunLoop.common` 模式）仅在有 `.at` 结束时运行；`NSWorkspace.willSleepNotification` / `didWakeNotification` 后重算即可。
- **会话不持久化**：应用退出/重启后回到空闲；下一次的默认模式与时长来自设置（`remember last choice` 可作 P2）。
- **断言不泄漏**：`IOPMAssertionDriver` 内部保存 `IOPMAssertionID`，重复 acquire 先 release；`deinit` 兜底 release。另有系统兜底：进程死亡断言自动失效。

### 5.2 协议（AppCore）

```swift
protocol AssertionDriving: AnyObject {          // 仅 MainActor 使用
    func acquire(mode: AwakeMode, reason: String) throws -> AssertionToken
    func release(_ token: AssertionToken)
}
struct AssertionToken: Equatable { let id: UInt32 }   // IOPMAssertionID

protocol PowerSourceReading: AnyObject {
    var snapshot: PowerSnapshot { get }         // .ac / .battery(percent: Int)
    var onChange: (() -> Void)? { get set }     // 由 IOPS 通知驱动，主线程回调
}
protocol Clock: AnyObject { var now: Date { get } }
protocol Notifying: AnyObject {
    func requestAuthorizationIfNeeded()
    func notify(title: String, body: String)
}
```

`PowerKit` 实现：`IOPMAssertionDriver`（`IOPMAssertionCreateWithName(..., kIOPMAssertionLevelOn, reason, &id)`，检查 `kIOReturnSuccess`）、`PowerSourceMonitor`（`IOPSCopyPowerSourcesInfo` + `IOPSCopyPowerSourcesList`，`kIOPSPowerSourceStateKey == kIOPSACPowerValue` 判 AC，`Current Capacity` 取百分比）、`SystemClock`。

### 5.3 设置存储
`SettingsStore` 包装 `UserDefaults`（suite 用 bundle id），键：`defaultMode`、`defaultDuration`、`batteryGuardEnabled`、`batteryGuardThreshold`、`notifyOnAutoStop`、`showCountdownInMenuBar`。枚举以 raw string 存储，非法值回退默认。登录启动状态**查询** `SMAppService.mainApp.status` 而不是存 UserDefaults。

---

## 6. 构建、打包与发布（无 Xcode）

### 6.1 Info.plist 关键键
| Key | 值 |
|---|---|
| `CFBundleIdentifier` | `com.<yourname>.keepawake`（占位，待定） |
| `CFBundleName` / `CFBundleDisplayName` | `KeepAwake` |
| `CFBundleExecutable` | `KeepAwakeApp` |
| `CFBundlePackageType` | `APPL` |
| `LSMinimumSystemVersion` | `14.0` |
| `LSUIElement` | `true` |
| `LSApplicationCategoryType` | `public.app-category.utilities` |
| `CFBundleIconFile` | `AppIcon` |
| `CFBundleURLTypes`（备选退路） | 注册 `keepawake` scheme，用于 socket 不可用时 `open "keepawake://hook?..."` |
| `CFBundleShortVersionString` / `CFBundleVersion` | 由 `bundle.sh` 从 `MARKETING_VERSION`/`BUILD_NUMBER` 注入，或写死在 plist 模板 |
| `NSHumanReadableCopyright` | — |

### 6.2 `bundle.sh` 流程
1. `swift build -c release`（本机 arm64；发布时可 `--arch arm64 --arch x86_64` 做通用二进制）。
2. 创建 `dist/KeepAwake.app/Contents/{MacOS,Resources}`；拷贝主可执行文件、**`keepawake` CLI**、`Info.plist`、`PkgInfo`（`APPL????`）、`.lproj`、`.icns`（可选 `ln -sf` 到 `~/.local/bin/keepawake`，但 hook 命令一律写绝对路径，不依赖 PATH）。
3. 图标：`Artwork/AppIcon.png` → `sips` 生成全尺寸 iconset → `iconutil -c icns`。
4. `codesign --force --deep --sign - --entitlements App/KeepAwake.entitlements dist/KeepAwake.app`（ad-hoc；`IDENTITY` 环境变量可覆盖为 Developer ID）。
5. 说明：入口是 AppKit 的 `main.swift`（`NSApplication.shared` + `AppDelegate`），只需放进 `Contents/MacOS` 并在 `.app` 里带 Info.plist 即可运行；**不要**依赖 SwiftPM 资源 bundle（本地化用 `.lproj` 目录直接拷进 `Contents/Resources`，避免 `Bundle.module` 的路径问题）。测试用 `Scripts/test.sh`（CLT 的 Swift Testing 框架不在默认搜索路径，需要额外 `-F`/`-rpath`，脚本已处理）。
6. 首次运行 `xattr -dr com.apple.quarantine` 无需处理（本地构建无隔离属性）；登录项请从 `/Applications` 运行（`SMAppService` 注册的是当前 app 路径）。

### 6.3 发布（M3，可选）
`notarize.sh`：Developer ID Application 签名（`--options runtime`）→ `ditto -c -k --keepParent` 打 zip → `xcrun notarytool submit --wait` → `xcrun stapler staple` → 生成 DMG。需 Apple Developer 账号。

---

## 7. 测试与验证

**单元测试（Swift Testing）**
- `AwakeSession`/Controller：开始/停止/定时到期/无限期、模式切换（先增后减、失败回滚）、设置新结束时间、电量阈值恰好在 `<=` 触发、AC 下不触发、通知只在自动停止时发；用 Fake `Clock`、Fake `AssertionDriving`（断言 acquire/release 成对）、Fake `PowerSourceReading`。
- 菜单栏倒计时格式：`59:12`、`1:12:40`、`≥ 24h` 的显示规则。
- `SettingsStore` 默认值与非法值回退。

**手工验证矩阵（真机）**
| 场景 | 预期 |
|---|---|
| 系统设置里把「显示器关闭」设为 1 分钟，开启 screenOn，等 2 分钟 | 屏幕不灭；`pmset -g assertions` 能看到 `PreventUserIdleDisplaySleep` reason 含 KeepAwake |
| systemOnly 模式，同上 | 屏幕正常熄灭，`PreventUserIdleSystemSleep` 存在 |
| 15m 定时 | 菜单栏倒计时递减，到点自动停止并通知 |
| 电池保护阈值 20%，用电池跑到低于阈值 | 自动停止 + 通知 |
| 激活中退出 App | `pmset -g assertions` 中断言消失 |
| 合盖（电池）/ 合盖（接电源+外接屏）/ 手动睡眠 | 记录实际行为并与「已知限制」一致 |
| 接/拔电源 | 底部状态行实时更新 |
| 登录启动勾选，重启/注销再登录 | App 自动启动为菜单栏图标 |
| Codex 工作中 / Stop / 退出 / `kill -9` | 断言随 `UserPromptSubmit` 出现；`Stop`/`SessionEnd` 后 1s 内消失；`kill -9` 后 ≤5s 消失（LivenessProbe）；详见 AGENT-HOOKS.md §5 完整矩阵 |
| pi `agent_start` / `agent_settled`；长工具调用超过 TTL | 保持不中断，settled 后释放 |
| 两个 Codex 会话并行；已有 rex `SessionStart` hook | 最后一个会话结束才释放；rex hook 保留且可用；重复安装无重复条目；卸载干净 |
| App 未运行时触发 hook | hook < 300ms 返回、exit 0、agent 不受影响；begin 事件可 `open -g` 拉起 App |

---

## 8. 里程碑

| 阶段 | 内容 | 估算 |
|---|---|---|
| **M0 骨架** ✅ | `Package.swift`、`bundle.sh`、AppKit 入口 + StatusItem + Popover，菜单栏出现并退出 | 完成 |
| **M1 核心闭环** ✅ | `AppCore` + `IOPMAssertionDriver` + `AwakeCoordinator` + Popover 控件 + 倒计时 + 单测 | 完成 |
| **M1.5 Agent 集成** ✅ | Codex + pi 安装器、`AgentLeaseServer`、pid 祖先探测 + 存活探测 + TTL、设置页「AI Agent」、Popover 状态行；Codex/pi hooks 已在本机安装 | 完成 |
| **M2 体验完善** ✅ | 设置窗口、登录启动、电量保护（含 `pausedUntilPowerRestored`）、通知、中英文本地化、App 图标；OpenCode v2 单文件插件已实现并真机验证 | 完成 |
| **M3 发布** ◐ | 已完成：`bundle.sh`、ad-hoc 签名、`Scripts/run.sh`、README；未做：通用二进制（`UNIVERSAL=1` 已支持）、公证/DMG（需 Developer ID）、Claude Code 真机验证 | 部分完成 |

每个里程碑结束都可运行 `Scripts/run.sh` 看到实物；`Scripts/test.sh` 跑全部单测。

---

## 9. 已知限制（需在 README / 设置「关于」中说明）

1. **只防「空闲睡眠」**：合盖睡眠（尤其电池）、手动「睡眠」、低电量强制睡眠、热保护睡眠、Dark Wake 场景均不受控。
2. `PreventSystemSleep` 已废弃不可用 → 不提供「强防睡眠」模式；接电源时的可靠性由系统电源管理决定。
3. 断言不会点亮已熄灭的屏幕；「屏幕常亮」模式下若系统单独设置了更短的「屏幕保护程序」启动时间，屏保仍可能启动（空闲锁屏通常不会触发）——按实测定，必要时 P1 再处理。
4. 当前未启用 App Sandbox（无 entitlements）；如未来上架 App Store 需重新评估本地 socket 的 network entitlement 或改用 URL scheme 传输。
5. ad-hoc 签名下 `SMAppService` / 通知可能在个别系统上表现受限，失败时 UI 静默降级并给出说明；正式分发需 Developer ID 签名 + 公证。
6. 多用户快速切换、MDM 电源策略不受本 App 控制。
7. AI Agent 集成依赖各 Agent 的 hook/extension 机制，升级后可能变更（安装器需适配）；Codex 新 hook 必须由用户在 TUI 中 Trust，安装器不伪造 `trusted_hash`；OpenCode 插件依赖 server 事件名（v2.6.7 实测；OpenCode 升级若改名需适配），且 App/OpenCode 更新后建议 `opencode reload`；Claude Code 适配器未在本机验证；daemon/远程会话拿不到本地 pid 时兜底退化为空闲 TTL（默认 30 分钟）。

---

## 10. 实现时采用的默认决策（原待确认项，已按默认方案落地）

1. App 名称 `KeepAwake`，Bundle ID `com.suke.keepawake`（可改，见 `App/Info.plist` 与 `AppInfo.bundleIdentifier`）。
2. 最低系统 macOS 14（使用 `@Observable`）。
3. 分发方式：本地 `dist/KeepAwake.app` + ad-hoc 签名；`UNIVERSAL=1` / `CODE_SIGN_IDENTITY` 环境变量已为后续公证/DMG 预留。
4. 保留「屏幕常亮 / 仅后台运行」两种模式。
5. Popover：空闲时点时长 chip 立即开始；激活中改时长重置倒计时；改模式立即生效。
6. AI Agent：默认模式屏幕常亮、总开关开、TTL 30 分钟、硬上限 12h、`SessionStart` 默认不保持（有设置项可开）、安装入口 = 设置页按钮 + `keepawake hooks` CLI。详见 AGENT-HOOKS.md §8。

**仍待确认/可继续做的事**：Claude Code 真机验证；首次在 Codex TUI 中 Trust 新 hooks；如需正式分发再做 Developer ID 签名 + 公证 + DMG。
