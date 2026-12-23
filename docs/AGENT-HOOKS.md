# AI Agent Hook 集成调研与设计

> 关联：[DESIGN.md](./DESIGN.md) · 状态：**已实现**（Agent Helper v2 多工具架构；Codex / pi / OpenCode v2 安装器与端到端链路已真机验证；Claude Code 适配器已写但本机未验证） · 目标：AI Agent 在干活时自动保持唤醒，干完/崩溃/等待输入时自动释放

---

## 1. 结论（TL;DR）

1. **可行，且不需要任何权限**。所有主流 CLI Agent 都提供"生命周期事件触发外部命令/插件"的扩展点；KeepAwake 只要在事件发生时被通知即可，不需要注入进程、不需要 root。
2. **架构**：各 Agent 的 hook → 一个极薄的 `keepawake hook` CLI → 本地 UNIX socket → App 内 `AgentLeaseServer` → 租约状态并入 `AwakeCoordinator` → 申请/释放 IOKit 断言。
3. **业务逻辑全部放在 App 里**：hook 只上报"哪个工具（`--tool`）、哪个 agent、什么事件、哪个会话、哪个 pid"，`AgentIntegrationService` 按 `tool` 把事件路由到注册的 `AgentHookHandling`（当前为 Keep Awake 工具），映射规则在 App 内的 `AgentEventRules` 中，升级规则不用改用户配置。
4. **不能假设 hook 成对出现**：必须有兜底——`pid` 存活探测（每秒 tick）+ 空闲 TTL（默认 30 分钟，pid 不可得时生效；pid 存活时按 max(2×TTL, 10 分钟) 的宽松上限）+ 全局硬上限（12h）。`pid` 由 CLI 沿进程祖先链按 agent 可执行名自动识别（Codex 命令不再依赖 `$PPID` 展开）。
5. **本机支持 Codex CLI 0.179.0、pi 1.11.0、OpenCode v2.6.7**（三者均已核实并真机验证）；Claude Code 未安装，按公开 hooks 规范预留同构适配。
6. **两个容易踩的坑**：
   - `SessionStart` / 会话常驻 ≠ 在干活：只在 `UserPromptSubmit` / `agent_start` 时开始保持，避免打开着 TUI 就永远不睡。
   - 新 hook 有信任机制：Codex 会要求用户在 TUI 里审阅并 "Trust" 后才会执行（`~/.codex/config.toml` 的 `[hooks.state]` 记录 `trusted_hash`）。安装器只负责写好配置，**不伪造信任哈希**，UI 提示用户去确认。

---

## 2. 调研结果

### 2.1 本机环境（已核实）

| Agent | 版本 | 安装位置 | 扩展机制 |
|---|---|---|---|
| Codex CLI | 0.179.0 | `/opt/homebrew/bin/codex`（npm 包装原生二进制） | `~/.codex/hooks.json`，`hooks` feature 已 stable |
| pi | 1.11.0 | `~/.pi/agent/bin/pi` | TypeScript extension：`~/.pi/agent/extensions/*.ts` |
| OpenCode | v2.6.7 | `/opt/homebrew/bin/opencode`（Bun 单文件）+ 后台 server | `~/.config/opencode/plugins/*.ts` 自动发现，`Plugin.define` + 事件总线 |
| Claude Code | 未安装（`~/.claude` 不存在） | — | 公开 hooks 规范，与 Codex 高度同构 |
| 已有先例 | rex | `~/.codex/hooks.json` 已有 `SessionStart` 钩子：`rex __internal session-start --agent codex` | 证明本机 Codex hooks 已在使用；安装器必须**合并**而不是覆盖 |

### 2.2 Codex CLI 0.179.0

- **配置位置**：`~/.codex/hooks.json`（格式见下）；受信状态存在 `~/.codex/config.toml` 的 `[hooks.state."<path>:<event>:<idx>:<idx>"] trusted_hash = "sha256:..."`。
- **事件名（hooks.json 里用 PascalCase）**：
  `SessionStart`、`SessionEnd`、`UserPromptSubmit`、`PreToolUse`、`PermissionRequest`、`PostToolUse`、`PreCompact`、`PostCompact`、`SubagentStart`、`SubagentStop`、`Stop`、`Interrupt`、`PreModelRequest`、`PostModelRequest`。
