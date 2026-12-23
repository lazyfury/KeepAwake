import AppCore
import AppKit
import SwiftUI
import ToolKit

/// Non-activating desktop panel that mirrors tool statuses; supports snapping
/// to the left/right screen edges and the blank space beside the Dock.
@MainActor
final class FloatingStatusController: NSObject, NSWindowDelegate {
    private let environment: AppEnvironment
    private let panel: FloatingPanel
    private let hosting: NSHostingController<FloatingStatusView>
    private var timer: Timer?
    private var lastPosition: FloatingPosition?
    private var isShown = false
    private var suppressMoveHandlingUntil = Date.distantPast
    private var pendingSnap: DispatchWorkItem?

    init(environment: AppEnvironment) {
        self.environment = environment
        let initialPosition = environment.settings.floatingPosition
        self.hosting = NSHostingController(
            rootView: FloatingStatusView(environment: environment, horizontal: initialPosition.isHorizontal)
        )
        let size = FloatingWidgetLayout.panelSize(
            for: initialPosition,
            toolCount: environment.registry.tools.count
        )
        self.panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.contentViewController = hosting
        panel.setContentSize(size)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.title = "Agent Helper Status"
    }

    func start() {
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sync()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        sync(forceReposition: true)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pendingSnap?.cancel()
        NotificationCenter.default.removeObserver(self)
        panel.orderOut(nil)
        isShown = false
    }

    @objc private func handleScreenParametersChanged() {
        sync(forceReposition: true)
    }

    func refreshNow() {
        sync(forceReposition: true)
    }

    private func primaryScreen() -> NSScreen? {
        NSScreen.screens.first ?? NSScreen.main
    }

    /// Applies settings changes (visibility / position / free origin) and keeps
    /// the panel on screen. Called from the timer and after deep links.
    func sync(forceReposition: Bool = false) {
        let settings = environment.settings
        guard settings.floatingWidgetEnabled else {
            if isShown {
                panel.orderOut(nil)
                isShown = false
            }
            return
        }
        let position = settings.floatingPosition
        var force = forceReposition
        if !isShown { force = true }
        if force || position != lastPosition {
            // Switching from a snapped slot to "free" keeps the panel where it is.
            if position == .free, let previous = lastPosition, previous != .free, isShown {
                let origin = panel.frame.origin
                environment.settings.floatingFreeX = Double(origin.x)
                environment.settings.floatingFreeY = Double(origin.y)
            }
            let size = FloatingWidgetLayout.panelSize(
                for: position,
                toolCount: environment.registry.tools.count
            )
            if hosting.rootView.horizontal != position.isHorizontal {
                hosting.rootView = FloatingStatusView(
                    environment: environment,
                    horizontal: position.isHorizontal
                )
            }
            hosting.view.frame = NSRect(origin: .zero, size: size)
            let origin = targetOrigin(for: position, size: size)
            moveProgrammatically(to: origin, size: size)
            lastPosition = position
        }
        if !isShown {
            panel.orderFrontRegardless()
            isShown = true
        }
    }

    private func targetOrigin(for position: FloatingPosition, size: CGSize) -> CGPoint {
        guard let screen = primaryScreen() else { return .zero }
        let free = position == .free
            ? CGPoint(x: environment.settings.floatingFreeX, y: environment.settings.floatingFreeY)
            : nil
        return FloatingWidgetLayout.origin(
            for: position,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            panelSize: size,
            freeOrigin: free
        )
    }

    private func moveProgrammatically(to origin: CGPoint, size: CGSize) {
        suppressMoveHandlingUntil = Date().addingTimeInterval(0.3)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: Dragging / snapping

    func windowDidMove(_ notification: Notification) {
        guard isShown, Date() >= suppressMoveHandlingUntil else { return }
        pendingSnap?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.finishDrag()
        }
        pendingSnap = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func finishDrag() {
        guard isShown, let screen = primaryScreen() else { return }
        let frame = panel.frame
        let size = frame.size
        let snapped = FloatingWidgetLayout.snapTarget(
            forPanelFrame: frame,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        let position = snapped ?? .free
        if position == .free {
            let clamped = FloatingWidgetLayout.clampedOrigin(
                frame.origin,
                panelSize: size,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            environment.settings.floatingFreeX = Double(clamped.x)
            environment.settings.floatingFreeY = Double(clamped.y)
        }
        if environment.settings.floatingPosition != position {
            environment.settings.floatingPosition = position
        }
        lastPosition = nil
        sync(forceReposition: true)
    }
}

/// Borderless panel that never steals key/main window status from the app in front.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// SwiftUI content of the floating status panel.
struct FloatingStatusView: View {
    let environment: AppEnvironment
    let horizontal: Bool

    var body: some View {
        Group {
            if horizontal {
                HStack(spacing: FloatingWidgetLayout.horizontalSpacing) {
                    ForEach(environment.registry.tools, id: \.id) { tool in
                        pill(tool)
                            .frame(width: FloatingWidgetLayout.horizontalItemWidth)
                    }
                }
                .padding(FloatingWidgetLayout.horizontalPadding)
            } else {
                VStack(alignment: .leading, spacing: FloatingWidgetLayout.rowSpacing) {
                    ForEach(environment.registry.tools, id: \.id) { tool in
                        row(tool)
                            .frame(height: FloatingWidgetLayout.rowHeight)
                    }
                }
                .padding(FloatingWidgetLayout.padding)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func statusText(_ tool: any HelperTool) -> String {
        let base = tool.status.text
        let extra = tool.menuBarTitle
        if !extra.isEmpty, extra != "AI", !base.contains(extra) {
            return base + " · " + extra
        }
        return base
    }

    /// Compact pill for the narrow strip beside the Dock: icon + short status,
    /// active state conveyed by accent color/weight (no extra dot -> saves width).
    private func pill(_ tool: any HelperTool) -> some View {
        Button {
            select(tool.id)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tool.status.isActive ? Color.accentColor : Color.secondary)
                Text(tool.compactStatus)
                    .font(.system(size: 11, weight: tool.status.isActive ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.name) — \(statusText(tool))")
    }

    private func row(_ tool: any HelperTool) -> some View {
        Button {
            select(tool.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 22)
                    .foregroundStyle(tool.status.isActive ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(statusText(tool))
                        .font(.system(size: 12, weight: tool.status.isActive ? .semibold : .regular))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if tool.status.isActive {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.name) — \(tool.summary)")
    }

    private func select(_ id: String) {
        environment.selection.select(id)
        NSApp.sendAction(#selector(AppDelegate.showMainWindowFromMenu(_:)), to: nil, from: nil)
    }
}
