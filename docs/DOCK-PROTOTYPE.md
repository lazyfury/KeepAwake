# Dock 隐藏与自定义 UI 原型（dockui）

对“隐藏系统 Dock + 自绘底部任务栏”的可行性验证。参考项目：[mxhm11cr/WinShell](https://github.com/mxhm11cr/WinShell)（纯 Swift/AppKit，Win11 风格桌面壳）。

## 隐藏 Dock 的方式

WinShell 在 `scripts/winshell` 里只改两个用户级偏好，然后重启 Dock：

```bash
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock autohide-delay -float 1000
killall Dock
```

- `autohide-delay` 单位是秒，1000 ≈ 16.7 分钟，等效于完全隐藏；Dock 进程仍在运行。
- 不涉及私有 API / SIP / root，随时可以恢复。
- 根本恢复方式：删除 `autohide-delay`，把 `autohide` 恢复为 `false`，再 `killall Dock`。
- 隐藏后 `NSScreen.visibleFrame` 基本等于 `frame`，自绘任务栏可以直接贴 `screen.frame.minY`。
- 需要每次启动重新确认/写入：系统设置或系统升级可能重置这些 key。

## 原型实现

目标：`DockUIPrototype`（`swift run dockui`），独立可执行文件，不影响 Agent Helper。

| 文件 | 作用 |
|---|---|
| `Sources/DockUIPrototype/DockPrefs.swift` | 首次修改前把原值备份到 `~/Library/Application Support/DockUIPrototype/backup.json`；写入 `autohide=true`、`autohide-delay=1000` 并 `killall Dock`；`restore()` 按备份恢复（原来不存在则 `defaults delete`） |
| `Sources/DockUIPrototype/TaskbarController.swift` | 每块屏幕一个底部 `NSPanel`：`borderless + .nonactivatingPanel`、`canBecomeKey/Main = false`、`level = CGWindowLevelForKey(.dockWindow)`、`collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]`，56pt 高、顶部 48×48 应用图标；SwiftUI 内容包在 `NSHostingController` 里，背景 `.ultraThinMaterial` |
| `Sources/DockUIPrototype/TaskbarModel.swift` | `NSWorkspace` 通知 + 1s 定时刷新（图标缓存、列表签名不变时不重绘），维护所有 `.regular` 运行中 App 与最前 App；点击有可见窗口的 App 用 `activate(options: .activateAllWindows)` 切换，没有可见窗口（窗口已关闭/最小化）的 App 用 `NSWorkspace.openApplication(at:configuration:)` 发送 reopen 事件打开或恢复窗口 |
| `Sources/DockUIPrototype/main.swift` | 参数处理、`NSApplication(.accessory)`、SIGINT/SIGTERM/SIGHUP 与正常退出时恢复 Dock |

任务栏界面：左侧标识，中间 48×48 运行中 App 图标（无外层 padding，当前 App 有强调色指示条、悬停高亮），右侧时间、退出按钮（退出时自动恢复 Dock）。

## 使用

```bash
# 隐藏 Dock 并显示自定义任务栏；Ctrl-C / 任务栏右下角电源按钮退出并恢复
swift run dockui

# 只显示任务栏，不改 Dock（调试 UI 用）
swift run dockui --no-hide-dock

# 异常退出/被 kill -9 后，从备份恢复 Dock
swift run dockui --restore
```

备份文件：`~/Library/Application Support/DockUIPrototype/backup.json`。

## 已验证 / 待验证

- 已验证：运行后 `defaults read com.apple.dock autohide` = 1、`autohide-delay` = 1000，截图中系统 Dock 消失，自定义任务栏正常显示在屏幕底部；SIGTERM 退出后恢复为 `autohide=0`、`autohide-delay` 不存在，Dock 重新出现。
- 已验证：点击 App 图标可正常切换已启动且有窗口的应用。
- 已修复：运行中但没有窗口的应用（如备忘录、日历、活动监视器）点击后无反应/很慢 —— 之前只调用 `activate`，不会触发窗口创建；现在改用 `NSWorkspace.openApplication` 发送 reopen 事件（与 WinShell 的 `TaskActions.launch` 一致），可恢复最小化窗口或新建窗口。
- 已优化：图标缓存 + 仅在应用列表签名变化时更新 `@Published apps`，时钟只在分钟变化时刷新，避免每秒整栏 SwiftUI 重绘造成的卡顿。
- 已修复启动时任务栏“抖一下”/resize：
  1. 不再用 `panel.contentViewController = NSHostingController(...)`（SwiftUI 会回报 `preferredContentSize` 让 AppKit 调整窗口尺寸），改为直接设置 `panel.contentView = hosting.view` 并设 `hosting.sizingOptions = []`、固定 frame + autoresizingMask、`panel.animationBehavior = .none`。
  2. `didChangeScreenParametersNotification` 在 Dock 重启/显隐时也会触发，之前会无条件销毁重建面板（表现为新窗口替换旧窗口的一次闪动）；现在比较屏幕 frame 签名，只有真实显示器变化才重建。
  实测：运行 `dockui` 后 CGWindowList 中面板窗口号保持不变、bounds 恒为 1280×56。
- 待验证：上述无窗口应用 reopen 的真机点击、多显示器、全屏 App。
- 已知限制：鼠标贴底边等待约 1000 秒后系统 Dock 仍会出现；任务栏不抢焦点，只有后续做 Flyout（开始菜单/快捷设置）时才需要 `canBecomeKey = true` 的独立面板。
