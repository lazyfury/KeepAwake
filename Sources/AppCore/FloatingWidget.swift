import CoreGraphics
import Foundation

/// Where the desktop floating status panel is docked.
public enum FloatingPosition: String, Codable, Sendable, CaseIterable {
    case left
    case right
    case dockLeft
    case dockRight
    case free

    public var title: String {
        switch self {
        case .left: return L10n.t("Left edge")
        case .right: return L10n.t("Right edge")
        case .dockLeft: return L10n.t("Left of Dock")
        case .dockRight: return L10n.t("Right of Dock")
        case .free: return L10n.t("Free (drag to snap)")
        }
    }

    /// Bottom placements (beside the Dock) render as a compact horizontal bar;
    /// side placements render vertically.
    public var isHorizontal: Bool {
        self == .dockLeft || self == .dockRight
    }
}

/// Pure layout math for the floating status panel (Cocoa screen coordinates:
/// origin bottom-left, y grows upward).
public enum FloatingWidgetLayout {
    public static let screenMargin: CGFloat = 12
    public static let rowHeight: CGFloat = 38
    public static let rowSpacing: CGFloat = 6
    public static let verticalWidth: CGFloat = 200
    // The compact bar beside the Dock must fit in the blank strip to the left or
    // right of a centered Dock (roughly 190pt on a 1280pt-wide screen).
    public static let horizontalHeight: CGFloat = 38
    public static let horizontalItemWidth: CGFloat = 78
    public static let horizontalSpacing: CGFloat = 4
    public static let horizontalPadding: CGFloat = 8
    public static let padding: CGFloat = 10

    public static func panelSize(for position: FloatingPosition, toolCount: Int) -> CGSize {
        let count = max(1, toolCount)
        if position.isHorizontal {
            let width = horizontalPadding * 2
                + CGFloat(count) * horizontalItemWidth
                + CGFloat(count - 1) * horizontalSpacing
            return CGSize(width: width, height: horizontalHeight)
        }
        let height = padding * 2
            + CGFloat(count) * rowHeight
            + CGFloat(count - 1) * rowSpacing
        return CGSize(width: verticalWidth, height: height)
    }

    /// Bottom-left origin for a snapped (or free) position.
    public static func origin(
        for position: FloatingPosition,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        panelSize: CGSize,
        freeOrigin: CGPoint? = nil
    ) -> CGPoint {
        switch position {
        case .left:
            return CGPoint(
                x: screenFrame.minX + screenMargin,
                y: visibleFrame.midY - panelSize.height / 2
            )
        case .right:
            return CGPoint(
                x: screenFrame.maxX - panelSize.width - screenMargin,
                y: visibleFrame.midY - panelSize.height / 2
            )
        case .dockLeft, .dockRight:
            // `visibleFrame.minY - screenFrame.minY` is the space reserved by a
            // bottom Dock. Place the panel in the blank strip to its left/right,
            // vertically centered with the Dock; with no reserved strip (hidden
            // Dock / Dock on a side) fall back to the bottom corners.
            let dockHeight = max(0, visibleFrame.minY - screenFrame.minY)
            let y: CGFloat
            if dockHeight >= panelSize.height + 4 {
                y = screenFrame.minY + (dockHeight - panelSize.height) / 2
            } else {
                y = screenFrame.minY + screenMargin
            }
            let x: CGFloat
            switch position {
            case .dockLeft:
                x = screenFrame.minX + screenMargin
            default:
                x = screenFrame.maxX - panelSize.width - screenMargin
            }
            return CGPoint(x: x, y: y)
        case .free:
            let fallback = CGPoint(
                x: visibleFrame.midX - panelSize.width / 2,
                y: visibleFrame.midY - panelSize.height / 2
            )
            return clampedOrigin(
                freeOrigin ?? fallback,
                panelSize: panelSize,
                screenFrame: screenFrame,
                visibleFrame: visibleFrame
            )
        }
    }

    /// Keeps the panel fully on screen (and below the menu bar).
    public static func clampedOrigin(
        _ origin: CGPoint,
        panelSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> CGPoint {
        let minX = screenFrame.minX
        let maxX = max(minX, screenFrame.maxX - panelSize.width)
        let minY = screenFrame.minY
        let maxY = max(minY, visibleFrame.maxY - panelSize.height)
        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    /// Decides which position a freely dragged panel should snap to:
    /// bottom-left/right zones beside the Dock, then the left/right screen
    /// edges; `nil` means free placement.
    public static func snapTarget(
        forPanelFrame frame: CGRect,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> FloatingPosition? {
        let dockHeight = max(0, visibleFrame.minY - screenFrame.minY)
        let bottomZone = screenFrame.minY + max(96, dockHeight + 28)
        let sideThreshold: CGFloat = 30
        if frame.minY <= bottomZone {
            if frame.midX < screenFrame.midX - screenFrame.width * 0.12 {
                return .dockLeft
            }
            if frame.midX > screenFrame.midX + screenFrame.width * 0.12 {
                return .dockRight
            }
        }
        if frame.minX <= screenFrame.minX + sideThreshold {
            return .left
        }
        if frame.maxX >= screenFrame.maxX - sideThreshold {
            return .right
        }
        return nil
    }
}
