# Agent Helper

原生 macOS 菜单栏小工具集合：**Agent Helper** 是宿主外壳，**Keep Awake** 是其中一个工具（手动/定时保持唤醒，或在 AI Agent 工作时自动保持唤醒），另内置 **Human Help**（通过 MCP `ask_human` 让 AI Agent 请人类点击/验证，并在目标位置显示引导悬浮窗）和 **Agent Integrations** 工具管理各 AI Agent 的 hooks。Swift 6 + SwiftUI + AppKit，无第三方依赖，无 Xcode 也可构建（仅需 Command Line Tools）。

- 产品设计文档：[docs/DESIGN.md](./docs/DESIGN.md)
- AI Agent Hook 调研与设计：[docs/AGENT-HOOKS.md](./docs/AGENT-HOOKS.md)

## 多工具架构

```
菜单栏图标 ── 左键 Popover（App 头部 + 工具切换 + 当前工具面板）
          ── 右键菜单（打开主窗口 / 隐藏图标 / 设置… / 退出）
主窗口（侧边栏：工具列表 + 状态圆点 | 右侧：当前工具详情）
设置窗口（侧边栏：通用 / 各工具设置 / 关于）
```

- **ToolKit 外壳协议**：`HelperTool`（id、名称、SF Symbol、简介、`ToolStatusSummary`、`menuBarTitle`、`popoverSize`、三个视图工厂 `makePopoverPanel/makeMainView/makeSettingsView`、`start/stop`）；`ToolRegistry` 按顺序持有工具；`ToolSelection`（`@Observable`）让 Popover、主窗口侧边栏与 `agenthelper://tool?id=…` 共享当前选中工具。
- **当前内置工具**：
  - `keep-awake`（Keep Awake）：状态卡/模式/时长/倒计时、电量保护、通知、AI Agent 自动保持（租约列表）；消费 `--tool keep-awake` 的 hook 事件。
  - `human`（Human Help）：接收 `op: human`（agent 通过 MCP `ask_human` 或 CLI `agenthelper human ask` 请求），在目标屏幕位置显示引导悬浮卡片与高亮圈，等待人类点击「完成/取消」，并把结果（含可选备注）返回给 Agent；主窗口显示当前请求与历史。
  - `agents`（Agent Integrations）：检测本机 Codex CLI / pi / OpenCode / Claude Code，安装/卸载/重装 hooks，展示 Hook 通道（socket/CLI 路径、监听状态）。
- **Hook 路由**：`IntegrationKit` 只管 socket；`IPCRequest.tool` 指定目标工具，`AgentIntegrationService.registerHandler(toolID:handler:)` 把 `event` / `human` 请求分发给实现 `AgentHookHandling` 的工具（未指定 tool 的旧事件默认走 `keep-awake`，`op == human` 默认走 `human`）。
- **新增工具** = 新建模块实现 `HelperTool`（需要 hook 事件再实现 `AgentHookHandling`）→ 在 `Sources/AgentHelperApp/AppEnvironment.swift` 里构造并加入 `ToolRegistry` + 注册 handler。外壳（Popover 切换、主窗口侧边栏、设置侧边栏、菜单栏状态）自动生效，无需改动 shell 代码。
- **应用级服务**：`AppCore`（Keep Awake 领域模型、Human Help 请求/状态模型、`AwakeCoordinator`、设置存储、L10n、`AppInfo`）、`PowerKit`（IOKit 断言/电源/通知/登录项）、`AgentHookKit`（IPC、CLI 协议、进程探测、hook 安装器、`HumanHelpClient`、MCP `ask_human` 协议处理与 pi 注册器）、`IntegrationKit`（UNIX socket 服务与路由）、`KeepAwakeFeature`、`HumanFeature`、`AgentsFeature`、`AgentHelperApp`（外壳 UI + 组合根）。

## 功能

