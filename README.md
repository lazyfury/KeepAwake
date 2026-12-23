# KeepAwake

原生 macOS 菜单栏小工具：一键/定时让 Mac 保持唤醒；AI Agent（Codex CLI、pi、OpenCode v2）工作时自动保持唤醒，结束/崩溃/等待输入时自动释放。Swift 6 + SwiftUI + AppKit，无第三方依赖，无 Xcode 也可构建（仅需 Command Line Tools）。

- 设计文档：[docs/DESIGN.md](./docs/DESIGN.md)
- AI Agent Hook 调研与设计：[docs/AGENT-HOOKS.md](./docs/AGENT-HOOKS.md)

## 功能

- 菜单栏常驻（无 Dock 图标）：左键 Popover，右键菜单；可在设置/右键菜单/主窗口里**隐藏菜单栏图标**（App 继续后台运行，用 `keepawake settings` 或 `keepawake://settings` 恢复）
- **主窗口**：双击 App 图标（Dock/Finder/Launchpad）或 `keepawake main` 打开 — 运行状态与快捷开关（模式/时长/倒计时）、AI Agent 活跃租约列表与集成状态、「打开设置…」、隐藏菜单栏图标、退出、工作原理与限制说明
- **单实例**：重复启动不会出现第二个实例/第二个菜单栏图标，会唤起已有实例的主窗口；登录项启动、URL 启动与 hook 自动拉起（`--background`）不会弹出主窗口
- 两种模式：**屏幕常亮**（`PreventUserIdleDisplaySleep`，同时阻止系统空闲睡眠）/ **仅后台运行**（`PreventUserIdleSystemSleep`，允许息屏）
- 时长：无限 / 15m / 30m / 1h / 2h / 自定义（1–1440 分钟）；倒计时显示在菜单栏，绝对时间计算不漂移
- 电量保护：电池 ≤ 阈值（默认 20%）时自动暂停，接电/回血后自动恢复；自动停止时发系统通知
- 登录时启动（`SMAppService`）
- 中英文（跟随系统）；浅色/深色自适应
- **AI Agent 自动保持唤醒**：Codex CLI / pi / OpenCode v2（Claude Code 适配器已写、未真机验证），详见下文
- 架构预留 `AppFeature` / `FeatureRegistry`，后续可加其他菜单栏功能（本期只有 Keep Awake）

## 构建 / 运行 / 测试

```bash
# 跑全部单元测试（79 项，Swift Testing）
./Scripts/test.sh

# 生成 App 图标（仅需在更换图标时运行）
swift Scripts/make-icon.swift

# 构建 dist/KeepAwake.app（release，ad-hoc 签名）
./Scripts/bundle.sh

# 构建并启动
./Scripts/run.sh
```

可选环境变量：`MARKETING_VERSION`、`BUILD_NUMBER`、`UNIVERSAL=1`（arm64+x86_64）、`CODE_SIGN_IDENTITY="Developer ID Application: ..."`（加 hardened runtime）。

说明：本机仅安装 Command Line Tools，没有 Xcode。`Scripts/test.sh` 会为 Swift Testing 框架补上 `-F` 与 `-rpath`；打包不依赖 `.xcodeproj`/`actool`。

## AI Agent 集成

### 安装（本机已执行）

```bash
CLI="$(pwd)/dist/KeepAwake.app/Contents/MacOS/keepawake"
"$CLI" hooks install --all        # 安装检测到的所有 agent
"$CLI" hooks status               # 查看状态（加 --json 供脚本使用）
"$CLI" hooks uninstall --all      # 卸载
```

也可以在 App 的「设置 → AI Agent」逐项安装/卸载/重装。插件里写的是 CLI 的绝对路径；**移动 App 后请点一次「重新安装」**（或重跑上面的命令）——设置页会检测到 hook 指向旧路径并提示重新安装。