- **配置结构**（与现有文件一致）：
  ```json
  {
    "hooks": {
      "UserPromptSubmit": [
        { "hooks": [
          { "type": "command",
            "command": "/bin/sh -c '<绝对路径>/agenthelper hook --tool keep-awake --agent codex --event UserPromptSubmit'",
            "timeout": 3,
            "statusMessage": "KeepAwake" }
        ] }
      ]
    }
  }
  ```
  字段（从二进制 schema 提取）：`command` / `commandWindows`、`timeout`、`statusMessage`、`matcher`、`async`、`input`、`onFailure` 等；handler 类型有 command / prompt / agent / mcpTool。
- **stdin 输入**（从二进制字符串确认存在）：`session_id`、`transcript_path`、`cwd`、`hook_event_name`、`tool_name`、`tool_input` 等 JSON。`session_id` 用于区分并行会话。**PID 获取方式**：实现时发现 `$PPID` 在嵌套 `/bin/sh -c '...'` 下可能指向中间 shell 而非常驻 agent 进程，因此 hook 命令不再展开 `$PPID`；改为 CLI 从 `getppid()` 向上沿进程祖先链查找可执行名匹配 `codex` 的进程（最多 16 层）。找到则用其 `pid + pbi_start_tvsec/tvusec` 做存活探测；找不到则 `pid = nil`，该租约退回 TTL 兜底。pi 则由 extension 显式传入 `process.pid`。
- **信任**：新/变更的 hook 需要审阅（TUI 文案：`Hooks need review / Hooks can run outside the sandbox after you trust them / Trust all and continue / Continue without trusting (hooks won't run)`），可用 `--dangerously-bypass-hook-trust` 跳过（我们不用）。
- **环境变量**：插件场景提供 `PLUGIN_ROOT` / `CLAUDE_PLUGIN_ROOT`；命令行 hook 不需要。

### 2.3 pi 1.11.0

- **扩展位置**：`~/.pi/agent/extensions/keepawake.ts`（全局、自动发现；可用 `/reload` 热加载）。
- **相关事件**（`pi.on(event, handler)`）：
  - `agent_start`：一次 agent run 开始 → **开始保持**。
  - `agent_settled`：最终静止点，Pi 不会再自动继续（含重试/压缩/队列消息都处理完）→ **释放**。
  - `session_shutdown`：会话关闭 → **兜底释放**。
  - ⚠️ `agent_end` **不是**终点（后面可能自动重试、自动压缩重试、继续排队消息），不要用它释放。
  - 可选刷新：`tool_execution_start/end`、`turn_start`。
- **实现约束**：extension 是普通 TypeScript（Bun 运行时），可用 `node:child_process`；文档要求"不要在 factory 里起后台资源"，且要幂等关闭。示例：
  ```ts
  import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
  import { execFile } from "node:child_process";

  const cli = "/Applications/AgentHelper.app/Contents/MacOS/agenthelper";
  const send = (event: string) => execFile(cli, ["hook", "--tool", "keep-awake", "--agent", "pi", "--event", event, "--pid", String(process.pid)], () => {});

  export default function (pi: ExtensionAPI) {
    pi.on("agent_start", () => { send("agent_start"); });
    pi.on("agent_settled", () => { send("agent_settled"); });
    pi.on("session_shutdown", () => { send("session_shutdown"); });
  }
  ```

### 2.4 OpenCode v2.6.7（已核实并实现）

- v2 是重写版：后台 server + `opencode reload` + 插件目录自动发现 + 事件总线。官方文档：`https://opencode.ai/docs/plugins/`、`/docs/build/plugins`、`/docs/build/plugins/server`。
- **插件形态（实测）**：单文件 `~/.config/opencode/plugins/agenthelper.ts` 会被自动发现并加载（无需改 `opencode.jsonc`、无需 `opencode plugin add`）；`opencode reload` 后生效（日志 `msg="loading plugin" id=…/keepawake.ts`）。
  ```ts
  import { Plugin } from "@opencode/plugin";
  import { execFile } from "node:child_process";
  export default Plugin.define({
    id: "keepawake",
    setup(ctx) {
      const controller = new AbortController();
      void (async () => {
        for await (const event of ctx.event.subscribe({ types: [...], signal: controller.signal })) { /* … */ }
      })();
      return () => controller.abort();
    },
  });
  ```
- **事件名（实测修正）**：`session.status` / `session.idle` 虽然在 schema 中，但 `opencode run`（含后台 server）**不会在 server 事件总线上发出**（探测期间 0 条）。实际可用的是：
  - 开始：`session.execution.started`（`data.sessionID`）
  - 结束：`session.execution.succeeded` / `.failed` / `.interrupted`（后者带 `reason: user|shutdown|superseded|inactivity`）
  - 刷新：`session.step.started`、`session.tool.called`、`session.retry.scheduled`（还有 `session.tool.success/failed`、`step.ended/failed` 等可选用）