- 菜单栏常驻（无 Dock 图标）：左键 Popover（带工具切换），右键菜单；可在设置/右键菜单/主窗口里**隐藏菜单栏图标**（App 继续后台运行，用 `agenthelper settings` 或 `agenthelper://settings` 恢复）
- **主窗口**：双击 App 图标（Dock/Finder/Launchpad）或 `agenthelper main` 打开 — 左侧工具列表（工具名 + 运行状态 + 活跃圆点），右侧工具详情
- **状态悬浮窗**：桌面常驻的 **圆形 48pt 图标**（与 Dock 应用图标等大，无文字）装在 **Dock 风格的磨砂玻璃外容器**里（圆角 20pt、内边距 8pt、顶部高光+描边+阴影；2 个瓦片时整体 118×64pt）——AI Agent 工作时每个 Agent 一个圆形瓦片（pi 显示 π、Codex `</>`、OpenCode `{}`、Claude `✳`，右下角绿点=工作中），手动保持唤醒显示杯子瓦片+绿点，空闲显示 Agent Helper 图标+灰点，电量/会话暂停显示橙点；多瓦片横向排列。支持吸附屏幕左/右侧、停靠 Dock 左右空白处、自由拖动并自动吸附；点击瓦片打开主窗口。设置 → 状态悬浮窗、菜单栏右键复选、`agenthelper floating …` 控制显隐与位置
- **单实例**：重复启动不会出现第二个实例/第二个菜单栏图标，会唤起已有实例的主窗口；登录项启动、URL 启动与 hook 自动拉起（`--background`）不会弹出主窗口
- **设置窗口**：侧边栏布局 — 通用（登录启动、隐藏菜单栏图标）/ 状态悬浮窗（显隐、位置）/ 保持唤醒 / Agent 集成 / 关于
- **Keep Awake**：屏幕常亮 / 仅后台运行两种模式；无限 / 15m / 30m / 1h / 2h / 自定义时长；倒计时显示在菜单栏；电量保护（默认 20%，接电/回血自动恢复）；自动停止通知
- **Human Help（人工协助 · MCP）**：AI Agent 在需要人点击测试/确认时调用 MCP 工具 `ask_human`（或 CLI `agenthelper human ask`），传入具体指令、可选步骤列表和屏幕坐标；App 在目标位置旁弹出不抢焦点的悬浮引导卡片（标题、来自哪个 Agent、指令、编号步骤、可选备注输入框、完成/取消按钮），同时在目标点/区域画出脉冲高亮圈；等待人类确认后把 `completed / cancelled / timedOut` 与备注返回给 Agent；多个请求排队，主窗口可查看当前请求与历史
- **Agent 集成**：Codex CLI / pi / OpenCode v2 已真机验证（Claude Code 适配器已写、本机未安装）；AI Agent 工作时自动保持唤醒，结束/崩溃/等待输入自动释放
- 中英文（跟随系统）；配置从 KeepAwake ≤ 1.x（`com.suke.keepawake`）自动迁移

## 构建 / 运行 / 测试

```bash
# 跑全部单元测试（117 项，Swift Testing）
./Scripts/test.sh

# 生成 App 图标（仅需在更换图标时运行）
swift Scripts/make-icon.swift

# 构建 dist/AgentHelper.app（release，ad-hoc 签名；同时清理旧的 dist/KeepAwake.app）
./Scripts/bundle.sh

# 构建并启动
./Scripts/run.sh
```

可选环境变量：`MARKETING_VERSION`、`BUILD_NUMBER`、`UNIVERSAL=1`（arm64+x86_64）、`CODE_SIGN_IDENTITY="Developer ID Application: ..."`（加 hardened runtime）。

说明：本机仅安装 Command Line Tools，没有 Xcode。`Scripts/test.sh` 会为 Swift Testing 框架补上 `-F` 与 `-rpath`；打包不依赖 `.xcodeproj`/`actool`。

## AI Agent 集成

### 安装

```bash
CLI="$(pwd)/dist/AgentHelper.app/Contents/MacOS/agenthelper"
"$CLI" hooks install --all        # 安装检测到的所有 agent（keep-awake 工具的事件订阅）
"$CLI" hooks status               # 查看状态（加 --json 供脚本使用）
"$CLI" hooks uninstall --all      # 卸载
```

也可以在「设置 → Agent 集成」或主窗口侧边栏的「Agent 集成」工具里安装/卸载/重装。Hook 里写的是 CLI 的绝对路径；**移动 App 后请点一次「重新安装」**（或重跑上面的命令）——集成页会检测到旧路径并提示重新安装。安装器会自动清理 KeepAwake ≤ 1.x 的旧命令/旧扩展文件（`keepawake.ts`），并保留其它已有 hook（如 rex 的 `SessionStart`）。