| Agent | 方式 | 文件 | 生效 |
|---|---|---|---|
| **Codex CLI** | 合并 hooks（`UserPromptSubmit` / `PreToolUse` / `PostToolUse` / `Stop` / `SessionEnd` / `Interrupt`），保留已有 hook（如 rex 的 `SessionStart`），首次备份 `*.keepawake-backup` | `~/.codex/hooks.json` | **下次启动 Codex 如提示 `Hooks need review`，选择 Trust**（安装器不伪造 `trusted_hash`） |
| **pi** | TypeScript extension（`agent_start` → 保持，`agent_settled` / `session_shutdown` → 释放，`tool_execution_start/end` → 刷新，传 `process.pid`） | `~/.pi/agent/extensions/keepawake.ts` | `/reload` 或重启 pi |
| **Claude Code** | 合并 `~/.claude/settings.json` 的 `hooks`（同构事件集） | `~/.claude/settings.json` | 适配器已写并单测；本机未安装 Claude Code，未真机验证 |
| **OpenCode v2** | 单文件 server 插件自动发现：订阅事件总线 `session.execution.started/succeeded/failed/interrupted`（开始/结束）与 `session.step.started` / `session.tool.called` / `session.retry.scheduled`（刷新）；按 `event.id` 去重多 location 实例的重复投递；传 `--session <sessionID> --pid <server pid>` | `~/.config/opencode/plugins/keepawake.ts` | `opencode reload` 或重启 OpenCode（实测 `opencode reload` 即可加载） |

### 工作方式

```
Agent hook ──stdin JSON──▶ keepawake CLI ──UNIX socket──▶ KeepAwake.app
                                                          ├─ AgentLeaseStore（按 agent:session 计数）
                                                          ├─ 进程祖先探测 + pid 存活探测 / TTL(30m) / 硬上限(12h)
                                                          └─ AwakeCoordinator（手动会话 ∪ agent 租约 → 并集模式 → 1 个断言）
```

- **+ 会话**：多个 Codex 窗口 / Codex + pi 并行时各自持有租约，最后一个结束才释放。
- **兜底**（不假设 hook 成对）：`kill -9`/崩溃后每秒检查 pid + start time，≤ 2s 释放；拿不到 pid（daemon/远程会话）时用空闲 TTL（默认 30 分钟）；pid 存活但长时间无事件按 `max(2×TTL, 10 分钟)` 宽松上限；总时长超过 12h 强制释放并通知。
- **快捷控制**：Popover 里手动关闭会暂停到下一个 agent `begin` 事件（agent 再次收到提问时自动恢复）；电量保护同样作用于 agent 租约。
- **不阻塞 agent**：CLI 300ms 超时、永远 `exit 0`、不写 stdout；App 未运行时 `begin` 类事件会尝试 `open -g` 拉起 App 后重试；失败即丢弃。
- **事件→动作映射**放在 App 的 `AgentHookKit` 里按 agent 定义（`begin` / `refresh` / `end` / `ignore`），改规则不用改用户配置。
- **备选传输**：`keepawake://hook?agent=codex&event=UserPromptSubmit&session=...&pid=...`（由 `AppDelegate.application(_:open:)` 处理）；`keepawake://settings` 直接打开设置窗口。

### CLI 参考

```
keepawake hook --agent <codex|pi|claude-code|...> --event <Event> [--pid N] [--session ID]
keepawake hooks status [--json]
keepawake hooks install   --agent <name> | --all
keepawake hooks uninstall --agent <name> | --all
keepawake ping
keepawake main                            # 打开主窗口（已运行则唤起已有实例）
keepawake settings                        # 打开设置窗口（隐藏图标后的恢复入口）
keepawake menubar show|hide|status        # 显示/隐藏菜单栏图标，或查询状态
keepawake doctor
keepawake version
```

调试：`KEEPAWAKE_DEBUG=1` 时 hook 事件会追加写入 `~/Library/Logs/KeepAwake-hook.log`；用 `pmset -g assertions | grep KeepAwake` 查看断言；`keepawake doctor` 检查 socket 与集成状态。