- **多实例重复投递**：OpenCode 按 location 加载同一插件文件（实测一个 server 进程内对 3 个 location 各 `setup` 一次），同一事件会被每个实例的订阅各收到一次。插件用**模块级 `Set` 按 `event.id` 去重**（同一 Bun 进程共享模块），只上报一次；即使不去重，`begin/refresh/end` 对同一 `opencode:<sessionID>` 也是幂等的。
- **PID / 会话**：插件显式传 `--session <data.sessionID> --pid <process.pid>`（server 进程 PID，用于崩溃存活探测）。
- **端到端验证**：`opencode run --auto "… sleep 25 …"` 期间 Popover 显示「保持唤醒中 / OpenCode 正在工作」，命令结束后自动回到「未保持唤醒」；日志无插件错误。
- 旧版 v1 插件 API（`tool.execute.before` 等）在 v2 中已不存在，不要照抄旧文档。

### 2.5 Claude Code（未安装，按公开规范预留）

- `~/.claude/settings.json` 的 `hooks` 字段，事件名与 Codex 同构（`SessionStart`/`UserPromptSubmit`/`PreToolUse`/`PostToolUse`/`Stop`/`SubagentStop`/`SessionEnd`/`Notification`/`PreCompact`/`PermissionRequest`），钩子命令同样通过 stdin 收 JSON（含 `session_id`）。适配器可复用 Codex 的大部分逻辑（只是目标文件和 JSON 路径不同、以及信任确认流程不同）。安装前检测 `~/.claude` 是否存在。

### 2.6 对比表

| 维度 | Codex | pi | OpenCode v2 | Claude Code |
|---|---|---|---|---|
| 扩展形态 | hooks.json + 命令 | TS extension | `plugins/` 单文件自动发现（`Plugin.define` + `ctx.event.subscribe`） | settings.json hooks + 命令 |
| 开始事件 | `UserPromptSubmit` | `agent_start` | `session.execution.started` → `session_busy` | `UserPromptSubmit` |
| 结束事件 | `Stop` / `Interrupt` / `SessionEnd` | `agent_settled` / `session_shutdown` | `session.execution.succeeded/failed/interrupted` → `session_idle` | `Stop` / `SessionEnd` |
| 刷新/心跳事件 | `PreToolUse` / `PostToolUse` / `PreModelRequest` / `PostModelRequest` | `tool_execution_start/end` | `session.step.started` / `session.tool.called` / `session.retry.scheduled` → `session_refresh` | `PreToolUse` / `PostToolUse` |
| 会话 ID | stdin `session_id` | 进程 PID（每进程一个会话） | event `data.sessionID` | stdin `session_id` |
| 信任机制 | 需 TUI 审阅 Trust | 无需 | 无需（本地文件自动发现） | 需用户确认（待确认） |
| 已在本机 | ✅ 0.179.0 | ✅ 1.11.0 | ✅ v2.6.7（已真机验证） | ❌ |
| 首版优先级 | P0 | P0 | P1 → 已实现 | P1（预留） |

### 2.7 关键发现

- **事件语义不对等**：同名事件在不同 agent 里含义不同（Codex `Stop` = 本回合结束；pi `agent_end` ≠ 结束）。因此映射表必须按 agent 分开定义，并放在 App 侧。
- **事件流不保证成对**：崩溃、`kill -9`、断电、用户直接关终端时不会有结束事件。必须有基于 pid 与 TTL 的兜底，否则断言可能一直被占住直到 App 退出。
- **并行会话是常态**：多个 Codex 窗口、Codex + pi 同时跑。租约必须按 `(agent, session)` 计数，最后一个释放才释放断言。
- **长工具调用期间可能没有任何事件**：单个构建/测试跑 20 分钟没有 `PostToolUse`。所以"有 pid 且进程活着"时不因 TTL 释放。
- **Hook 不能拖慢 agent**：命令必须毫秒级返回、永远 `exit 0`、不写 stdout（Codex 会解析 hook 输出，多余输出可能影响行为）。
- **已有 hook 不能破坏**：rex 已经占用 Codex 的 `SessionStart`；安装器必须做结构级合并与备份。

---

## 3. 集成设计

### 3.1 原则

