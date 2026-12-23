import AppCore
import CoreGraphics
import Foundation

/// Pure geometry helpers for placing the human-help overlay.
public enum HumanHelpLayout {
    /// Size of the highlight ring used for a point anchor (no width/height).
    public static let pointHighlightSize = CGSize(width: 56, height: 56)
    /// Padding between the target rect and the edge of the highlight panel.
    public static let highlightPadding: CGFloat = 12
    /// Gap between the target rect and the instruction card.
    public static let cardGap: CGFloat = 14
    /// Minimum distance from the visible screen edges.
    public static let screenMargin: CGFloat = 8

    /// Converts a top-left-origin anchor (primary display, points) into a Cocoa
    /// screen rectangle (bottom-left origin). Returns nil when there is no anchor.
    public static func cocoaTargetRect(anchor: HumanHelpAnchor?, primaryFrame: CGRect) -> CGRect? {
        guard let anchor else { return nil }
        let x = primaryFrame.minX + anchor.x
        let y = primaryFrame.maxY - anchor.y
        if let width = anchor.width, let height = anchor.height, width > 0, height > 0 {
            return CGRect(x: x, y: y - height, width: width, height: height)
        }
        return CGRect(
            x: x - pointHighlightSize.width / 2,
            y: y - pointHighlightSize.height / 2,
            width: pointHighlightSize.width,
            height: pointHighlightSize.height
        )
    }

    /// Places the instruction card near the target (below if there is room,
    /// otherwise above, otherwise clamped on screen) without leaving the
    /// visible frame. Without a target the card is centered.
    public static func cardOrigin(target: CGRect?, cardSize: CGSize, visibleFrame: CGRect) -> CGPoint {
        let width = cardSize.width
        let height = cardSize.height
        let minX = visibleFrame.minX + screenMargin
        let maxX = visibleFrame.maxX - screenMargin - width
        let minY = visibleFrame.minY + screenMargin
        let maxY = visibleFrame.maxY - screenMargin - height

        let clampedY: (CGFloat) -> CGFloat = { y in
            if maxY < minY { return minY }
            return min(max(y, minY), maxY)
        }
        let clampedX: (CGFloat) -> CGFloat = { x in
            if maxX < minX { return minX }
            return min(max(x, minX), maxX)
        }

        guard let target else {
            let x = visibleFrame.midX - width / 2
            let y = visibleFrame.midY - height / 2
            return CGPoint(x: clampedX(x), y: clampedY(y))
        }

        let x = clampedX(target.midX - width / 2)
        let below = target.minY - cardGap - height
        if below >= minY {
            return CGPoint(x: x, y: below)
        }
        let above = target.maxY + cardGap
        if above <= maxY {
            return CGPoint(x: x, y: above)
        }
        return CGPoint(x: x, y: clampedY(below))
    }
}
