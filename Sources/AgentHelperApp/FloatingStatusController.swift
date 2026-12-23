import AgentHookKit
import AppCore
import AppKit
import SwiftUI

/// One app-icon-sized tile in the floating status panel.
struct FloatingTile: Identifiable, Equatable {
    enum Kind: Equatable {
        case agent(String)
        case keepAwakeManual
        case idle
        case pausedBattery
        case pausedSession
    }

    let kind: Kind
    let title: String
    let detail: String

    var id: String {
        switch kind {
        case .agent(let agent): return "agent:\(agent)"
        case .keepAwakeManual: return "manual"
        case .idle: return "idle"
        case .pausedBattery: return "paused-battery"
        case .pausedSession: return "paused-session"
        }
    }

    var tooltip: String { "\(title) — \(detail)" }
}

/// Derives the icon tiles from the coordinator state:
/// - one tile per AI agent with active leases (agent logo + green dot)
/// - one tile for a manual Keep Awake session (cup + green dot)
/// - one idle tile (Agent Helper icon + gray dot) when nothing is active
/// - one paused tile (Agent Helper icon + orange dot) for battery/session pause
enum FloatingTileBuilder {
    static let agentOrder = ["codex", "pi", "opencode", "claude-code"]

    @MainActor
    static func tiles(coordinator: AwakeCoordinator, settings: SettingsStore, now: Date) -> [FloatingTile] {
        if coordinator.batteryPaused {
            return [FloatingTile(kind: .pausedBattery, title: AppInfo.appName, detail: L10n.t("Paused: battery low"))]
        }
        if coordinator.suppression {
            return [FloatingTile(kind: .pausedSession, title: AppInfo.appName, detail: L10n.t("Paused for this session"))]
        }

        var result: [FloatingTile] = []
        let grouped = Dictionary(grouping: coordinator.leases, by: { $0.agent })
        let agents = grouped.keys.sorted { lhs, rhs in
            let li = agentOrder.firstIndex(of: lhs) ?? Int.max
            let ri = agentOrder.firstIndex(of: rhs) ?? Int.max
            return li != ri ? li < ri : lhs < rhs
        }
        for agent in agents {
            let count = grouped[agent]?.count ?? 0
            let detail = count <= 1
                ? L10n.t("Working")
                : L10n.format("%d sessions working", count)
            result.append(FloatingTile(
                kind: .agent(agent),
                title: AgentEventRules.displayName(for: agent),
                detail: detail
            ))
        }
        if let manual = coordinator.manual {
            let detail: String
            if let remaining = manual.remaining(now: now) {
                detail = L10n.format("Time left %@", DurationFormat.full(remaining))
            } else {
                detail = L10n.t("Indefinitely")
            }
            result.append(FloatingTile(kind: .keepAwakeManual, title: L10n.t("Keep Awake"), detail: detail))
        }
        if result.isEmpty {
            result.append(FloatingTile(kind: .idle, title: AppInfo.appName, detail: L10n.t("Not keeping awake")))
        }
        return result
    }
}

/// Non-activating desktop panel that mirrors tool/agent status as compact
/// app-icon-sized tiles; supports snapping to the left/right screen edges and
/// the blank space beside the Dock.
@MainActor
final class FloatingStatusController: NSObject, NSWindowDelegate {
    private let environment: AppEnvironment
    private let panel: FloatingPanel
    private let hosting: NSHostingController<FloatingStatusView>
    private var timer: Timer?
    private var lastPosition: FloatingPosition?
    private var lastTileSignature = ""
    private var isShown = false
    private var suppressMoveHandlingUntil = Date.distantPast
    private var pendingSnap: DispatchWorkItem?