| Agent | 方式 | 文件 | 生效 |
|---|---|---|---|
| **Codex CLI** | 合并 hooks（`UserPromptSubmit` / `PreToolUse` / `PostToolUse` / `Stop` / `SessionEnd` / `Interrupt`），命令为 `… agenthelper hook --tool keep-awake --agent codex --event <Event>` | `~/.codex/hooks.json` | **下次启动 Codex 如提示 `Hooks need review`，选择 Trust**（安装器不伪造 `trusted_hash`） |
| **pi** | TypeScript extension（`agent_start` → 保持，`agent_settled` / `session_shutdown` → 释放，`tool_execution_start/end` → 刷新，传 `process.pid`） | `~/.pi/agent/extensions/agenthelper.ts` | `/reload` 或重启 pi |
| **OpenCode v2** | 单文件 server 插件：订阅事件总线 `session.execution.started/succeeded/failed/interrupted`、`session.step.started`、`session.tool.called`、`session.retry.scheduled`；按 `event.id` 去重 | `~/.config/opencode/plugins/agenthelper.ts` | `opencode reload` 或重启 OpenCode |
| **Claude Code** | 合并 `~/.claude/settings.json` 的 `hooks` | `~/.claude/settings.json` | 适配器已写并单测；本机未安装，未真机验证 |

### 工作方式

```
Agent hook ──stdin JSON──▶ agenthelper CLI ──UNIX socket──▶ AgentHelperApp
                                                             ├─ AgentIntegrationService（按 --tool 路由）
                                                             │    └─ keep-awake → KeepAwakeTool（AgentHookHandling）
                                                             │         └─ AgentLeaseStore（agent:session 计数）
                                                             │         └─ 进程祖先探测+pid 存活 / TTL(30m) / 硬上限(12h)
                                                             │         └─ AwakeCoordinator（手动 ∪ 租约 → 1 个断言）
                                                             └─ agents ↔ AgentIntegrationsController（安装/状态）
```

- **+ 会话**：多个 Codex 窗口 / 多 Agent 并行时各自持有租约，最后一个结束才释放。
- **兜底**（不假设 hook 成对）：`kill -9`/崩溃后每秒检查 pid + start time，≤ 2s 释放；拿不到 pid（daemon/远程会话）时用空闲 TTL（默认 30 分钟）；pid 存活但长时间无事件按 `max(2×TTL, 10 分钟)` 宽松上限；总时长超过 12h 强制释放并通知。
- **快捷控制**：Popover / 主窗口里手动关闭会暂停到下一个 agent `begin` 事件；电量保护同样作用于 agent 租约。
- **不阻塞 agent**：CLI 300ms 超时、永远 `exit 0`、不写 stdout；App 未运行时 `begin` 类事件会尝试 `open -g … --args --background` 限频拉起 App 后重试；失败即丢弃。
- **事件→动作映射**放在 App 的 `AgentHookKit.AgentEventRules` 里按 agent 定义（`begin` / `refresh` / `end` / `ignore`），改规则不用改用户配置。
- **URL scheme**（注册 `agenthelper://` 与旧 `keepawake://`）：`agenthelper://hook?tool=keep-awake&agent=codex&event=…&session=…` 备选传输；`agenthelper://main`、`agenthelper://settings`、`agenthelper://icon?show=1|0`、`agenthelper://tool?id=agents`。

### 人类协助（Human Help / MCP）

AI Agent 需要人帮忙点击、验证或测试界面时使用 MCP 工具 **`ask_human`**（`agenthelper mcp` 是一个本地 stdio MCP server）：

```json
{
  "name": "ask_human",
  "arguments": {
    "title": "Click test",
    "message": "请点击设置窗口里的「继续」按钮，确认是否弹出成功提示。",
    "steps": ["打开设置窗口", "点击「继续」", "告诉我是否出现提示"],
    "x": 640, "y": 360, "width": 120, "height": 44,
    "timeout_seconds": 900
  }
}
```

- `x` / `y`（可选 `width` / `height`）是**主显示器、左上角原点、单位屏幕点**的坐标；Retina 截图像素坐标请除以 2。只传 `x`/`y` 显示点高亮圈，同时传宽高则高亮目标区域。不传坐标时卡片居中显示。
- Agent Helper 在目标旁边显示悬浮引导卡片 + 目标高亮圈；人类可填写可选备注后点「完成」或「取消」。返回 JSON：`{"status":"completed|cancelled|timedOut","request_id":"…","human_note":"…"}`。默认超时 15 分钟（`timeout_seconds` 范围 3–7200）。
- 多个请求会排队；App 未运行时 CLI/ MCP server 会以 `--background` 拉起 App。主窗口的「人工协助」工具展示当前请求与最近历史。
- **为 pi 安装**（写入 `~/.pi/agent/mcp.json`，`exposure: direct`、`timeout: 1800`）：

