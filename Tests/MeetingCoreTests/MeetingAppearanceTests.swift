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
        let value = appearance.normalized
        XCTAssertEqual(value.width, 540); XCTAssertEqual(value.height, 390)
        XCTAssertEqual(value.fontSize, 24); XCTAssertEqual(value.backgroundOpacity, 0.72)
        XCTAssertNil(value.centerX); XCTAssertNil(value.topY)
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
}
