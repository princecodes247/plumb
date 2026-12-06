import XCTest
@testable import Plumb

final class ScreenGeometryTests: XCTestCase {
    private let primaryScreen = ScreenMetrics(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 40, width: 1920, height: 1015) // 25pt menu bar, 40pt dock
    )

    private let secondaryRightScreen = ScreenMetrics(
        frame: CGRect(x: 1920, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1920, y: 0, width: 2560, height: 1415) // 25pt menu bar
    )

    func testCocoaToAXRoundTripPrimaryScreen() {
        let axRect = ScreenGeometry.cocoaToAX(primaryScreen.visibleFrame, primaryScreenHeight: 1080)
        XCTAssertEqual(axRect, CGRect(x: 0, y: 25, width: 1920, height: 1015))

        let backToCocoa = ScreenGeometry.axToCocoa(axRect, primaryScreenHeight: 1080)
        XCTAssertEqual(backToCocoa, primaryScreen.visibleFrame)
    }

    func testCocoaToAXSecondaryTallerDisplay() {
        // Secondary display is 1440pt tall with bottom aligned at Cocoa y=0, so its top in AX is 1080 - 1440 = -360.
        let axRect = ScreenGeometry.cocoaToAX(secondaryRightScreen.visibleFrame, primaryScreenHeight: 1080)
        XCTAssertEqual(axRect, CGRect(x: 1920, y: -335, width: 2560, height: 1415))
    }

    func testTargetScreenSelectionByCenter() {
        let screens = [primaryScreen, secondaryRightScreen]

        // Window centered on primary screen
        let winPrimary = CGRect(x: 200, y: 200, width: 800, height: 600)
        XCTAssertEqual(ScreenGeometry.targetScreenIndex(forAXWindowFrame: winPrimary, screens: screens), 0)

        // Window straddling boundary, center on secondary screen (x = 1920 + 100 = 2020)
        let winSecondary = CGRect(x: 1720, y: 100, width: 600, height: 500)
        XCTAssertEqual(ScreenGeometry.targetScreenIndex(forAXWindowFrame: winSecondary, screens: screens), 1)
    }

    func testLayoutHalvesAndMaximize() {
        let visible = CGRect(x: 0, y: 25, width: 1920, height: 1015)
        let current = CGRect(x: 100, y: 100, width: 600, height: 400)

        XCTAssertEqual(
            ScreenGeometry.frame(for: .maximize, inAXVisibleFrame: visible, currentAXFrame: current),
            visible
        )
        XCTAssertEqual(
            ScreenGeometry.frame(for: .leftHalf, inAXVisibleFrame: visible, currentAXFrame: current),
            CGRect(x: 0, y: 25, width: 960, height: 1015)
        )
        XCTAssertEqual(
            ScreenGeometry.frame(for: .rightHalf, inAXVisibleFrame: visible, currentAXFrame: current),
            CGRect(x: 960, y: 25, width: 960, height: 1015)
        )
    }

    func testLayoutThirdsAndQuarters() {
        let visible = CGRect(x: 0, y: 25, width: 1500, height: 1000)
        let current = CGRect(x: 100, y: 100, width: 600, height: 400)

        XCTAssertEqual(
            ScreenGeometry.frame(for: .leftThird, inAXVisibleFrame: visible, currentAXFrame: current),
            CGRect(x: 0, y: 25, width: 500, height: 1000)
        )
        XCTAssertEqual(
            ScreenGeometry.frame(for: .centerThird, inAXVisibleFrame: visible, currentAXFrame: current),
            CGRect(x: 500, y: 25, width: 500, height: 1000)
        )
        XCTAssertEqual(
            ScreenGeometry.frame(for: .rightThird, inAXVisibleFrame: visible, currentAXFrame: current),
            CGRect(x: 1000, y: 25, width: 500, height: 1000)
        )
        XCTAssertEqual(
            ScreenGeometry.frame(for: .bottomRight, inAXVisibleFrame: visible, currentAXFrame: current),
            CGRect(x: 750, y: 525, width: 750, height: 500)
        )
    }

    func testCenterLayoutClampsOversizedWindow() {
        let visible = CGRect(x: 0, y: 25, width: 1000, height: 800)
        let oversized = CGRect(x: 0, y: 0, width: 1400, height: 1000)

        let centered = ScreenGeometry.frame(for: .center, inAXVisibleFrame: visible, currentAXFrame: oversized)
        XCTAssertEqual(centered, visible)
    }

    func testNextDisplayPreservesMaximizedState() {
        let source = CGRect(x: 0, y: 25, width: 1920, height: 1015)
        let target = CGRect(x: 1920, y: -335, width: 2560, height: 1415)

        let moved = ScreenGeometry.frameForNextDisplay(
            currentAXFrame: source,
            sourceAXVisible: source,
            targetAXVisible: target
        )
        XCTAssertEqual(moved, target)
    }

    func testSnapLayoutEdgesAndCorners() {
        let visible = CGRect(x: 0, y: 25, width: 1920, height: 1015)

        // Edges
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 5, y: 500), inAXVisibleFrame: visible), .leftHalf)
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 1915, y: 500), inAXVisibleFrame: visible), .rightHalf)
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 960, y: 20), inAXVisibleFrame: visible), .maximize)
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 960, y: 1035), inAXVisibleFrame: visible), .bottomHalf)

        // Corners
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 8, y: 30), inAXVisibleFrame: visible), .topLeft)
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 1912, y: 30), inAXVisibleFrame: visible), .topRight)
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 8, y: 1030), inAXVisibleFrame: visible), .bottomLeft)
        XCTAssertEqual(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 1912, y: 1030), inAXVisibleFrame: visible), .bottomRight)

        // Center (no snap)
        XCTAssertNil(ScreenGeometry.snapLayout(forAXPoint: CGPoint(x: 960, y: 500), inAXVisibleFrame: visible))
    }

    func testScreenIndexForAXPoint() {
        let screens = [primaryScreen, secondaryRightScreen]
        XCTAssertEqual(ScreenGeometry.screenIndex(forAXPoint: CGPoint(x: 500, y: 500), screens: screens), 0)
        XCTAssertEqual(ScreenGeometry.screenIndex(forAXPoint: CGPoint(x: 960, y: 0), screens: screens), 0)
        XCTAssertEqual(ScreenGeometry.screenIndex(forAXPoint: CGPoint(x: 1920, y: 500), screens: screens), 0)
        XCTAssertEqual(ScreenGeometry.screenIndex(forAXPoint: CGPoint(x: 2000, y: -100), screens: screens), 1)
    }
}