1. Hook 极薄：只做"上报事件"，不含业务判断、不落盘状态。
2. App 是唯一事实来源：租约、断言、UI、电量保护都在 App 内。
3. 永不阻塞 agent：CLI 总耗时目标 < 50ms（超时 300ms 直接放弃），任何错误 exit 0。
4. 不假设成对：显式结束事件 + pid 存活 + 空闲 TTL + 硬上限 四层兜底。
5. 安装/卸载幂等、可回滚、不覆盖用户已有配置。
6. 可诊断：`keepawake hooks status`、`pmset -g assertions`、可选 debug 日志。

### 3.2 组件与数据流

```
 Codex / pi / OpenCode / (Claude Code)
        │  hook 事件（stdin JSON + argv）
        ▼
 keepawake CLI  (.app/Contents/MacOS/keepawake)
        │  UNIX socket · 一行 JSON · 300ms 超时 · 永远 exit 0
        ▼
 KeepAwake.app ── AgentLeaseServer (DispatchSourceRead，校验对端 uid)
        │
        ├─ AgentLeaseStore（租约表，按 agent:session 键）
        ├─ LivenessProbe（每 5s 检查 pid 存活 + start time 匹配）
        ├─ TTL Reaper（空闲超时 + 12h 硬上限）
        ▼
 AwakeCoordinator.reconcile()
        │  有效需求 = 手动会话 ∪ 活跃租约
        ▼
 IOPMAssertionDriver（acquire / release 幂等）
```

### 3.3 租约模型

```swift
enum AgentEventKind: String, Codable { case begin, refresh, end, ignore }

struct AgentEvent: Codable, Sendable {
    let v: Int                 // 1
    let agent: String          // "codex" | "pi" | "opencode" | "claude-code" | 自定义
    let event: String          // 原始事件名（如 "UserPromptSubmit"）
    let session: String?       // stdin 的 session_id；缺失时用 pid 兜底
    let pid: Int32?            // agent 进程：CLI 祖先探测，或 pi extension 显式传入 process.pid
    let pidStart: UInt64?      // 进程启动时间（防 PID 复用）
    let ts: Double             // 发送时间（epoch 秒，仅用于诊断）
}

struct AgentLease: Sendable {
    let key: String            // "<agent>:<session ?? "pid-\(pid)">"
    let agent: String
    let pid: Int32?
    let pidStart: UInt64?
    let acquiredAt: Date
    var lastEventAt: Date
    var idleDeadline: Date     // lastEventAt + TTL
}
```

**事件→动作映射（App 侧 adapter 规则表）**

| Agent | `begin`（创建或重置租约） | `refresh`（只刷新 lastEventAt） | `end`（删除租约） | `ignore` |
|---|---|---|---|---|
| codex | `UserPromptSubmit` | `PreToolUse`、`PostToolUse`、`PreModelRequest`、`PostModelRequest`、`SubagentStart`、`SubagentStop` | `Stop`、`Interrupt`、`SessionEnd` | `SessionStart`、`PreCompact`、`PostCompact`、`PermissionRequest` |
| pi | `agent_start` | `tool_execution_start`、`tool_execution_end` | `agent_settled`、`session_shutdown` | `agent_end` |
| opencode ✅ | `session_busy`（插件由 `session.execution.started` 归一化） | `session_refresh`（插件由 `session.step.started` / `session.tool.called` / `session.retry.scheduled` 归一化）、`tool_execution_start/end` | `session_idle`（插件由 `execution.succeeded/failed/interrupted` 归一化） | `session.status.*`、`session.idle`（server 总线不发出，仅保留兼容） |
| claude-code（预留） | `UserPromptSubmit` | `PreToolUse`、`PostToolUse` | `Stop`、`SessionEnd` | `SessionStart`、`SubagentStop`（不单独释放主会话） |

- `SessionStart` 默认 `ignore`：避免"开着 TUI 但没干活"永久占住断言。设置里可提供开关"打开会话即保持唤醒"（默认关）。
- 未知 agent / 未知事件：一律 `ignore` 并记 debug 日志（CLI 仍上报原文，向前兼容）。
- 同一 key 收到 `begin` → 复用并重置时间；`refresh` 对不存在的 key → 按 `begin` 处理（防止漏了开始事件）。
- `end` 对不存在的 key → 幂等忽略。

### 3.4 兜底与边界

