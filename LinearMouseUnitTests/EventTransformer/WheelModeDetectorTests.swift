// MIT License
// Copyright (c) 2021-2026 LinearMouse

@testable import LinearMouse
import XCTest

final class WheelModeDetectorTests: XCTestCase {
    private var detector = WheelModeDetector()
    private var now = 0.0

    private func stroke(_ steps: Int, gap: Double, pause: Double = 0.3, isForward: Bool = true) {
        for _ in 0 ..< steps {
            detector.step(at: now, isForward: isForward)
            now += gap
        }
        now += pause
    }

    func testStartsUndecided() {
        XCTAssertNil(detector.mode)
        stroke(2, gap: 0.02)
        stroke(1, gap: 0.02)
        XCTAssertNil(detector.mode)
    }

    func testLongStrokeIsFreeSpinning() {
        stroke(9, gap: 0.03, pause: 0)
        XCTAssertNil(detector.mode)
        stroke(1, gap: 0.03)
        XCTAssertEqual(detector.mode, .freeSpinning)
    }

    func testBriskStrokeThatStopsIsNotched() {
        stroke(5, gap: 0.02)
        stroke(1, gap: 0.02)
        XCTAssertEqual(detector.mode, .notched)
    }

    func testGentleStrokesKeepFreeSpinning() {
        stroke(20, gap: 0.03)
        for _ in 0 ..< 10 {
            stroke(3, gap: 0.045)
        }
        XCTAssertEqual(detector.mode, .freeSpinning)
    }

    func testEvenRelaxedStrokesAreNotched() {
        stroke(20, gap: 0.03)
        for _ in 0 ..< 4 {
            stroke(6, gap: 0.045)
        }
        XCTAssertEqual(detector.mode, .freeSpinning)
        stroke(1, gap: 0.045)
        XCTAssertEqual(detector.mode, .notched)
    }

    func testTurningAroundEndsAStroke() {
        stroke(7, gap: 0.03, pause: 0)
        stroke(7, gap: 0.03, pause: 0, isForward: false)
        XCTAssertNil(detector.mode)
    }

    func testStoppingTheWheelByHandKeepsFreeSpinning() {
        stroke(40, gap: 0.02)
        stroke(7, gap: 0.02)
        stroke(4, gap: 0.02, isForward: false)
        stroke(1, gap: 0.02)
        XCTAssertEqual(detector.mode, .freeSpinning)
    }

    func testFollowsTheSwitchBothWays() {
        stroke(40, gap: 0.02, pause: 2)
        XCTAssertEqual(detector.mode, .freeSpinning)
        stroke(5, gap: 0.02)
        stroke(5, gap: 0.02)
        XCTAssertEqual(detector.mode, .notched)
        stroke(12, gap: 0.02)
        XCTAssertEqual(detector.mode, .freeSpinning)
    }
}