    init(environment: AppEnvironment) {
        self.environment = environment
        self.hosting = NSHostingController(rootView: FloatingStatusView(environment: environment))
        let size = FloatingWidgetLayout.panelSize(for: environment.settings.floatingPosition, tileCount: 1)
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

    private func currentTiles() -> [FloatingTile] {
        FloatingTileBuilder.tiles(
            coordinator: environment.coordinator,
            settings: environment.settings,
            now: environment.awakeController.now
        )
    }

    /// Applies settings / state changes: visibility, tile count (panel width),
    /// position, and keeps the panel on screen.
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
        let tiles = currentTiles()
        let signature = tiles.map(\.id).joined(separator: ",")
        let size = FloatingWidgetLayout.panelSize(for: position, tileCount: tiles.count)
        let wasShown = isShown
        let needsLayout = forceReposition
            || !wasShown
            || position != lastPosition
            || signature != lastTileSignature
            || panel.frame.size != size

        if needsLayout {
            let screen = primaryScreen()
            var forcedOrigin: CGPoint?
            if position == .free, let screen {
                if wasShown, lastPosition == .free, !forceReposition {
                    // Resize / state change while free: stay where the panel is.
                    let clamped = FloatingWidgetLayout.clampedOrigin(
                        panel.frame.origin,
                        panelSize: size,
                        screenFrame: screen.frame,
                        visibleFrame: screen.visibleFrame
                    )
                    settings.floatingFreeX = Double(clamped.x)
                    settings.floatingFreeY = Double(clamped.y)
                    forcedOrigin = clamped
                } else if wasShown, let previous = lastPosition, previous != .free {
                    // Switching from a snapped slot to "free" keeps the panel where it is.
                    let origin = panel.frame.origin
                    settings.floatingFreeX = Double(origin.x)
                    settings.floatingFreeY = Double(origin.y)
                }
            }
            hosting.view.frame = NSRect(origin: .zero, size: size)
            let origin = forcedOrigin ?? targetOrigin(for: position, size: size)
            moveProgrammatically(to: origin, size: size)
            lastPosition = position
            lastTileSignature = signature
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

/// SwiftUI content of the floating status panel: circular app-icon-sized tiles
/// arranged inside a Dock-style translucent, rounded container.
struct FloatingStatusView: View {
    let environment: AppEnvironment

    var body: some View {
        let tiles = FloatingTileBuilder.tiles(
            coordinator: environment.coordinator,
            settings: environment.settings,
            now: environment.awakeController.now
        )
        let size = FloatingWidgetLayout.panelSize(for: .free, tileCount: tiles.count)
        HStack(spacing: FloatingWidgetLayout.tileSpacing) {
            ForEach(tiles) { tile in
                tileView(tile)
            }
        }
        .padding(.horizontal, FloatingWidgetLayout.containerPaddingX)
        .padding(.vertical, FloatingWidgetLayout.containerPaddingY)
        .frame(width: size.width, height: size.height)
        .background(FloatingDockShelfBackground())
    }

    private func tileView(_ tile: FloatingTile) -> some View {
        Button {
            environment.selection.select("keep-awake")
            NSApp.sendAction(#selector(AppDelegate.showMainWindowFromMenu(_:)), to: nil, from: nil)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(tileBackground(tile.kind))
                    .frame(width: FloatingWidgetLayout.tileSize, height: FloatingWidgetLayout.tileSize)
                    .overlay(
                        Circle().fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.30), Color.clear],
                                center: UnitPoint(x: 0.28, y: 0.2),
                                startRadius: 1,
                                endRadius: FloatingWidgetLayout.tileSize * 0.62
                            )
                        )
                    )
                    .overlay {
                        logo(tile.kind)
                    }
                    .overlay(
                        Circle().strokeBorder(Color.white.opacity(0.34), lineWidth: 0.9)
                    )
                    .overlay(
                        Circle().strokeBorder(Color.black.opacity(0.28), lineWidth: 1).padding(0.5)
                    )
                Circle()
                    .fill(statusDotColor(tile.kind))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                    .shadow(color: statusDotColor(tile.kind).opacity(0.7), radius: 2)
                    .padding(2)
            }
            .frame(width: FloatingWidgetLayout.tileSize, height: FloatingWidgetLayout.tileSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tile.tooltip)
    }

    private func tileBackground(_ kind: FloatingTile.Kind) -> LinearGradient {
        let colors: [Color]
        switch kind {
        case .agent(let agent):
            switch agent {
            case "pi":
                colors = [Color(red: 0.98, green: 0.66, blue: 0.16), Color(red: 0.90, green: 0.36, blue: 0.08)]
            case "codex":
                colors = [Color(red: 0.30, green: 0.30, blue: 0.33), Color(red: 0.09, green: 0.09, blue: 0.11)]
            case "opencode":
                colors = [Color(red: 0.13, green: 0.72, blue: 0.66), Color(red: 0.05, green: 0.48, blue: 0.45)]
            case "claude-code":
                colors = [Color(red: 0.88, green: 0.48, blue: 0.32), Color(red: 0.66, green: 0.28, blue: 0.14)]
            default:
                colors = [Color(red: 0.45, green: 0.45, blue: 0.50), Color(red: 0.25, green: 0.25, blue: 0.30)]
            }
        case .keepAwakeManual:
            colors = [Color(red: 0.32, green: 0.56, blue: 0.98), Color(red: 0.12, green: 0.32, blue: 0.85)]
        case .idle, .pausedBattery, .pausedSession:
            // Same blue gradient as the Agent Helper app icon.
            colors = [Color(red: 0.28, green: 0.56, blue: 0.98), Color(red: 0.10, green: 0.32, blue: 0.80)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder
    private func logo(_ kind: FloatingTile.Kind) -> some View {
        switch kind {
        case .agent("pi"):
            Text("π")
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .offset(y: -1)
        case .agent("codex"):
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
        case .agent("opencode"):
            Image(systemName: "curlybraces")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
        case .agent("claude-code"):
            Image(systemName: "asterisk")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
        case .agent(let other):
            Text(String(other.prefix(1)).uppercased())
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        case .keepAwakeManual:
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
        case .idle, .pausedBattery, .pausedSession:
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private func statusDotColor(_ kind: FloatingTile.Kind) -> Color {
        switch kind {
        case .agent, .keepAwakeManual:
            return Color(red: 0.19, green: 0.82, blue: 0.35)
        case .idle:
            return Color(white: 0.78)
        case .pausedBattery, .pausedSession:
            return Color(red: 1.0, green: 0.62, blue: 0.04)
        }
    }
}

/// Dock-like translucent shelf behind the circular status tiles: blurry glass,
/// glossy top highlight and rim border.
struct FloatingDockShelfBackground: View {
    var body: some View {
        let corner = FloatingWidgetLayout.containerCornerRadius
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        shape
            .fill(.ultraThinMaterial)
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.26),
                            Color.white.opacity(0.03),
                            Color.black.opacity(0.20),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.62),
                            Color.white.opacity(0.14),
                            Color.black.opacity(0.30),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: max(6, corner - 2), style: .continuous)
                    .strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5)
                    .padding(2)
            )
    }
}
