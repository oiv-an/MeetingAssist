import XCTest
import CoreGraphics
@testable import MeetingCore

final class MeetingAppearanceTests: XCTestCase {
    func testRoundTripKeepsModeStyleAndPosition() {
        let suite = "MeetingAppearanceTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MeetingAppearance.load(from: defaults), MeetingAppearance())
        var appearance = MeetingAppearance()
        appearance.mode = .compact; appearance.backgroundOpacity = 0.45
        appearance.fontSize = 21; appearance.showsTranscript = true
        appearance.collapsed = true; appearance.width = 720; appearance.height = 810
        appearance.centerX = -650; appearance.topY = 1400
        appearance.transcriptWidth = 420; appearance.transcriptHeight = 510
        appearance.transcriptCenterX = -1100; appearance.transcriptTopY = 1200
        appearance.save(to: defaults)
        XCTAssertEqual(MeetingAppearance.load(from: defaults), appearance)
        defaults.set(Data("broken".utf8), forKey: MeetingAppearance.defaultsKey)
        XCTAssertEqual(MeetingAppearance.load(from: defaults), MeetingAppearance())
    }

    func testInvalidDimensionsDoNotMakeAnInvisibleWindow() {
        var appearance = MeetingAppearance()
        appearance.width = -.infinity; appearance.height = -1
        appearance.fontSize = 100; appearance.backgroundOpacity = .nan
        appearance.centerX = .nan; appearance.topY = 500
        appearance.transcriptWidth = -1; appearance.transcriptHeight = .infinity
        appearance.transcriptCenterX = 500; appearance.transcriptTopY = .nan
        let value = appearance.normalized
        XCTAssertEqual(value.width, 540); XCTAssertEqual(value.height, 390)
        XCTAssertEqual(value.fontSize, 24); XCTAssertEqual(value.backgroundOpacity, 0.72)
        XCTAssertNil(value.centerX); XCTAssertNil(value.topY)
        XCTAssertEqual(value.transcriptPanelSize, CGSize(width: 300, height: 420))
        XCTAssertNil(value.transcriptCenterX); XCTAssertNil(value.transcriptTopY)
    }

    func testCollapseAndResetPreserveMeetingModeAndPosition() {
        var appearance = MeetingAppearance()
        appearance.mode = .compact; appearance.collapsed = true
        appearance.width = 800; appearance.centerX = 700; appearance.topY = 900
        XCTAssertEqual(appearance.panelSize, CGSize(width: 104, height: 104))
        appearance.collapsed = false
        XCTAssertEqual(appearance.panelSize.width, 800)
        appearance.resetStyle()
        XCTAssertEqual(appearance.mode, .compact)
        XCTAssertEqual(appearance.centerX, 700); XCTAssertEqual(appearance.topY, 900)
        XCTAssertEqual(appearance.width, 540)
    }

    func testPanelIsReachableAfterScreenRemovalIncludingNegativeOrigins() {
        let screen = CGRect(x: -1440, y: 60, width: 1440, height: 840)
        let frame = MeetingAppearance.visibleFrame(size: CGSize(width: 540, height: 570),
            topCenter: CGPoint(x: 2400, y: 1400), screen: screen)
        XCTAssertEqual(frame, CGRect(x: -540, y: 330, width: 540, height: 570))
        let oversized = MeetingAppearance.visibleFrame(size: CGSize(width: 1800, height: 1200),
            topCenter: CGPoint(x: -3000, y: -400), screen: screen)
        XCTAssertEqual(oversized, screen)
    }

    func testLegacyPreferencesKeepUserStyleWhenTranscriptWindowIsAdded() throws {
        let suite = "MeetingAppearanceTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = Data("""
        {"mode":"compact","backgroundOpacity":0.35,"fontSize":19,"showsTranscript":true,
         "collapsed":false,"width":740,"height":760,"centerX":1000,"topY":900}
        """.utf8)
        defaults.set(legacy, forKey: MeetingAppearance.defaultsKey)
        let loaded = MeetingAppearance.load(from: defaults)
        XCTAssertEqual(loaded.mode, .compact)
        XCTAssertEqual(loaded.backgroundOpacity, 0.35)
        XCTAssertEqual(loaded.fontSize, 19)
        XCTAssertTrue(loaded.showsTranscript)
        XCTAssertEqual(loaded.panelSize, CGSize(width: 740, height: 760))
        XCTAssertEqual(loaded.centerX, 1000); XCTAssertEqual(loaded.topY, 900)
        XCTAssertEqual(loaded.transcriptPanelSize, CGSize(width: 380, height: 610))
        XCTAssertNil(loaded.transcriptCenterX)
    }

    func testTranscriptChoosesFreeSideAndStaysReachableOnSmallOrNegativeScreen() {
        let screen = CGRect(x: -1440, y: 60, width: 1440, height: 840)
        let size = CGSize(width: 380, height: 420)
        let leftPanel = CGRect(x: -1400, y: 250, width: 540, height: 570)
        let right = MeetingAppearance.transcriptFrame(size: size, beside: leftPanel, screen: screen)
        XCTAssertEqual(right.minX, leftPanel.maxX + 12)
        XCTAssertEqual(right.maxY, leftPanel.maxY - 150)
        XCTAssertTrue(screen.contains(right)); XCTAssertFalse(right.intersects(leftPanel))
        let rightPanel = CGRect(x: -550, y: 200, width: 540, height: 570)
        let left = MeetingAppearance.transcriptFrame(size: size, beside: rightPanel, screen: screen)
        XCTAssertEqual(left.maxX, rightPanel.minX - 12)
        XCTAssertTrue(screen.contains(left)); XCTAssertFalse(left.intersects(rightPanel))
        let smallScreen = CGRect(x: 0, y: 30, width: 640, height: 450)
        let oversized = MeetingAppearance.transcriptFrame(size: CGSize(width: 900, height: 1000),
            beside: CGRect(x: 0, y: 30, width: 380, height: 390), screen: smallScreen)
        XCTAssertEqual(oversized, smallScreen)
    }
}