```bash
CLI="$(pwd)/dist/AgentHelper.app/Contents/MacOS/agenthelper"
"$CLI" mcp install --agent pi   # 然后在 pi 里 /reload 或重启
"$CLI" mcp status               # 查看配置状态（--json 供脚本使用）
"$CLI" mcp uninstall --agent pi
```

- 其他 Agent 可手动注册 stdio MCP server `agenthelper mcp`：
  - **Claude Code**：`claude mcp add --scope user agenthelper /path/to/agenthelper mcp`，或 `~/.claude.json` 的 `mcpServers` 加 `{"type":"stdio","command":"…/agenthelper","args":["mcp"]}`。
  - **Codex CLI**：`~/.codex/config.toml` 加 `[mcp_servers.agenthelper]`，`command = "…/agenthelper"`、`args = ["mcp"]`。
  - **OpenCode**：`opencode.json` 的 `mcp` 加 `"agenthelper": {"type":"local","command":["…/agenthelper","mcp"],"enabled":true}`。
- 也可以直接用 CLI 请求（阻塞直到人类回应，stdout 输出 JSON）：

```bash
agenthelper human ask --title "Click test" --message "请点击蓝色按钮" \
  --steps "看工具栏;点击蓝色按钮" --x 600 --y 300 --width 120 --height 40 --timeout 600
agenthelper human status --id <id>
agenthelper human cancel --id <id>
```

### CLI 参考

```
agenthelper hook [--tool <id>] --agent <codex|pi|claude-code|opencode> --event <Event> [--pid N] [--session ID]
agenthelper hooks status [--json]
agenthelper hooks install   --agent <name> | --all
agenthelper hooks uninstall --agent <name> | --all
agenthelper ping
agenthelper main                          # 打开主窗口（已运行则唤起已有实例）
agenthelper settings                      # 打开设置窗口（隐藏图标后的恢复入口）
agenthelper menubar show|hide|status      # 显示/隐藏菜单栏图标，或查询状态
agenthelper floating show|hide|status     # 显示/隐藏状态悬浮窗，或查询状态
agenthelper floating position <left|right|dockLeft|dockRight|free>
agenthelper human ask --message <text> [--title <text>] [--steps "a;b"]
                       [--x <pt> --y <pt> [--width <pt> --height <pt>]] [--timeout <seconds>]
agenthelper human status --id <id> | cancel --id <id>
agenthelper mcp                           # 运行 ask_human MCP stdio server
agenthelper mcp status [--json]
agenthelper mcp install   --agent pi | --all
agenthelper mcp uninstall --agent pi | --all
agenthelper doctor
agenthelper version
```

调试：`KEEPAWAKE_DEBUG=1` 时 hook 事件会追加写入 `~/Library/Logs/AgentHelper-hook.log`；用 `pmset -g assertions | grep "Agent Helper"` 查看断言；`agenthelper doctor` 检查 socket 与集成状态。

## 文件位置

| 内容 | 路径 |
|---|---|
| 构建产物 | `dist/AgentHelper.app`（`AgentHelperApp` 主程序 + 同 bundle 的 `agenthelper` CLI） |
| Socket | `~/Library/Application Support/AgentHelper/ipc.sock`（目录 0700、socket 0600；可用 `KEEPAWAKE_SOCKET` 覆盖） |
| 设置 | `UserDefaults`（`defaults read com.suke.agenthelper`，键前缀 `ka.`；首次启动从 `com.suke.keepawake` 迁移） |
| hook 调试日志（可选） | `~/Library/Logs/AgentHelper-hook.log` |
| pi MCP 配置（`mcp install --agent pi`） | `~/.pi/agent/mcp.json` |
| Codex hook 备份 | `~/.codex/hooks.json.keepawake-backup` |

## 项目结构