| 情形 | 处理 |
|---|---|
| Agent 正常停止/等待输入 | `end` 事件 → 删除租约 → reconcile |
| Agent 崩溃 / `kill -9` / 关终端 | 无事件；`tick()`（每秒）用 `ProcessProbe.isAlive(pid, startTime)`（`proc_pidinfo` / `PROC_PIDTBSDINFO` 的 `pbi_start_tvsec/tvusec` + zombie 判断）检查，不匹配即释放（真机验证：kill -9 后 ≤2s 释放） |
| pid 不可得或不匹配（daemon / 远程会话 / 插件进程树不同） | 该租约 `pid = nil`，只依赖 `refresh` 事件刷新 + 空闲 TTL（默认 30 分钟，可设 5–120） |
| pid 存活但长时间无事件（单个工具跑很久） | **不按 TTL 释放**；但超过宽松上限 `max(2×TTL, 10 分钟)`（默认 60 分钟）后释放，防止 daemon 常驻导致挂死；之后任一 refresh 事件会重新建立租约 |
| 租约总时长超过硬上限（默认 12h） | 强制释放并通知（防挂死/调试遗留） |
| App 未运行 | `.begin`/`.refresh` 时 CLI 允许 `open -g -a KeepAwake.app`（限频 1 次/10s）后重试一次；`.end` 直接丢弃；全部在 300ms 内返回 |
| App 重启 / 退出 | 租约只在内存，不持久化；退出时统一释放断言；下一次事件重新建立租约 |
| 同时手动会话 + 多个 agent 租约 | 需求取并集；模式取并集（任一需要 `screenOn` 则 `screenOn`）；手动定时到点只移除手动需求，agent 仍活跃则继续 |
| 用户手动点"停止" | 停止全部并设置 `suppression`，直到收到下一个 `begin` 事件才解除（避免正在干活的 agent 立即把你吵回来） |
| 电量保护触发（电池 ≤ 阈值） | 停止全部并进入 `pausedUntilPowerRestored`；接电或回到阈值以上自动恢复（若租约仍活跃/有新事件） |
| 屏幕已熄灭时 agent 开始 | 断言不会点亮屏幕；`begin` 时调用一次 `IOPMAssertionDeclareUserActivity` 点亮屏幕（仅 `screenOn` 模式） |
| OpenCode（后台 server 常驻） | 插件传 server PID 做崩溃探测；显式 `session_idle` 在 execution 结束时立即释放；漏事件时宽松上限 60 分钟兜底 |

### 3.5 CLI 接口

```
keepawake hook --agent <name> --event <EventName> [--pid <pid>] [--pid-start <u64>] [--session <id>]
keepawake hooks status [--json]
keepawake hooks install --agent <name>|--all
keepawake hooks uninstall --agent <name>|--all
keepawake doctor
keepawake ping
```

Hook 模式行为：
1. 读 stdin（最多 64KB，不等待超过 50ms；非 TTY 才读）解析 JSON，取 `session_id`（缺省用 `--session`，再缺省用 `pid-<pid>`）。
2. 连接 socket（路径：`~/Library/Application Support/AgentHelper/ipc.sock`，可用 `KEEPAWAKE_SOCKET` 覆盖，测试用）。
3. 写一行 JSON + `\n`，半关闭写端，等 ack ≤ 300ms；无 ack 也直接退出。
4. 任何失败：`exit 0`，不写 stdout；仅在 `KEEPAWAKE_DEBUG=1` 时把原因写 stderr / `~/Library/Logs/KeepAwake-hook.log`。
5. `.begin` 类事件若连接失败（App 未运行）：`open -g -a <app>` 后重试一次（限频）。

Socket 侧：
- socket 文件 `0600`、目录 `0700`；accept 后校验 `getpeereid` 的 uid == 当前用户；丢弃非 UTF-8/超长/非法 JSON。
- 单连接单行请求，处理完回复 `{"ok":true,"need":"acquire|refresh|release|none"}\n` 并关闭。
- 缓冲区大小上限 4KB；每连接读取超时 1s，防慢连接耗尽线程。

> CLI 与 App 共用 `AgentHookKit`（事件模型、adapter 规则、安装器、socket 协议编解码）；hook 命令解析 stdin 后**原样转发**事件，由 App 应用规则表（App 未运行时没有副作用；若未来要让 CLI 也能独立判断，可复用同一份规则表）。

### 3.6 安装 / 卸载（adapter 设计）

统一接口：
```swift
protocol AgentHookAdapter {
    var agent: String { get }
    var displayName: String { get }
    var installState: InstallState { get }   // .notInstalled / .installed(needsTrust: Bool) / .detectedAbsent
    func install() throws
    func uninstall() throws
}
```
通用规则：写前备份为 `<file>.keepawake-backup`（已存在则不覆盖）；用唯一标记识别自己的条目：command 字符串包含 `keepawake hook`；幂等（重复安装不产生重复项）；解析失败时拒绝修改并报错；安装后用临时 socket 自检（`keepawake doctor`）。

