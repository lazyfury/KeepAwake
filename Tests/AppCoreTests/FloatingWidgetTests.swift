import CoreGraphics
import Foundation
import Testing
@testable import AppCore

struct FloatingWidgetLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1280, height: 832)
    /// Bottom Dock 67pt reserved, menu bar 29pt.
    private let visible = CGRect(x: 0, y: 67, width: 1280, height: 736)

    @Test func panelSizes() {
        let horizontal = FloatingWidgetLayout.panelSize(for: .dockRight, toolCount: 2)
        #expect(horizontal == CGSize(width: 16 + 2 * 78 + 4, height: 38))
        let vertical = FloatingWidgetLayout.panelSize(for: .left, toolCount: 2)
        #expect(vertical == CGSize(width: 200, height: 20 + 2 * 38 + 6))
        #expect(FloatingWidgetLayout.panelSize(for: .right, toolCount: 0) == CGSize(width: 200, height: 58))
        #expect(FloatingPosition.dockLeft.isHorizontal)
        #expect(FloatingPosition.dockRight.isHorizontal)
        #expect(!FloatingPosition.left.isHorizontal)
        #expect(!FloatingPosition.right.isHorizontal)
        #expect(!FloatingPosition.free.isHorizontal)
    }

    @Test func sidePositionsCenterVertically() {
        let size = CGSize(width: 200, height: 102)
        let left = FloatingWidgetLayout.origin(for: .left, screenFrame: screen, visibleFrame: visible, panelSize: size)
        #expect(left.x == 12)
        #expect(left.y == visible.midY - 51)
        let right = FloatingWidgetLayout.origin(for: .right, screenFrame: screen, visibleFrame: visible, panelSize: size)
        let expectedRightX: CGFloat = 1068
        #expect(right.x == expectedRightX)
        #expect(right.y == left.y)
    }

    @Test func dockSidePositionsUseTheReservedStrip() {
        let size = CGSize(width: 176, height: 38)
        let dockLeft = FloatingWidgetLayout.origin(for: .dockLeft, screenFrame: screen, visibleFrame: visible, panelSize: size)
        let expectedDockY: CGFloat = 14.5
        #expect(dockLeft.x == 12)
        #expect(dockLeft.y == expectedDockY)
        let dockRight = FloatingWidgetLayout.origin(for: .dockRight, screenFrame: screen, visibleFrame: visible, panelSize: size)
        let expectedDockRightX: CGFloat = 1092
        #expect(dockRight.x == expectedDockRightX)
        #expect(dockRight.y == dockLeft.y)
        // Fits inside the ~190pt blank strip beside a centered Dock on a 1280pt screen.
        #expect(dockLeft.x + size.width <= 196)
        #expect(dockRight.x >= 1084)

        // Auto-hidden Dock: no reserved strip, fall back to the bottom corner.
        let hiddenDockVisible = CGRect(x: 0, y: 0, width: 1280, height: 803)
        let fallback = FloatingWidgetLayout.origin(for: .dockRight, screenFrame: screen, visibleFrame: hiddenDockVisible, panelSize: size)
        #expect(fallback.x == expectedDockRightX)
        #expect(fallback.y == 12)
        #expect(expectedDockRightX == 1092)
    }

    @Test func freeOriginIsClampedToTheScreen() {
        let size = CGSize(width: 200, height: 102)
        let offRightBottom = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size,
            freeOrigin: CGPoint(x: 5000, y: -500)
        )
        #expect(offRightBottom == CGPoint(x: 1080, y: 0))

        let offLeftTop = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size,
            freeOrigin: CGPoint(x: -100, y: 5000)
        )
        #expect(offLeftTop == CGPoint(x: 0, y: 701))

        let kept = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size,
            freeOrigin: CGPoint(x: 500, y: 300)
        )
        #expect(kept == CGPoint(x: 500, y: 300))

        let fallback = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size, freeOrigin: nil
        )
        #expect(fallback.x == 540)
    }

    @Test func snapTargets() {
        func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 200, height: 102) }
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(20, 10), screenFrame: screen, visibleFrame: visible) == .dockLeft)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(1060, 10), screenFrame: screen, visibleFrame: visible) == .dockRight)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(8, 400), screenFrame: screen, visibleFrame: visible) == .left)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(1072, 400), screenFrame: screen, visibleFrame: visible) == .right)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(500, 400), screenFrame: screen, visibleFrame: visible) == nil)
        // Bottom center (over the Dock) is not a corner zone → free.
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(540, 10), screenFrame: screen, visibleFrame: visible) == nil)
    }

    @Test func positionTitlesAndCases() {
        #expect(FloatingPosition.allCases == [.left, .right, .dockLeft, .dockRight, .free])
        #expect(FloatingPosition(rawValue: "dockLeft") == .dockLeft)
        #expect(FloatingPosition(rawValue: "bogus") == nil)
    }
}