```
Sources/
├── AppCore/            领域层：AppInfo、L10n、Keep Awake 模型/AwakeCoordinator/AgentLeaseStore、HumanHelp 模型、SettingsStore、FloatingWidget 布局、协议
├── ToolKit/            外壳协议：HelperTool、ToolRegistry、ToolSelection、ToolStatusSummary
├── PowerKit/           IOPMAssertionDriver、PowerSourceMonitor、LaunchAtLoginService、NotificationService
├── AgentHookKit/       IPC/NDJSON、SocketPath、HookClient、AppLauncher、HumanHelpClient、MCP 协议处理与配置安装器、
│                       ProcessProbe、CLIPaths、AgentHookHandling、Hook 安装器
├── IntegrationKit/     AgentLeaseServer（UNIX socket）、AgentIntegrationService（ping/show/按 tool 路由）
├── KeepAwakeFeature/   KeepAwakeTool、AwakeController、AwakePanelView、KeepAwakeMainView、KeepAwakeSettingsView
├── HumanFeature/       HumanHelpTool、HumanHelpController、HumanHelpWindowController、HumanHelpViews、HumanHelpLayout
├── AgentsFeature/      AgentsTool、AgentIntegrationsController、AgentsPopoverView、AgentsMainView
├── AgentHelperCLI/     可执行目标 agenthelper（main.swift、CLI.swift、MCPServer.swift）
└── AgentHelperApp/     AppKit 入口、AppDelegate、AppEnvironment（组合根）、ShellController、ShellViews、
                        StatusItemController、FloatingStatusController、MainWindowController、
                        SettingsWindowController、WindowPlacement
Tests/                  AppCoreTests / AgentHookKitTests / IntegrationKitTests / KeepAwakeFeatureTests / HumanFeatureTests
App/                    Info.plist、zh-Hans.lproj/Localizable.strings
Scripts/                bundle.sh、run.sh、test.sh、make-icon.swift
Artwork/                AppIcon.png（1024 源图）
docs/                   DESIGN.md、AGENT-HOOKS.md
```

## 已知限制

- Keep Awake 只防「空闲睡眠」：合盖睡眠（尤其电池）、手动「睡眠」、低电量/热保护强制睡眠、Dark Wake 场景不受控；`PreventSystemSleep` 已被 Apple 废弃，不提供「强防睡眠」模式；若系统单独设置了更短的屏保启动时间，屏保仍可能启动。
- 断言不会点亮已熄灭的屏幕（开始时调用 `IOPMAssertionDeclareUserActivity` 尝试唤醒）。
- 当前未启用 App Sandbox（App 与 CLI 共享 socket 路径）；上架 App Store 需再评估。
- Codex 新 hook 需用户在 TUI 中 Trust；Claude Code 适配器未真机验证；OpenCode 插件依赖 v2.6.7 的 server 事件名（升级 OpenCode 后如事件改名需适配）；通知在 ad-hoc 签名下若未授权会静默丢弃。
- 登录项启动不弹主窗口依赖 `keyAELaunchedAsLogInItem` Apple Event 标志（标准机制，但未做真实注销登录测试）。
- 隐藏菜单栏图标后没有托盘入口：恢复请用 `agenthelper menubar show`、`open agenthelper://settings` 或运行 `agenthelper settings`。
- 状态悬浮窗显示在主屏幕；多显示器/跨屏拖动未独立处理。Dock 图标区域没有免权限的公开 API，Dock 左右位置采用 48pt 图标瓦片横向排列（1–3 个瓦片可适配 1280pt 屏约 190pt 的空白区；4 个以上同时活跃时可能贴近 Dock 图标）。· 各 Agent 的瓦片 logo 为自绘的辨识图形/字形（pi=π、Codex=`</>`、OpenCode=`{}`、Claude=`*`），未内置官方素材。
- 未做通知点击跳转、全局热键、自动更新、公证/DMG。

## 开发约定

- 领域逻辑只改 `AppCore`，系统副作用走协议注入（单测全部用 Fake）。
- 新工具：实现 `HelperTool`（+ 可选 `AgentHookHandling`），在 `AppEnvironment` 注册到 `ToolRegistry`；`AgentHelperApp/ShellViews.swift` 里的 Popover/主窗口/设置界面会自动列出新工具。
- 修改 hook 事件映射只改 `AgentEventRules`，重新打包即可，无需用户重装 hook。
- 跑测试用 `./Scripts/test.sh`（不要直接 `swift test`，CLT 需要额外 framework 路径）。