| Agent | 写什么 | 备注 |
|---|---|---|
| codex ✅ | 合并 `~/.codex/hooks.json`：`UserPromptSubmit`/`PreToolUse`/`PostToolUse`/`Stop`/`SessionEnd`/`Interrupt` 各追加一个 command hook（`/bin/sh -c '<绝对路径>/agenthelper hook --tool keep-awake --agent codex --event <Event>'`，`timeout: 3`）；保留 `SessionStart`（rex）等已有条目；首次安装备份为 `hooks.json.keepawake-backup` | 写后提示："打开一次 Codex，在提示 Hooks need review 时选择 Trust"；不写 `config.toml` 的 `trusted_hash` |
| pi ✅ | 写 `~/.pi/agent/extensions/keepawake.ts`（调用 CLI；`agent_start` / `agent_settled` / `session_shutdown`；`tool_execution_start/end` 刷新；显式传 `--pid process.pid`）；内容含唯一标记与 CLI 绝对路径 | 提示 `/reload` 或重启 pi；卸载删文件 |
| opencode ✅ | 写 `~/.config/opencode/plugins/keepawake.ts`（`Plugin.define({ id: "keepawake", setup(ctx) })` + `ctx.event.subscribe({ types, signal })`；模块级 `Set` 按 `event.id` 去重；调 CLI 传 `--session <sessionID> --pid <process.pid>`）；卸载删文件 | 提示 `opencode reload` 或重启；安装前检测 `~/.config/opencode` |
| claude-code ◐ | 合并 `~/.claude/settings.json` 的 `hooks`（`UserPromptSubmit`/`PreToolUse`/`PostToolUse`/`Stop`/`SessionEnd`）；未检测到 `~/.claude` 时显示「本机未检测到」 | 适配器已写、单测覆盖，但本机未安装 Claude Code，未做真机验证 |

App 内「设置 → AI Agent」页：总开关、模式（默认屏幕常亮/仅后台运行）、空闲 TTL、每个 agent 一行（名称 · 状态 · 安装/卸载 · 待信任提示）。安装逻辑同时暴露为 `agenthelper hooks install/uninstall/status`，方便脚本化和测试。

### 3.7 与现有功能的关系（对 DESIGN.md 的修改点）

- **Popover**：agent 驱动时顶部/状态行显示 `🤖 Codex 正在保持 · 2 个会话`（点击展开列表：agent、会话、开始时间；P1 可加单个忽略/snooze）。
- **菜单栏**：仅 agent 驱动时标题显示 `AI`（设置项 `showAgentBadge`，默认开）；手动倒计时优先显示 `mm:ss`。
- **设置**：新增 `agentsEnabled`（总开关，默认开）、`agentMode`（默认 `.screenOn`）、`agentIdleTTL`（默认 30 分钟）、`showAgentBadge`；每个 agent 的安装状态由 adapter 实时计算，不存 UserDefaults。
- **状态机（DESIGN.md §5.1）**：`AwakeController` 的单一 `session` 改为 `AwakeCoordinator`：输入为 `manualSession` + `[AgentLease]`，`reconcile()` 计算目标（是否激活、模式、来源），仅在目标变化时 acquire/release 断言。`StopReason` 增加 `.agentIdle`、`.suppressed`、`.retentionLimit`。
- **通知**：agent 开始/结束**不**发通知（避免每次发消息都弹）；仅电量保护/硬上限/自动停止发。
- **电量保护**：作用于有效状态（含 agent 租约）；触发后 `pausedUntilPowerRestored`。
- **模式**：agent 租约按 `agentMode` 申请；与手动会话取并集（任一 `screenOn` → `screenOn`）。
- **沙盒**：见 §3.8。
- **Info.plist**：备选退路需要注册 URL scheme `keepawake`（`CFBundleURLTypes`）。

### 3.8 Socket / 沙盒决策（最终实现）

