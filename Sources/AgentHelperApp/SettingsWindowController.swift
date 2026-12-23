import AppCore
import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let environment: AppEnvironment
    private var window: NSWindow?

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init()
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsRootView(environment: environment))
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: ShellLayout.settingsWindowSize),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.t("Agent Helper Settings")
            window.contentViewController = hosting
            window.setContentSize(ShellLayout.settingsWindowSize)
            window.isReleasedWhenClosed = false
            WindowPlacement.restoreOrCenter(window, autosaveName: "AgentHelperSettingsWindow")
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        environment.agentsController.refresh()
        environment.shellController.refresh()
    }
}
