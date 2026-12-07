import XCTest
import CoreGraphics
import ImageIO
@testable import Triage

@MainActor
final class IslandMeasureTests: XCTestCase {
    private func fixture(_ name: String) throws -> CGImage {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
    }

    /// Real capture of the system island while Music is playing (about 136pt wide).
    func testMeasuresRealMusicActivity() throws {
        let w = try XCTUnwrap(SystemIslandMeasure.width(in: try fixture("island_music.png"), scale: 2))
        XCTAssertEqual(w, 136, accuracy: 10)
    }

    /// Synthetic: a black rounded pill of known width on a bright background.
    private func pillImage(widthPt: CGFloat, background: CGFloat, scale: CGFloat = 2) -> CGImage {
        let wPx = Int(600 * scale), hPx = Int(48 * scale)
        let ctx = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: background, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: wPx, height: hPx))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        // CG origin is bottom-left; the island spans 4...42pt from the top.
        let rect = CGRect(x: (600 - widthPt) / 2 * scale, y: (48 - 42) * scale, width: widthPt * scale, height: 38 * scale)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 19 * scale, cornerHeight: 19 * scale, transform: nil))
        ctx.fillPath()
        return ctx.makeImage()!
    }

    func testMeasuresSyntheticPillsAcrossWidths() throws {
        for width in [59.0, 136, 220] as [CGFloat] {
            let w = try XCTUnwrap(SystemIslandMeasure.width(in: pillImage(widthPt: width, background: 0.7), scale: 2))
            XCTAssertEqual(w, width, accuracy: 8, "width \(width)")
        }
    }

    func testMeasuresTheIslandsTopEdge() throws {
        // The synthetic island spans 4...42pt from the top, below a lighter menu bar.
        let top = try XCTUnwrap(SystemIslandMeasure.top(in: pillImage(widthPt: 136, background: 0.7), scale: 2))
        XCTAssertEqual(top, 4, accuracy: 0.5)
        // A wallpaper as dark as the island gives no edge: no reading, rather than a wrong one.
        XCTAssertNil(SystemIslandMeasure.top(in: pillImage(widthPt: 136, background: 0), scale: 2))
    }

    func testRealCapturesGiveTheIdleIslandALowerTopThanALiveActivity() throws {
        let idle = try XCTUnwrap(SystemIslandMeasure.top(in: fixture("island_idle_dark.png"), scale: 2))
        let music = try XCTUnwrap(SystemIslandMeasure.top(in: fixture("island_music.png"), scale: 2))
        XCTAssertEqual(idle, 8.5, accuracy: 0.5)                       // pixel row 17
        XCTAssertEqual(music, IslandModel.baseTopInset, accuracy: 0.5)  // pixel row 13, the band's top
    }

    func testPillTopFollowsTheIslandAfterTwoAgreeingReadings() {
        let m = IslandModel()
        XCTAssertEqual(m.pillTopTrim, 0)                              // no reading: the Live Activity size
        m.ingestIslandTop(8.4)
        XCTAssertEqual(m.pillTopTrim, 0)                              // one reading isn't enough
        m.ingestIslandTop(8.6)
        XCTAssertEqual(m.measuredIslandTop, 8.5)
        XCTAssertEqual(m.pillTopTrim, 8.5 - IslandModel.baseTopInset)
        m.ingestIslandTop(nil)
        XCTAssertEqual(m.measuredIslandTop, 8.5)                      // unreadable frames change nothing
        m.ingestIslandTop(6.5); m.ingestIslandTop(6.5)
        XCTAssertEqual(m.pillTopTrim, 0)
        m.ingestIslandTop(2)
        m.ingestIslandTop(2)
        XCTAssertEqual(m.pillTopTrim, 0)                              // never taller than the band
    }

    func testNearBlackBackgroundStillMeasures() throws {
        // The old brightness-based search gave up here; finding the island's own black edge does not.
        let w = try XCTUnwrap(SystemIslandMeasure.width(in: pillImage(widthPt: 136, background: 0.02), scale: 2))
        XCTAssertEqual(w, 136, accuracy: 8)
    }

    func testCenterReserveByMode() {
        let m = IslandModel()
        m.geometry = IslandGeometry(cutout: CGRect(x: 838.5, y: 1093, width: 59, height: 40),
                                    screenFrame: CGRect(x: 0, y: 0, width: 1736, height: 1133), isPhysical: true)
        m.pillWidthMode = .compact
        XCTAssertEqual(m.centerReserve, 69)
        m.pillWidthMode = .wide
        XCTAssertEqual(m.centerReserve, 150)
        m.pillWidthMode = .auto
        XCTAssertEqual(m.centerReserve, 150)            // no reading yet -> safe fallback
        m.measuredIslandWidth = 59
        XCTAssertEqual(m.centerReserve, 75)             // idle island: hugs it
        m.measuredIslandWidth = 136
        XCTAssertEqual(m.centerReserve, 152)            // Live Activity: widens
    }

    func testYieldHidesPill() {
        let m = IslandModel()
        m.geometry = IslandGeometry(cutout: CGRect(x: 838.5, y: 1093, width: 59, height: 40),
                                    screenFrame: CGRect(x: 0, y: 0, width: 1736, height: 1133), isPhysical: true)
        m.sessions = IslandModel.mockSessions()
        XCTAssertNotEqual(m.size, .zero)
        m.yielding = true
        XCTAssertEqual(m.size, .zero)
    }

    func testOnlyTheStatusPillTriggersHover() {
        let m = IslandModel()
        m.geometry = IslandGeometry(cutout: CGRect(x: 838.5, y: 1093, width: 59, height: 40),
                                    screenFrame: CGRect(x: 0, y: 0, width: 1736, height: 1133), isPhysical: true)
        m.sessions = IslandModel.mockSessions()
        m.pillWidthMode = .wide
        let w = m.size.width
        let rect = CGRect(x: 868 - w / 2, y: 1133 - 4 - m.size.height, width: w, height: m.size.height)
        let y = rect.midY
        XCTAssertFalse(m.hoverHit(CGPoint(x: 868, y: y), in: rect))          // over the hardware island
        XCTAssertFalse(m.hoverHit(CGPoint(x: 868 - 60, y: y), in: rect))     // still inside the reserved middle
        XCTAssertTrue(m.hoverHit(CGPoint(x: 868 - 120, y: y), in: rect))     // the status pill
        XCTAssertFalse(m.hoverHit(CGPoint(x: 868 + 120, y: y), in: rect))    // clear space on the right
        m.mode = .expanded                                                    // once open, the whole card counts
        XCTAssertTrue(m.hoverHit(CGPoint(x: 868, y: y), in: rect))
    }

    func testHoverFollowsPillSide() {
        let m = IslandModel()
        m.geometry = IslandGeometry(cutout: CGRect(x: 838.5, y: 1093, width: 59, height: 40),
                                    screenFrame: CGRect(x: 0, y: 0, width: 1736, height: 1133), isPhysical: true)
        m.sessions = IslandModel.mockSessions()
        m.pillWidthMode = .wide
        let w = m.size.width
        let rect = CGRect(x: 868 - w / 2, y: 1133 - 4 - m.size.height, width: w, height: m.size.height)
        let y = rect.midY
        m.pillSide = .right
        XCTAssertTrue(m.hoverHit(CGPoint(x: 868 + 120, y: y), in: rect))
        XCTAssertFalse(m.hoverHit(CGPoint(x: 868 - 120, y: y), in: rect))
        XCTAssertFalse(m.hoverHit(CGPoint(x: 868 + 60, y: y), in: rect))     // reserved middle
        m.pillSide = .left
        XCTAssertTrue(m.hoverHit(CGPoint(x: 868 - 120, y: y), in: rect))
    }

    func testNudgeMovesThePillWithoutResizingIt() {
        let m = IslandModel()
        m.geometry = IslandGeometry(cutout: CGRect(x: 838.5, y: 1093, width: 59, height: 40),
                                    screenFrame: CGRect(x: 0, y: 0, width: 1736, height: 1133), isPhysical: true)
        m.sessions = IslandModel.mockSessions()
        let height = m.size.height
        let base = m.topInset
        m.pillNudge = 0.5
        XCTAssertEqual(m.topInset, base - 0.5)
        XCTAssertEqual(m.size.height, height)
        m.pillNudge = 1
        XCTAssertEqual(m.topInset, base - 1)
        XCTAssertEqual(m.size.height, height)
    }

    /// Real captures from a dark blue wallpaper (the old brightness-based edge search found nothing here).
    func testDarkWallpaperIdleIsland() throws {
        let w = try XCTUnwrap(SystemIslandMeasure.width(in: try fixture("island_idle_dark.png"), scale: 2))
        XCTAssertEqual(w, 58, accuracy: 8)
    }

    /// Live Activity with album art and a waveform: the art must not be mistaken for the island's edge.
    func testDarkWallpaperActiveIslandWithArt() throws {
        let w = try XCTUnwrap(SystemIslandMeasure.width(in: try fixture("island_active_dark.png"), scale: 2))
        XCTAssertEqual(w, 137, accuracy: 8)
    }

    func testAllBlackStripGivesNoReading() throws {
        let ctx = CGContext(data: nil, width: 1200, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 96))
        XCTAssertNil(SystemIslandMeasure.width(in: ctx.makeImage()!, scale: 2))
    }

    private func autoModel(islandWidth: CGFloat) -> IslandModel {
        let m = IslandModel()
        m.geometry = IslandGeometry(cutout: CGRect(x: 838.5, y: 1093, width: 59, height: 40),
                                    screenFrame: CGRect(x: 0, y: 0, width: 1736, height: 1133), isPhysical: true)
        m.pillWidthMode = .auto
        m.ingestIslandReading(islandWidth)
        return m
    }

    /// Real captures: icons revealed to the left of the island vs. a clean menu bar.
    func testMenuIconsAreDetectedUnderThePill() throws {
        let busy = autoModel(islandWidth: 137)
        let busyEdges = SystemIslandMeasure.iconEdgeCount(in: try fixture("island_active_dark.png"), scale: 2,
                                                          region: busy.pillRectInStrip(stripWidth: 600))
        XCTAssertGreaterThanOrEqual(busyEdges, IslandModel.iconEdgeThreshold)

        let clean = autoModel(islandWidth: 58)
        let cleanEdges = SystemIslandMeasure.iconEdgeCount(in: try fixture("island_idle_dark.png"), scale: 2,
                                                           region: clean.pillRectInStrip(stripWidth: 600))
        XCTAssertLessThan(cleanEdges, IslandModel.iconEdgeThreshold)
    }

    func testPillHidesAndReturnsWithTwoAgreeingSamples() {
        let m = autoModel(islandWidth: 58)
        m.sessions = IslandModel.mockSessions()
        XCTAssertNotEqual(m.size, .zero)
        m.ingestIconEdges(300)
        XCTAssertNotEqual(m.size, .zero)                 // one sample isn't enough
        m.ingestIconEdges(300)
        XCTAssertEqual(m.size, .zero)                    // icons are there: step aside
        m.ingestIconEdges(0)
        XCTAssertEqual(m.size, .zero)
        m.ingestIconEdges(0)
        XCTAssertNotEqual(m.size, .zero)                 // gone: pill comes back
    }

    func testPillRectFollowsSideAndReserve() {
        let m = autoModel(islandWidth: 58)               // reserve 74
        XCTAssertEqual(m.pillRectInStrip(stripWidth: 600).minX, 300 - 37 - IslandModel.wing)
        m.pillSide = .right
        XCTAssertEqual(m.pillRectInStrip(stripWidth: 600).minX, 300 + 37)
    }
}
