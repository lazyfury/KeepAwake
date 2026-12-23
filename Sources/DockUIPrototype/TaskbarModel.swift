import AppKit
import Combine
import CoreGraphics

struct TaskbarApp: Identifiable {
    let app: NSRunningApplication
    let name: String
    let icon: NSImage
    let pid: pid_t

    var id: String { "\(pid)" }
}

/// Counts on-screen normal-layer windows per process. Used to tell whether an app has a
/// visible window to bring forward, or whether clicking it should send a reopen event.
enum WindowList {
    static func onScreenCounts() -> [pid_t: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        var counts: [pid_t: Int] = [:]
        for window in list {
            guard let owner = window[kCGWindowOwnerPID as String] as? NSNumber else { continue }
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double,
                  let height = bounds["Height"] as? Double,
                  width > 60, height > 40,
                  ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0 else { continue }
            counts[owner.int32Value, default: 0] += 1
        }
        return counts
    }
}

/// Tracks the regular (Dock-visible) running apps and the frontmost app.
@MainActor
final class TaskbarModel: ObservableObject {
    @Published private(set) var apps: [TaskbarApp] = []
    @Published private(set) var frontmostPID: pid_t?
    @Published private(set) var now = Date()

    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var iconCache: [String: NSImage] = [:]
    private var appSignature = ""
    private var displayedMinute = -1

    init() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshApps() }
            })
        }

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        now = Date()
        displayedMinute = Calendar.current.component(.minute, from: now)
        refreshApps()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    private func tick() {
        let date = Date()
        let minute = Calendar.current.component(.minute, from: date)
        if minute != displayedMinute {
            displayedMinute = minute
            now = date
        }
        refreshApps()
    }

    func refreshApps() {
        let currentFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if currentFront != frontmostPID {
            frontmostPID = currentFront
        }

        var seen = Set<String>()
        var result: [TaskbarApp] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard !app.isTerminated else { continue }
            let path = app.bundleURL?.path
            let key = app.bundleIdentifier ?? path ?? app.localizedName ?? "pid-\(app.processIdentifier)"
            guard seen.insert(key).inserted else { continue }
            let icon: NSImage
            if let cacheKey = path ?? app.bundleIdentifier, let cached = iconCache[cacheKey] {
                icon = cached
            } else {
                let loaded: NSImage
                if let url = app.bundleURL {
                    loaded = NSWorkspace.shared.icon(forFile: url.path)
                } else {
                    loaded = NSImage(named: NSImage.applicationIconName) ?? NSImage()
                }
                let cacheKey = path ?? app.bundleIdentifier ?? key
                iconCache[cacheKey] = loaded
                icon = loaded
            }
            result.append(TaskbarApp(app: app, name: app.localizedName ?? key, icon: icon, pid: app.processIdentifier))
        }
        result.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        let signature = result.map { "\($0.pid)|\($0.name)" }.joined(separator: ";")
        guard signature != appSignature else { return }
        appSignature = signature
        apps = result
    }

    /// Mirrors a Dock click: apps with a visible window are brought forward; apps with no
    /// visible window (closed or minimized windows, no Accessibility permission needed) get a
    /// reopen event via NSWorkspace so they open/restore a window instead of silently doing nothing.
    func activate(_ item: TaskbarApp) {
        guard !item.app.isTerminated else { return }
        let pid = item.app.processIdentifier
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        let visibleWindows = WindowList.onScreenCounts()[pid] ?? 0

        if item.app.isHidden { item.app.unhide() }

        if visibleWindows > 0 {
            if frontmost { return }
            _ = item.app.activate(options: [.activateAllWindows])
            return
        }

        reopen(item)
    }

    /// Sends the app-wide open/reopen Apple event to an already running instance. This is the
    /// same path Finder/Dock use: it restores minimized windows or opens a new window for apps
    /// that are running without any window (Notes, Calendar, Activity Monitor, ...).
    private func reopen(_ item: TaskbarApp) {
        guard let url = item.app.bundleURL else {
            _ = item.app.activate(options: [.activateAllWindows])
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.promptsUserIfNeeded = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                NSLog("dockui: reopen \(url.lastPathComponent) failed: \(error.localizedDescription)")
            }
        }
    }
}
