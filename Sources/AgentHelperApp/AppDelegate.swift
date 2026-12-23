import AgentHookKit
import AppCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?
    private var statusItemController: StatusItemController?
    private var settingsWindowController: SettingsWindowController?
    private var mainWindowController: MainWindowController?
    private var floatingController: FloatingStatusController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let environment = AppEnvironment()
        self.environment = environment

        let settingsWindowController = SettingsWindowController(environment: environment)
        self.settingsWindowController = settingsWindowController

        let mainWindowController = MainWindowController(
            environment: environment,
            onOpenSettings: { [weak settingsWindowController] in settingsWindowController?.show() },
            onQuit: { NSApp.terminate(nil) }
        )
        self.mainWindowController = mainWindowController

        environment.integration.onShowRequested = { [weak self] in
            self?.showMainWindow()
        }

        environment.start()
        // Another instance already owns the hook socket: ask it to show its main
        // window, then step aside instead of adding a second menu bar icon.
        if environment.integration.anotherInstanceRunning {
            _ = HookClient.send(IPCRequest(op: "show"), to: SocketPath.candidateSocketURLs(), timeoutMs: 300)
            NSApp.terminate(nil)
            return
        }

        self.statusItemController = StatusItemController(
            environment: environment,
            onOpenSettings: { [weak self] in self?.settingsWindowController?.show() },
            onQuit: { NSApp.terminate(nil) }
        )

        let floatingController = FloatingStatusController(environment: environment)
        self.floatingController = floatingController
        floatingController.start()

        if shouldShowMainWindowOnLaunch() {
            showMainWindow()
        }
    }

    /// Double-clicking the app (Finder / Launchpad / Dock / `open -a`) should
    /// bring up the main window, even when the menu bar icon is hidden. Login
    /// item launches, background hook launches (`--background`) and URL launches
    /// (`agenthelper://…`) must not pop the window.
    private func shouldShowMainWindowOnLaunch() -> Bool {
        if CommandLine.arguments.contains("--background") {
            return false
        }
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return true
        }
        guard event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) else {
            return false
        }
        if event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil {
            return false
        }
        if event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsServiceItem)) != nil {
            return false
        }
        return true
    }

    func showMainWindow() {
        mainWindowController?.show()
    }

    @objc func showMainWindowFromMenu(_ sender: Any?) {
        statusItemController?.closePopover()
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Clicking the app icon in Dock/Finder again while running: show the main window.
        showMainWindow()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "agenthelper" || scheme == "keepawake" else { continue }
            switch url.host?.lowercased() ?? "" {
            case "main":
                showMainWindow()
            case "settings":
                showSettingsFromMenu(nil)
            case "hook":
                handleHookURL(url)
            case "icon":
                handleIconURL(url)
            case "tool":
                handleToolURL(url)
            case "floating":
                handleFloatingURL(url)
            default:
                break
            }
        }
    }

    /// Fallback hook transport via URL scheme:
    /// agenthelper://hook?tool=keep-awake&agent=codex&event=…&session=…
    private func handleHookURL(_ url: URL) {
        guard let environment, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return
        }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value
        }
        let request = IPCRequest(
            op: "event",
            tool: value("tool"),
            agent: value("agent"),
            event: value("event"),
            session: value("session"),
            pid: value("pid").flatMap(Int32.init),
            pidStart: value("pidStart").flatMap(UInt64.init),
            ts: Date().timeIntervalSince1970
        )
        _ = environment.integration.handle(request)
    }

    /// agenthelper://icon?show=0 hides the status item; show=1 brings it back.
    private func handleIconURL(_ url: URL) {
        guard let environment,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let value = components.queryItems?.first(where: { $0.name == "show" })?.value else {
            return
        }
        let visible = ["1", "true", "yes", "show"].contains(value.lowercased())
        environment.settings.hideMenuBarIcon = !visible
        statusItemController?.refreshStatusItem()
    }

    /// agenthelper://tool?id=agents selects a tool (shared selection) and shows the main window.
    private func handleToolURL(_ url: URL) {
        guard let environment,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let id = components.queryItems?.first(where: { $0.name == "id" })?.value,
              environment.registry.tool(id: id) != nil else {
            return
        }
        environment.selection.select(id)
        showMainWindow()
    }

    /// agenthelper://floating?show=1|0&position=left|right|dockLeft|dockRight|free
    private func handleFloatingURL(_ url: URL) {
        guard let environment,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return
        }
        let items = components.queryItems ?? []
        if let show = items.first(where: { $0.name == "show" })?.value {
            let visible = ["1", "true", "yes", "show"].contains(show.lowercased())
            environment.settings.floatingWidgetEnabled = visible
        }
        if let raw = items.first(where: { $0.name == "position" })?.value,
           let position = FloatingPosition(rawValue: raw) {
            environment.settings.floatingPosition = position
        }
        floatingController?.refreshNow()
    }

    @objc func showSettingsFromMenu(_ sender: Any?) {
        statusItemController?.closePopover()
        settingsWindowController?.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        floatingController?.stop()
        environment?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}
