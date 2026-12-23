import AppCore
import AppKit
import SwiftUI

/// Menu bar host: left click toggles the popover, right click shows the menu.
@MainActor
final class StatusItemController: NSObject {
    private let environment: AppEnvironment
    private let onOpenSettings: () -> Void
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var updateTimer: Timer?

    init(
        environment: AppEnvironment,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.environment = environment
        self.onOpenSettings = onOpenSettings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel(AppInfo.appName)
        }

        let root = PopoverRootView(
            environment: environment,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings()
            },
            onQuit: { onQuit() }
        )
        popover.contentViewController = NSHostingController(rootView: root)
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = currentPopoverSize()

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusItem()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
        updateStatusItem()
    }

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    func refreshStatusItem() {
        updateStatusItem()
    }

    // MARK: Actions

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    @objc private func openMainWindowFromMenu() {
        NSApp.sendAction(#selector(AppDelegate.showMainWindowFromMenu(_:)), to: nil, from: self)
    }

    @objc private func openSettingsFromMenu() {
        NSApp.sendAction(#selector(AppDelegate.showSettingsFromMenu(_:)), to: nil, from: self)
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    @objc private func toggleFloatingWidgetFromMenu() {
        environment.settings.floatingWidgetEnabled.toggle()
    }

    @objc private func hideMenuBarIconFromMenu() {
        environment.settings.hideMenuBarIcon = true
        updateStatusItem()
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        // NSPopover anchors its content's bottom-left origin when it resizes.
        // Seed the exact contentSize before showing so the arrow stays glued
        // to the status item instead of shrinking downward.
        popover.contentSize = currentPopoverSize()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func currentPopoverSize() -> NSSize {
        let tool = environment.registry.tool(id: environment.selection.selectedToolID) ?? environment.registry.first
        let size = ShellLayout.popoverSize(for: tool, toolCount: environment.registry.tools.count)
        return NSSize(width: size.width, height: size.height)
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let mainWindow = NSMenuItem(
            title: L10n.t("Open Main Window"),
            action: #selector(openMainWindowFromMenu),
            keyEquivalent: ""
        )
        mainWindow.target = self
        menu.addItem(mainWindow)
        let floating = NSMenuItem(
            title: L10n.t("Show floating status window"),
            action: #selector(toggleFloatingWidgetFromMenu),
            keyEquivalent: ""
        )
        floating.target = self
        floating.state = environment.settings.floatingWidgetEnabled ? .on : .off
        menu.addItem(floating)
        menu.addItem(.separator())
        let hide = NSMenuItem(
            title: L10n.t("Hide menu bar icon"),
            action: #selector(hideMenuBarIconFromMenu),
            keyEquivalent: ""
        )
        hide.target = self
        menu.addItem(hide)
        let settings = NSMenuItem(
            title: L10n.t("Settings…"),
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: L10n.t("Quit Agent Helper"),
            action: #selector(quitFromMenu),
            keyEquivalent: "q"
        )
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: Visual state

    private func updateStatusItem() {
        let hidden = environment.settings.hideMenuBarIcon
        if hidden {
            if popover.isShown { popover.performClose(nil) }
            if statusItem.isVisible { statusItem.isVisible = false }
            return
        }
        if !statusItem.isVisible { statusItem.isVisible = true }

        // Keep the popover in sync when the selected tool changes.
        if popover.isShown {
            let desired = currentPopoverSize()
            if popover.contentSize != desired {
                popover.contentSize = desired
            }
        }

        guard let button = statusItem.button else { return }
        let active = environment.registry.hasActiveTool
        let symbol = active ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver"
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: active ? .semibold : .regular)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: AppInfo.appName)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        button.image = image

        let title = environment.registry.menuBarTitle
        button.title = title.isEmpty ? "" : " " + title
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.toolTip = AppInfo.appName
    }
}