## 文件位置

| 内容 | 路径 |
|---|---|
| 构建产物 | `dist/KeepAwake.app`（主程序 + 同 bundle 的 `keepawake` CLI） |
| Socket | `~/Library/Application Support/KeepAwake/ipc.sock`（目录 0700、socket 0600；可用 `KEEPAWAKE_SOCKET` 覆盖） |
| 设置 | `UserDefaults`（`defaults read com.suke.keepawake`，键前缀 `ka.`） |
| hook 调试日志（可选） | `~/Library/Logs/KeepAwake-hook.log` |
| Codex hook 备份 | `~/.codex/hooks.json.keepawake-backup` |

## 项目结构

```
Sources/
├── AppCore/           纯 Swift 领域层：AwakeMode/AwakeSession、AwakeCoordinator、AgentLeaseStore、SettingsStore、协议、L10n
├── PowerKit/          IOPMAssertionDriver、PowerSourceMonitor、LaunchAtLoginService、NotificationService
├── AgentHookKit/      事件规则表、IPC/NDJSON、SocketPath、HookClient、ProcessProbe、Hook 安装器（Codex/pi/OpenCode/Claude）、CLIPaths
├── IntegrationKit/    AgentLeaseServer（UNIX socket）、AgentIntegrationService
├── FeatureKit/        AppFeature 协议 + FeatureRegistry（未来功能扩展点）
├── KeepAwakeFeature/  AwakeController、AppEnvironment、AwakePanelView、SettingsView、KeepAwakeAppFeature
├── HookCLI/           可执行目标 keepawake
└── KeepAwakeApp/      AppKit 入口、StatusItemController、SettingsWindowController、AppDelegate
Tests/                 AppCoreTests / AgentHookKitTests / IntegrationKitTests（Swift Testing）
App/                   Info.plist、zh-Hans.lproj/Localizable.strings
Scripts/               bundle.sh、run.sh、test.sh、make-icon.swift
Artwork/               AppIcon.png（1024 源图）
docs/                  DESIGN.md、AGENT-HOOKS.md
```

## 已知限制

- 只防「空闲睡眠」：合盖睡眠（尤其电池）、手动「睡眠」、低电量/热保护强制睡眠、Dark Wake 场景不受控。
- `PreventSystemSleep` 已被 Apple 废弃，不提供「强防睡眠」模式。
- 断言不会点亮已熄灭的屏幕（开始时调用 `IOPMAssertionDeclareUserActivity` 尝试唤醒）。
- 若系统单独设置了更短的「屏幕保护程序」启动时间，屏保仍可能启动（空闲锁屏通常不会触发）。
- 当前未启用 App Sandbox（App 与 CLI 共享 socket 路径）；上架 App Store 需再评估。
- Codex 新 hook 需用户在 TUI 中 Trust；Claude Code 适配器未真机验证；OpenCode 插件依赖 v2.6.7 的 server 事件名（升级 OpenCode 后如事件改名需适配）；通知在 ad-hoc 签名下若未授权会静默丢弃。
- 隐藏菜单栏图标后没有托盘图标入口：恢复请用 `keepawake menubar show`、`open keepawake://settings` 或运行 `keepawake settings`。
- 未做通知点击跳转、全局热键、自动更新、公证/DMG。

## 开发约定（留给后续）

- 领域逻辑只改 `AppCore`，系统副作用走协议注入（单测全部用 Fake）。
- 新功能 = 新建 `XxxFeature` 模块 + `AppFeature` 实现 + 在 `AppDelegate` 的 `FeatureRegistry` 注册；`FeatureKit` 目前很薄，等第二个功能出现再升级 Popover 外壳为多面板切换。
- 修改 hook 事件映射只改 `AgentEventRules`，重新打包即可，无需用户重装 hook。
- 跑测试用 `./Scripts/test.sh`（不要直接 `swift test`，CLT 需要额外 framework 路径）。
