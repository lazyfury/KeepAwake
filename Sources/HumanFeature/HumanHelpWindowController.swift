import AppCore
import AppKit
import SwiftUI

/// Borderless, non-activating panel that can still accept clicks on its
/// buttons/text field (it becomes key only when a control needs text input).
final class HumanHelpCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Click-through highlight panel (never takes key/main or mouse events).
final class HumanHelpRingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Presents human-help requests as a floating guidance card near the target
/// screen position, plus a pulsing ring over the target itself.
@MainActor
public final class HumanHelpWindowController: NSObject, HumanHelpPresenting {
    private var ringPanel: HumanHelpRingPanel?
    private var cardPanel: HumanHelpCardPanel?
    private var resolveHandler: (@MainActor (HumanHelpState, String?) -> Void)?

    public override init() {
        super.init()
    }

    public func present(
        _ request: HumanHelpRequest,
        resolve: @escaping @MainActor (HumanHelpState, String?) -> Void
    ) {
        dismiss()
        resolveHandler = resolve

        let primaryFrame = NSScreen.screens.first?.frame ?? .zero
        let targetRect = HumanHelpLayout.cocoaTargetRect(anchor: request.anchor, primaryFrame: primaryFrame)
        if let targetRect {
            showRing(at: targetRect)
        }
        let screen = screen(containing: targetRect) ?? NSScreen.main ?? NSScreen.screens.first
        showCard(request: request, targetRect: targetRect, screen: screen)
    }

    public func dismiss() {
        resolveHandler = nil
        ringPanel?.orderOut(nil)
        ringPanel = nil
        cardPanel?.orderOut(nil)
        cardPanel = nil
    }

    // MARK: Presentation

    private func showRing(at targetRect: CGRect) {
        let frame = targetRect.insetBy(
            dx: -HumanHelpLayout.highlightPadding,
            dy: -HumanHelpLayout.highlightPadding
        )
        let panel = HumanHelpRingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configurePanel(panel)
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.title = "Agent Helper Target"
        panel.contentView = NSHostingView(rootView: HumanHelpHighlightView())
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        ringPanel = panel
    }

    private func showCard(request: HumanHelpRequest, targetRect: CGRect?, screen: NSScreen?) {
        let cardWidth: CGFloat = 400
        let view = HumanHelpCardView(
            request: request,
            onDone: { [weak self] note in
                self?.finish(.completed, note: note)
            },
            onCancel: { [weak self] in
                self?.finish(.cancelled, note: nil)
            }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: cardWidth, height: 240)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let height: CGFloat
        if fitting.height.isFinite, fitting.height >= 100 {
            height = min(620, max(120, ceil(fitting.height)))
        } else {
            height = 240
        }
        let cardSize = CGSize(width: cardWidth, height: height)
        hosting.frame = NSRect(origin: .zero, size: cardSize)

        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = HumanHelpLayout.cardOrigin(
            target: targetRect,
            cardSize: cardSize,
            visibleFrame: visibleFrame
        )
        let panel = HumanHelpCardPanel(
            contentRect: NSRect(origin: origin, size: cardSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configurePanel(panel)
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.title = "Agent Helper — Human Help"
        panel.contentView = hosting
        panel.setFrame(NSRect(origin: origin, size: cardSize), display: true)
        panel.orderFrontRegardless()
        cardPanel = panel
    }

    /// Global overlay level: visible above other apps (and full-screen apps via
    /// `.fullScreenAuxiliary`), without activating Agent Helper.
    private func configurePanel(_ panel: NSPanel) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.acceptsMouseMovedEvents = true
    }

    private func screen(containing targetRect: CGRect?) -> NSScreen? {
        guard let targetRect else { return nil }
        let point = CGPoint(x: targetRect.midX, y: targetRect.midY)
        return NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func finish(_ state: HumanHelpState, note: String?) {
        let handler = resolveHandler
        resolveHandler = nil
        handler?(state, note)
    }
}
