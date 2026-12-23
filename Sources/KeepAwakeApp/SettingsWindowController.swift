import AppKit
import AppCore
import KeepAwakeFeature
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let controller: AwakeController
    private var window: NSWindow?

    init(controller: AwakeController) {
        self.controller = controller
        super.init()
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(controller: controller))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.t("KeepAwake Settings")
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("KeepAwakeSettingsWindow")
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        controller.refreshAgentStatuses()
        controller.refreshLaunchAtLogin()
    }
}
