import AppCore
import AppKit
import KeepAwakeFeature
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let controller: AwakeController
    private let onOpenSettings: @MainActor () -> Void
    private let onQuit: @MainActor () -> Void
    private var window: NSWindow?

    init(
        controller: AwakeController,
        onOpenSettings: @escaping @MainActor () -> Void,
        onQuit: @escaping @MainActor () -> Void
    ) {
        self.controller = controller
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()
    }

    func show() {
        if window == nil {
            let root = MainView(
                controller: controller,
                onOpenSettings: { [weak self] in self?.onOpenSettings() },
                onQuit: { [weak self] in self?.onQuit() }
            )
            let hosting = NSHostingController(rootView: root)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 660),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "KeepAwake"
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("KeepAwakeMainWindow")
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        controller.refreshAgentStatuses()
    }
}