- **已关闭 App Sandbox**（无 entitlements）：原因是 App 与 CLI 需要访问同一个 socket 路径，非沙盒下 `~/Library/Application Support/AgentHelper/ipc.sock` 对两者解析一致；也避免本地监听在沙盒下的限制。自用/Developer ID 分发无影响；上架 App Store 时再评估 `network.server/client` 或改走 URL scheme。
- 目录 `0700`、socket `0600`；服务端 accept 后 `getpeereid` 校验 uid == 当前用户；单请求 ≤ 4KB，读超时 200ms；只更新租约，不执行任何来自 socket 的命令。
- 启动时若 socket 已有存活实例可连接则拒绝启动（`alreadyRunning`），否则清理陈旧 socket 后 bind/listen。
- **已实现 URL scheme 备选传输**：`keepawake://hook?agent=codex&event=UserPromptSubmit&session=...&pid=...` 由 `AppDelegate.application(_:open:)` 直接交给 `AgentIntegrationService.handle`；`keepawake://settings` 用于打开设置窗口（也用于本地调试）。CLI 在 App 未运行时仍优先尝试 `open -g <app>` 后经 socket 重试。
- 真机验证：`agenthelper ping`、hook 事件 → `pmset -g assertions` 出现 `PreventUserIdleDisplaySleep named "KeepAwake: agent(codex)"`、Stop 后 1s 内消失、`kill -9` 模拟 agent 后 ≤2s 释放（含祖先 PID 自动识别场景）。

### 3.9 新增代码模块（并入 DESIGN.md 目录结构）

```
Sources/
├── AgentHookKit/                     # 纯 Swift，可测：事件模型、adapter 规则表、安装器（文件合并/备份/幂等）、socket 协议
│   ├── AgentEvent.swift
│   ├── AgentEventRules.swift         # agent × event → begin/refresh/end/ignore
│   ├── AgentLease.swift / AgentLeaseStore.swift
│   ├── HookInstallers/{CodexHooks,PiExtension,ClaudeHooks,OpenCodePlugin}.swift
│   └── IPCMessage.swift              # NDJSON 编解码
├── HookCLI/                          # 可执行目标 keepawake（与主程序分开的可执行文件）
│   └── main.swift                    # hook / hooks install|uninstall|status / doctor / ping
├── IntegrationKit/                   # App 侧：AgentLeaseServer(socket)、LivenessProbe、AgentIntegrationService
└── KeepAwakeFeature/
    ├── AwakeCoordinator.swift        # 取代原 AwakeController，合并 manual + agent 需求
    └── AgentsSettingsView.swift      # 设置 → AI Agent 页
Tests/
└── AgentHookKitTests/                # 规则表、租约聚合、安装器幂等/回滚、socket 编解码
```

`Package.swift` 增加 `AgentHookKit`（library）、`HookCLI`（executable `keepawake`）、`IntegrationKit`（library），`bundle.sh` 把 `keepawake` 一并拷入 `KeepAwake.app/Contents/MacOS/`（并 `ln -sf` 到 `~/.local/bin/keepawake`，可选）。hook 命令一律写**绝对路径**，不依赖 PATH。

---

## 4. 被否决的方案

| 方案 | 否决原因 |
|---|---|
| 别名包装 `alias codex='caffeinate -dim codex'` | 覆盖不到 GUI/IDE 内嵌 agent 与会话外空闲；整个终端会话（含闲置）都被保持；与 App UI/电量保护脱节 |
| hook 里直接 `caffeinate -d -t <TTL>` | TTL 只能靠猜：短了长任务中途睡，长了浪费电；不显式释放、无集中状态、无电量保护 |
| App 轮询进程名（看到 codex/pi 进程就保持） | 分不清"正在干活"和"开着没动"；长驻 daemon（codex app-server）会误判；实现脆弱 |
| 让每个 agent 自己实现保持唤醒 | 无统一标准，重复劳动，无法与 KeepAwake 的 UI/保护策略融合 |
| 直接以 root 写 pmset / 装特权 helper | 完全不需要：用户态断言已足够，且引入权限与安全成本 |
| 用 `NSDistributedNotificationCenter` 替代 socket | 无 ack、App 未运行时的行为不可控、payload 与顺序语义弱；仅作为未来简化备选 |

---

## 5. 验证矩阵与 Spike 清单

**Spike 结果**
1. ✅ Codex hooks 配置结构、事件名、stdin 字段已从本机 0.179.0 二进制与现有 `~/.codex/hooks.json`（rex 的 `SessionStart`）确认；生成命令已用 `/bin/sh -c` 实测能送达 App。真实 Codex TUI 首次 Trust 提示待用户下次启动 Codex 时确认。
2. ✅ 未用 `$PPID`：改为 CLI 沿祖先链匹配进程名（用 `/tmp/codex` 模拟父进程实测成功，`kill -9` 后 ≤2s 释放）。
3. ✅ 决定关闭沙盒，UNIX socket 真机可用；`keepawake://hook` URL scheme 备选传输也已实现。
4. ✅ OpenCode v2：单文件插件自动加载、订阅 server 事件总线、按 `event.id` 去重、`opencode run` 实测开始/结束释放均正常。
5. ◐ pi extension 文件已生成；未在本会话内实际驱动一次 pi run 验证 `agent_start`/`agent_settled`（语法与导入方式与官方示例一致，单元测试覆盖生成内容）。

