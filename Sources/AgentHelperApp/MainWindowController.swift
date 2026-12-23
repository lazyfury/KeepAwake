import AppCore
import AppKit
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let environment: AppEnvironment
    private let onOpenSettings: @MainActor () -> Void
    private let onQuit: @MainActor () -> Void
    private var window: NSWindow?

    init(
        environment: AppEnvironment,
        onOpenSettings: @escaping @MainActor () -> Void,
        onQuit: @escaping @MainActor () -> Void
    ) {
        self.environment = environment
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()
    }

    func show() {
        if window == nil {
            let root = MainWindowRootView(
                environment: environment,
                onOpenSettings: { [weak self] in self?.onOpenSettings() },
                onQuit: { [weak self] in self?.onQuit() }
            )
            let hosting = NSHostingController(rootView: root)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: ShellLayout.mainWindowSize),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = AppInfo.appName
            window.contentViewController = hosting
            window.setContentSize(ShellLayout.mainWindowSize)
            window.isReleasedWhenClosed = false
            WindowPlacement.restoreOrCenter(window, autosaveName: "AgentHelperMainWindow")
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        environment.agentsController.refresh()
    }
}
