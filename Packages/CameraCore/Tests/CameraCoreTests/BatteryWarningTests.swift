import XCTest
@testable import CameraCore

final class BatteryWarningTests: XCTestCase {
    /// Feeds readings in order and returns what each one announced.
    private func announced(_ readings: [(level: Double, charging: Bool)]) -> [Int?] {
        var warning = BatteryWarning()
        return readings.map { warning.update(level: $0.level, isCharging: $0.charging) }
    }

    private func falling(_ levels: [Double]) -> [Int?] {
        announced(levels.map { (level: $0, charging: false) })
    }

    func testTheLevels() {
        XCTAssertEqual(BatteryWarning.levels, [20, 10])
    }

    func testEachLevelSpeaksOnceOnTheWayDown() {
        XCTAssertEqual(falling([0.5, 0.21, 0.20, 0.19, 0.15, 0.11, 0.10, 0.09, 0.05]),
                       [nil, nil, 20, nil, nil, nil, 10, nil, nil])
    }

    func testAReadingThatWobblesSaysItOnce() {
        XCTAssertEqual(falling([0.3, 0.20, 0.21, 0.20, 0.21, 0.19]), [nil, 20, nil, nil, nil, nil])
    }

    func testTheFirstReadingOnlySetsTheStart() {
        // A camera opened at 15% has nothing to say until 10%, and one opened at 20% nothing about 20%.
        XCTAssertEqual(falling([0.15, 0.14, 0.10]), [nil, nil, 10])
        XCTAssertEqual(falling([0.20, 0.19]), [nil, nil])
        XCTAssertEqual(falling([0.05]), [nil])
    }

    func testAFallPastBothSaysTheLowerOnce() {
        XCTAssertEqual(falling([0.25, 0.08, 0.07]), [nil, 10, nil])
        // 20 counts as said: a climb that stays under 25% and a fall back don't bring it up.
        XCTAssertEqual(falling([0.25, 0.08, 0.22, 0.20]), [nil, 10, nil, nil])
    }

    func testNeverWhileCharging() {
        XCTAssertEqual(announced([(0.3, false), (0.2, true), (0.19, false), (0.10, false)]), [nil, nil, nil, 10])
        XCTAssertEqual(announced([(0.3, true), (0.2, true), (0.1, true)]), [nil, nil, nil])
    }

    func testClimbingClearOfALevelLetsItSpeakAgain() {
        XCTAssertEqual(falling([0.3, 0.2, 0.25, 0.2]), [nil, 20, nil, 20])
        XCTAssertEqual(falling([0.3, 0.2, 0.24, 0.2]), [nil, 20, nil, nil])
    }

    func testUnknownReadingsAreSkipped() {
        // UIDevice says -1 until monitoring has a reading; it is no starting point.
        XCTAssertEqual(falling([-1, 0.20, 0.10]), [nil, nil, 10])
        XCTAssertEqual(falling([0.3, .nan, 0.2]), [nil, nil, 20])
        XCTAssertEqual(falling([0.3, -1, 0.2]), [nil, nil, 20])
    }

    func testARestartKeepsWhatWasSaid() {
        var warning = BatteryWarning()
        XCTAssertNil(warning.update(level: 0.25, isCharging: false))
        XCTAssertEqual(warning.update(level: 0.20, isCharging: false), 20)
        // The gallery covers the camera, the gauge ticks up to 21%, and the camera comes back.
        warning.restart()
        XCTAssertNil(warning.update(level: 0.21, isCharging: false))
        XCTAssertNil(warning.update(level: 0.20, isCharging: false))
        XCTAssertEqual(warning.update(level: 0.10, isCharging: false), 10)
        // Charged clear of a level while away: the first reading only sets the start, then 20% speaks again.
        warning.restart()
        XCTAssertNil(warning.update(level: 0.40, isCharging: false))
        XCTAssertEqual(warning.update(level: 0.20, isCharging: false), 20)
    }

    func testLevelsRoundToTheNearestPercent() {
        // UIDevice gives a Float, and 0.2 as a Float widened to a Double isn't quite 0.2.
        XCTAssertEqual(falling([0.21, Double(Float(0.2))]), [nil, 20])
        XCTAssertEqual(falling([0.21, 0.1999999]), [nil, 20])
        XCTAssertEqual(falling([1.5, 0.2]), [nil, 20])
    }
}
