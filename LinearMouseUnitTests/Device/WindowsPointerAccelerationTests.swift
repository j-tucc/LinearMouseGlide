// MIT License
// Copyright (c) 2021-2026 LinearMouse

@testable import LinearMouse
import XCTest

final class WindowsPointerAccelerationTests: XCTestCase {
    /// How far the pointer moves for one report, joining the curve's points
    /// with straight lines from the origin.
    private func distance(for counts: Double, speed: Int = WindowsPointerAcceleration.defaultSpeed) -> Double {
        var previous = (counts: 0.0, points: 0.0)
        var slope = 0.0
        for point in WindowsPointerAcceleration.curve(speed: speed) {
            slope = (point.points - previous.points) / (point.counts - previous.counts)
            if counts <= point.counts {
                break
            }
            previous = (point.counts, point.points)
        }
        return previous.points + slope * (counts - previous.counts)
    }

    /// Pixels per report on Windows 10 and 11 at 100% scaling and the default speed.
    func testMatchesWindowsAtDefaultSpeed() {
        let expected: [(counts: Double, pixels: Double)] = [
            (1, 0.569), (2, 1.280), (3, 2.136), (4, 2.992), (5, 4.125), (6, 5.425), (8, 8.025), (10, 10.625),
            (12, 13.225), (14, 16.504), (16, 21.877), (20, 32.623), (24, 43.369), (32, 64.860), (48, 107.844),
            (64, 150.828), (100, 247.541), (140, 355.000)
        ]

        for (counts, pixels) in expected {
            XCTAssertEqual(distance(for: counts), pixels, accuracy: max(0.001, pixels * 0.0001), "\(counts) counts")
        }
    }

    /// `EPP` lookup table of Raw Accel, a Windows mouse driver.
    func testMatchesRawAccelLookupTable() {
        let expected = [(1.505035, 0.85549892), (4.375, 3.30972978), (13.51, 15.17478447), (140, 354.7026875)]

        for (counts, pixels) in expected {
            XCTAssertEqual(distance(for: counts), pixels, accuracy: pixels * 0.001)
        }
    }

    func testSpeedScalesTheCurve() {
        for speed in WindowsPointerAcceleration.speedRange {
            for counts in [1.0, 3, 10, 50, 300] {
                let expected = distance(for: counts) * Double(speed) / 10
                XCTAssertEqual(distance(for: counts, speed: speed), expected, accuracy: expected * 0.0005)
            }
        }
    }

    func testSpeedIsClamped() {
        XCTAssertEqual(WindowsPointerAcceleration.curve(speed: 0), WindowsPointerAcceleration.curve(speed: 1))
        XCTAssertEqual(WindowsPointerAcceleration.curve(speed: 21), WindowsPointerAcceleration.curve(speed: 20))
    }
}
