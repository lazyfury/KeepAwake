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
}

/// Pure layout math for the floating status panel (Cocoa screen coordinates:
/// origin bottom-left, y grows upward). The panel is a Dock-style shelf holding
/// a compact row of circular, app-icon-sized tiles (one tile per active agent /
/// manual session, or a single idle tile), with no text labels.
public enum FloatingWidgetLayout {
    /// One tile is exactly the size of a macOS Dock app icon (48pt).
    public static let tileSize: CGFloat = 48
    public static let tileSpacing: CGFloat = 6
    /// Padding between the circular tiles and the Dock-style outer container.
    public static let containerPaddingX: CGFloat = 8
    public static let containerPaddingY: CGFloat = 8
    public static let containerCornerRadius: CGFloat = 20
    public static let screenMargin: CGFloat = 12

    public static func panelSize(for position: FloatingPosition, tileCount: Int) -> CGSize {
        let count = max(1, tileCount)
        let width = CGFloat(count) * tileSize
            + CGFloat(count - 1) * tileSpacing
            + containerPaddingX * 2
        let height = tileSize + containerPaddingY * 2
        return CGSize(width: width, height: height)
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
            // bottom Dock. Place the row in the blank strip to its left/right,
            // vertically centered with the Dock; with no reserved strip (hidden
            // Dock / Dock on a side) fall back to the bottom corners.
            let dockHeight = max(0, visibleFrame.minY - screenFrame.minY)
            let y: CGFloat
            if dockHeight >= panelSize.height {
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
        let bottomZone = screenFrame.minY + max(84, dockHeight + 24)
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
