import CoreGraphics
import Foundation
import Testing
@testable import AppCore

struct FloatingWidgetLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1280, height: 832)
    /// Bottom Dock 67pt reserved, menu bar 29pt.
    private let visible = CGRect(x: 0, y: 67, width: 1280, height: 736)

    @Test func tilesAreAppIconSizedInsideDockContainer() {
        #expect(FloatingWidgetLayout.tileSize == 48)
        #expect(FloatingWidgetLayout.containerPaddingX == 8)
        #expect(FloatingWidgetLayout.containerPaddingY == 8)
        #expect(FloatingWidgetLayout.containerCornerRadius == 20)
        #expect(FloatingWidgetLayout.panelSize(for: .left, tileCount: 1) == CGSize(width: 64, height: 64))
        #expect(FloatingWidgetLayout.panelSize(for: .dockRight, tileCount: 2) == CGSize(width: 118, height: 64))
        #expect(FloatingWidgetLayout.panelSize(for: .right, tileCount: 3) == CGSize(width: 172, height: 64))
        #expect(FloatingWidgetLayout.panelSize(for: .dockLeft, tileCount: 0) == CGSize(width: 64, height: 64))
    }

    @Test func sidePositionsCenterVertically() {
        let size = FloatingWidgetLayout.panelSize(for: .left, tileCount: 1)
        let left = FloatingWidgetLayout.origin(for: .left, screenFrame: screen, visibleFrame: visible, panelSize: size)
        #expect(left == CGPoint(x: 12, y: visible.midY - 32))
        let right = FloatingWidgetLayout.origin(for: .right, screenFrame: screen, visibleFrame: visible, panelSize: size)
        #expect(right == CGPoint(x: 1204, y: visible.midY - 32))
    }

    @Test func dockSidePositionsUseTheReservedStrip() {
        let twoTiles = FloatingWidgetLayout.panelSize(for: .dockLeft, tileCount: 2)
        let expectedDockY: CGFloat = 1.5
        let dockLeft = FloatingWidgetLayout.origin(for: .dockLeft, screenFrame: screen, visibleFrame: visible, panelSize: twoTiles)
        #expect(dockLeft == CGPoint(x: 12, y: expectedDockY))
        let dockRight = FloatingWidgetLayout.origin(for: .dockRight, screenFrame: screen, visibleFrame: visible, panelSize: twoTiles)
        #expect(dockRight == CGPoint(x: 1150, y: expectedDockY))

        // Up to three tiles still fit in the ~190pt blank strip beside a centered Dock.
        let threeTiles = FloatingWidgetLayout.panelSize(for: .dockRight, tileCount: 3)
        let dockRight3 = FloatingWidgetLayout.origin(for: .dockRight, screenFrame: screen, visibleFrame: visible, panelSize: threeTiles)
        #expect(dockRight3.x == 1096)
        #expect(dockLeft.x + twoTiles.width <= 196)

        // Auto-hidden Dock: no reserved strip, fall back to the bottom corner.
        let hiddenDockVisible = CGRect(x: 0, y: 0, width: 1280, height: 803)
        let fallback = FloatingWidgetLayout.origin(for: .dockRight, screenFrame: screen, visibleFrame: hiddenDockVisible, panelSize: twoTiles)
        #expect(fallback == CGPoint(x: 1150, y: 12))
    }

    @Test func freeOriginIsClampedToTheScreen() {
        let size = FloatingWidgetLayout.panelSize(for: .free, tileCount: 1)
        let offRightBottom = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size,
            freeOrigin: CGPoint(x: 5000, y: -500)
        )
        #expect(offRightBottom == CGPoint(x: 1216, y: 0))

        let offLeftTop = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size,
            freeOrigin: CGPoint(x: -100, y: 5000)
        )
        #expect(offLeftTop == CGPoint(x: 0, y: 739))

        let kept = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size,
            freeOrigin: CGPoint(x: 500, y: 300)
        )
        #expect(kept == CGPoint(x: 500, y: 300))

        let fallback = FloatingWidgetLayout.origin(
            for: .free, screenFrame: screen, visibleFrame: visible, panelSize: size, freeOrigin: nil
        )
        #expect(fallback.x == 608)
    }

    @Test func snapTargets() {
        func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 64, height: 64) }
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(20, 20), screenFrame: screen, visibleFrame: visible) == .dockLeft)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(1190, 12), screenFrame: screen, visibleFrame: visible) == .dockRight)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(8, 400), screenFrame: screen, visibleFrame: visible) == .left)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(1208, 400), screenFrame: screen, visibleFrame: visible) == .right)
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(608, 400), screenFrame: screen, visibleFrame: visible) == nil)
        // Bottom center (near the Dock, not a corner) → free.
        #expect(FloatingWidgetLayout.snapTarget(forPanelFrame: frame(608, 12), screenFrame: screen, visibleFrame: visible) == nil)
    }

    @Test func positionTitlesAndCases() {
        #expect(FloatingPosition.allCases == [.left, .right, .dockLeft, .dockRight, .free])
        #expect(FloatingPosition(rawValue: "dockLeft") == .dockLeft)
        #expect(FloatingPosition(rawValue: "bogus") == nil)
    }
}
