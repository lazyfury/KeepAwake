import AppKit
import SwiftUI

final class TaskbarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One bottom-edge panel per screen, sitting at the Dock window level.
@MainActor
final class TaskbarController {
    static let height: CGFloat = 56

    private let model = TaskbarModel()
    private var panels: [NSPanel] = []
    private var hostings: [NSHostingController<TaskbarView>] = []
    private var screenObserver: NSObjectProtocol?
    private var screenSignature = ""

    func start() {
        rebuild()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.screensMayHaveChanged() }
        }
    }

    private static func signature(of screens: [NSScreen]) -> String {
        screens.map { screen in
            let f = screen.frame
            return "\(f.minX),\(f.minY),\(f.width),\(f.height),\(screen.backingScaleFactor)"
        }.joined(separator: ";")
    }

    /// `didChangeScreenParametersNotification` also fires when the Dock restarts or shows/hides
    /// (visibleFrame changes), not just when displays actually change. Rebuilding the panels in
    /// that case makes the taskbar visibly flash/recreate, so only rebuild when the real screen
    /// frames differ.
    private func screensMayHaveChanged() {
        let current = Self.signature(of: NSScreen.screens)
        guard current != screenSignature else { return }
        rebuild()
    }

    func stop() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        closePanels()
        model.stop()
    }

    private func closePanels() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        hostings.removeAll()
    }

    private func rebuild() {
        closePanels()
        let screens = NSScreen.screens
        screenSignature = Self.signature(of: screens)
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        for screen in screens {
            let frame = NSRect(
                x: screen.frame.minX,
                y: screen.frame.minY,
                width: screen.frame.width,
                height: Self.height
            )
            let panel = TaskbarPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = level
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.title = "Dock UI Prototype"

            // Host the SwiftUI view directly as the content view (instead of assigning a
            // contentViewController): NSHostingController reports a preferredContentSize from
            // its SwiftUI layout, which would make AppKit resize the panel once after launch.
            let hosting = NSHostingController(rootView: TaskbarView(model: model))
            hosting.sizingOptions = []
            let hostedView = hosting.view
            hostedView.frame = NSRect(origin: .zero, size: frame.size)
            hostedView.autoresizingMask = [.width, .height]
            panel.contentView = hostedView
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
            panels.append(panel)
            hostings.append(hosting)
        }
    }
}

struct TaskbarView: View {
    @ObservedObject var model: TaskbarModel

    var body: some View {
        ZStack {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 12, weight: .medium))
                    Text("Dock UI Prototype")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 12)

                Spacer()

                HStack(spacing: 10) {
                    Text(model.now, format: .dateTime.hour().minute())
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                    Button {
                        NSApp.terminate(nil)
                    } label: {
                        Image(systemName: "power")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("退出并恢复 Dock")
                }
                .padding(.trailing, 10)
            }

            HStack(spacing: 2) {
                ForEach(model.apps) { item in
                    TaskbarAppTile(item: item, isFrontmost: item.pid == model.frontmostPID) {
                        model.activate(item)
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: 760)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(height: 0.5)
        }
    }
}

private struct TaskbarAppTile: View {
    let item: TaskbarApp
    let isFrontmost: Bool
    let onTap: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 1) {
                Image(nsImage: item.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 48, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(hovering ? 0.12 : (isFrontmost ? 0.07 : 0)))
                    )
                Capsule()
                    .fill(isFrontmost ? Color.accentColor : Color.clear)
                    .frame(width: 18, height: 2.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.name)
    }
}
