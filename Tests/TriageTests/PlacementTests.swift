import XCTest
@testable import Triage

final class PlacementTests: XCTestCase {
    func testAutomaticFollowsTheDisplay() {
        XCTAssertEqual(PlacementPlanner.resolve(.automatic, screenHasCutout: true), .island)
        XCTAssertEqual(PlacementPlanner.resolve(.automatic, screenHasCutout: false), .menuBar)
    }

    func testAnExplicitChoiceWins() {
        XCTAssertEqual(PlacementPlanner.resolve(.menuBar, screenHasCutout: true), .menuBar)
        XCTAssertEqual(PlacementPlanner.resolve(.island, screenHasCutout: false), .island)
    }

    func testPreferenceRawValuesAreStable() {
        // Stored in UserDefaults and accepted by `--placement=`; renaming one would reset users' choice.
        XCTAssertEqual(PlacementPreference.allCases.map(\.rawValue), ["automatic", "island", "menuBar"])
    }

    // MARK: Card anchoring (global coordinates, origin bottom-left)

    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let menuBarBottom: CGFloat = 1055   // a 25pt menu bar
    private let size = CGSize(width: 540, height: 300)

    func testCardHangsBelowTheItemAndCentersOnIt() {
        let button = CGRect(x: 1500, y: 1055, width: 90, height: 25)
        let f = MenuBarAnchor.cardFrame(button: button, size: size, screenFrame: screen, menuBarBottom: menuBarBottom)
        XCTAssertEqual(f.midX, button.midX, accuracy: 0.001)
        XCTAssertEqual(f.maxY, button.minY - MenuBarAnchor.gap, accuracy: 0.001)
        XCTAssertEqual(f.size, size)
    }

    func testCardStaysOnScreenNearTheEdges() {
        let right = MenuBarAnchor.cardFrame(button: CGRect(x: 1850, y: 1055, width: 60, height: 25),
                                            size: size, screenFrame: screen, menuBarBottom: menuBarBottom)
        XCTAssertEqual(right.maxX, screen.maxX - MenuBarAnchor.edgeMargin, accuracy: 0.001)
        let left = MenuBarAnchor.cardFrame(button: CGRect(x: 4, y: 1055, width: 60, height: 25),
                                           size: size, screenFrame: screen, menuBarBottom: menuBarBottom)
        XCTAssertEqual(left.minX, screen.minX + MenuBarAnchor.edgeMargin, accuracy: 0.001)
    }

    func testWithoutAVisibleItemTheCardHangsFromTheTopRight() {
        // The item can be hidden (no room, or a menu-bar manager). A request must still have a place.
        let f = MenuBarAnchor.cardFrame(button: nil, size: size, screenFrame: screen, menuBarBottom: menuBarBottom)
        XCTAssertEqual(f.maxX, screen.maxX - MenuBarAnchor.edgeMargin, accuracy: 0.001)
        XCTAssertEqual(f.maxY, menuBarBottom - MenuBarAnchor.gap, accuracy: 0.001)
    }

    func testACardWiderThanTheScreenStillStartsOnScreen() {
        let narrow = CGRect(x: 0, y: 0, width: 400, height: 800)
        let f = MenuBarAnchor.cardFrame(button: nil, size: size, screenFrame: narrow, menuBarBottom: 775)
        XCTAssertEqual(f.minX, narrow.minX + MenuBarAnchor.edgeMargin, accuracy: 0.001)
    }

    func testAnOffsetDisplayIsRespected() {
        // A monitor to the right of the main one has a non-zero origin.
        let second = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
        let f = MenuBarAnchor.cardFrame(button: CGRect(x: 4300, y: 1415, width: 80, height: 25),
                                        size: size, screenFrame: second, menuBarBottom: 1415)
        XCTAssertGreaterThanOrEqual(f.minX, second.minX)
        XCTAssertLessThanOrEqual(f.maxX, second.maxX)
    }

    // MARK: Model

    @MainActor func testMenuBarCardIsTheExpandedCardWithoutTheIslandBand() {
        let m = IslandModel()
        m.sessions = IslandModel.mockSessions()
        m.mode = .expanded
        XCTAssertEqual(m.size, m.expandedSize)
        XCTAssertEqual(m.menuBarCardSize.width, m.expandedSize.width)
        XCTAssertEqual(m.menuBarCardSize.height, m.expandedSize.height - m.bandHeight)
    }

    @MainActor func testPlacementDefaultsToTheIsland() {
        XCTAssertFalse(IslandModel().usesMenuBarPlacement)
    }
}

final class PillStatusViewTests: XCTestCase {
    func testTheMenuBarItemHasOneFixedWidth() {
        // The number changes ("0", "3", "12"); the item must not resize, or the other menu bar items move.
        // It is a whole number of points, wide enough for the mark and two digits, and compact.
        let w = PillStatusView.fixedWidth
        XCTAssertEqual(w, w.rounded())
        XCTAssertGreaterThan(w, 50)
        XCTAssertLessThan(w, 90)
    }

    /// At launch the status item's window is 0pt tall; the pill must not start out short because of it.
    @MainActor
    func testPillStartsAtFullHeightBeforeItsWindowIsLaidOut() {
        XCTAssertEqual(MenuBarPresence.capsuleHeight(window: 0, menuBar: 30), MenuBarPresence.capsuleHeight(window: 30, menuBar: 30))
        XCTAssertEqual(MenuBarPresence.capsuleHeight(window: 0, menuBar: 0), 23)
        XCTAssertEqual(MenuBarPresence.capsuleHeight(window: 24, menuBar: 30), 20)
    }
}