**集成测试矩阵（真机）**

| 场景 | 预期 |
|---|---|
| Codex 提问后工作中 | `pmset -g assertions` 出现 `PreventUserIdleDisplaySleep`，reason 含 `agent:codex`；Stop 后 1s 内消失 |
| Codex 里 `kill -9` | ≤ 5s 断言消失（LivenessProbe） |
| 两个 Codex 窗口并行 | 结束一个仍保持；两个都结束才释放 |
| Codex 退出（`/exit`） | `SessionEnd` 释放；断言消失 |
| pi 一次长工具调用（> 空闲 TTL） | 仍保持；`agent_settled` 后释放 |
| 已有 rex 的 `SessionStart` hook | 安装后仍存在且工作正常；JSON 结构未被破坏 |
| 重复安装 / 卸载 | 无重复条目；卸载后只剩原有条目；备份文件可恢复 |
| App 未运行 | Codex 不受影响（hook 总耗时 < 300ms）；日志记录一次 "app not running"；App 被 `open -g` 拉起后重试成功（begin 事件） |
| 用户手动关闭（suppression） | 断言释放；Codex 下一个 `UserPromptSubmit` 后重新保持 |
| 电池保护触发 | 立即释放并通知；接电后若仍活跃自动恢复 |
| hooks.json 损坏/非法 JSON | 安装器拒绝修改并提示，不覆盖原文件 |
| 调试 | `pmset -g assertions`、`keepawake hooks status --json`、`keepawake doctor`、`KEEPAWAKE_DEBUG=1` 日志 |

---

## 6. 里程碑调整（相对 DESIGN.md §8）

| 阶段 | 原内容 | 增量 |
|---|---|---|
| M0 骨架 ✅ | SwiftPM + bundle + 菜单栏 | `HookCLI` 目标与 socket ping 通路；spike 1–3 完成 |
| M1 核心闭环 ✅ | 断言 + 手动会话 + 倒计时 + 单测 | `AwakeCoordinator` + `AgentLeaseStore` 已并入 AppCore，77 项单测（含审查后新增用例） |
| **M1.5 Agent 集成 ✅** | — | Codex + pi 安装器；`AgentLeaseServer`；进程祖先探测 + 存活探测 + TTL；设置页「AI Agent」；Popover 状态行；本机已安装 Codex/pi hooks |
| M2 体验完善 ✅ | 设置、登录启动、电量保护、通知、本地化、图标 | 电量保护 + paused 状态；中文/英文；App 图标；OpenCode v2 插件已实现并真机验证；Claude 适配器已写未真机验证 |
| M3 发布 ◐ | 签名/公证/DMG | 已完成 bundle.sh / ad-hoc 签名 / README；公证、DMG、通用二进制未做 |

---

## 8. 实现时采用的默认决策（原待确认项）

1. Agent 驱动默认模式：**屏幕常亮**（设置里可改为仅后台运行）。
2. 支持范围：Codex + pi + OpenCode 已实现并本机安装；Claude Code 适配器已实现，本机未检测到所以不显示安装按钮。
3. 安装入口：设置页「AI Agent」逐项安装/卸载/重装，同时提供 `keepawake hooks status|install|uninstall [--agent X|--all] [--json]`。
4. 空闲 TTL 默认 30 分钟（5–120 可调），硬上限 12h；pid 存活时宽松上限 max(2×TTL, 10 分钟)。
5. `SessionStart` 默认不保持唤醒；设置中有「Agent 会话一打开就保持唤醒」开关（默认关）。

**本机已完成的安装**（`agenthelper hooks install --all`，CLI 绝对路径指向 `dist/KeepAwake.app`）：
- `~/.codex/hooks.json`：追加 6 个事件 hook，保留 rex 的 `SessionStart`；备份 `hooks.json.keepawake-backup`。**下次启动 Codex 如提示 Hooks need review，请选择 Trust。**
- `~/.pi/agent/extensions/agenthelper.ts`：全局 extension；`/reload` 或重启 pi 生效。
- `~/.config/opencode/plugins/agenthelper.ts`：OpenCode v2 单文件插件，自动发现；`opencode reload` 或重启 OpenCode 生效。
- 如果移动了 `dist/KeepAwake.app`，请在设置里点一次「重新安装」（或重跑 `agenthelper hooks install --all`），因为 hook 里写的是 CLI 绝对路径。
