import AppCore
import AppKit
import FeatureKit
import KeepAwakeFeature
import SwiftUI

/// Menu bar host: left click toggles the popover, right click shows the menu.
@MainActor
final class StatusItemController: NSObject {
    private let controller: AwakeController
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var updateTimer: Timer?

    init(
        controller: AwakeController,
        featureRegistry: FeatureRegistry
    ) {
        self.controller = controller
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel("KeepAwake")
        }

        let panel = featureRegistry.primaryFeature?.makePanel() ?? AnyView(EmptyView())
        popover.contentViewController = NSHostingController(rootView: panel)
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(
            width: AwakePanelView.contentSize.width,
            height: AwakePanelView.contentSize.height
        )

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

    @objc private func openSettingsFromMenu() {
        NSApp.sendAction(#selector(AppDelegate.showSettingsFromMenu(_:)), to: nil, from: self)
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        // NSPopover anchors its content's bottom-left origin when it resizes.
        // If the initial content size is left to SwiftUI's asynchronous layout
        // (NSPopover's default is much taller), the popover starts aligned to
        // the menu bar and then shrinks downward, leaving a gap. Giving the
        // content a fixed size and seeding `contentSize` before showing keeps
        // the arrow glued to the status item.
        popover.contentSize = NSSize(
            width: AwakePanelView.contentSize.width,
            height: AwakePanelView.contentSize.height
        )
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @objc private func hideMenuBarIconFromMenu() {
        controller.settings.hideMenuBarIcon = true
        updateStatusItem()
    }

    func refreshStatusItem() {
        updateStatusItem()
    }

    @objc private func openMainWindowFromMenu() {
        NSApp.sendAction(#selector(AppDelegate.showMainWindowFromMenu(_:)), to: nil, from: self)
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
        menu.addItem(.separator())
        let hide = NSMenuItem(
            title: L10n.t("Hide menu bar icon"),
            action: #selector(hideMenuBarIconFromMenu),
            keyEquivalent: ""
        )
        hide.target = self
        menu.addItem(hide)
        menu.addItem(.separator())
        let settings = NSMenuItem(
            title: L10n.t("Settings…"),
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: L10n.t("Quit KeepAwake"),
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
        let hidden = controller.settings.hideMenuBarIcon
        if hidden {
            if popover.isShown { popover.performClose(nil) }
            if statusItem.isVisible { statusItem.isVisible = false }
            return
        }
        if !statusItem.isVisible { statusItem.isVisible = true }

        guard let button = statusItem.button else { return }
        let active = controller.isActive
        let symbol = active ? "cup.and.saucer.fill" : "cup.and.saucer"
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: active ? .semibold : .regular)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: L10n.t("KeepAwake"))?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        button.image = image

        let title = controller.menuBarTitle
        button.title = title.isEmpty ? "" : " " + title
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.toolTip = controller.headline
    }
}
