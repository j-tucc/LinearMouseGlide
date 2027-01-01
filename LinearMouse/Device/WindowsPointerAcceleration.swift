// MIT License
// Copyright (c) 2021-2026 LinearMouse

import PointerKit

/// The pointer acceleration Windows applies while "Enhance pointer precision" is on.
///
/// Windows looks up how far the mouse moved in a single report. The time between
/// reports does not matter, so the result depends on the polling rate and DPI of
/// the mouse, just as it does on Windows. Windows scales the result by the
/// scaling of the display, which cancels out in points.
///
/// Based on the analysis of Windows 11 24H2 and 26H1 in
/// https://github.com/junaga/windows-pointer-linux/blob/main/docs/research/windows-11.md
enum WindowsPointerAcceleration {
    /// "Mouse pointer speed" in Windows Settings.
    static let speedRange = 1 ... 20
    static let defaultSpeed = 10

    // Default `SmoothMouseXCurve` and `SmoothMouseYCurve` after the origin, in
    // 16.16 fixed point. Like Windows, stay in fixed point until the end.
    private static let smoothMouseXCurve = [0x6E15, 0x14000, 0x3DC29, 0x280000]
    private static let smoothMouseYCurve = [0x111FD, 0x42400, 0x12FC00, 0x1BBC000]
    private static let countsPerCurveUnit = 0x38000
    private static let displayFactor = (96 << 16) / 120

    static func curve(speed: Int) -> [PointerAccelerationTable.Point] {
        let speedFactor = (speed.clamped(to: speedRange) << 16) / 10
        return zip(smoothMouseXCurve, smoothMouseYCurve).map { x, y in
            PointerAccelerationTable.Point(
                counts: Double((x * countsPerCurveUnit) >> 16) / 65_536,
                points: Double((((y * displayFactor) >> 16) * speedFactor) >> 16) / 65_536
            )
        }
    }
}
