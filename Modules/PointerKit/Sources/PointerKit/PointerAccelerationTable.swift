// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation

/// A pointer acceleration curve in the format of the `HIDPointerAccelerationTable`
/// property.
///
/// macOS evaluates the curve in its HID event system, once for each report the
/// device sends. It looks up the length of the report's movement and joins the
/// points with straight lines, starting at the origin and extending the last
/// line.
public struct PointerAccelerationTable: Equatable {
    public struct Point: Equatable {
        /// Distance reported by the device in one report.
        public let counts: Double
        /// Distance the pointer moves on the screen for that report.
        public let points: Double

        public init(counts: Double, points: Double) {
            self.counts = counts
            self.points = points
        }
    }

    /// The resolution the device must have for `Point.counts` to be right.
    static let resolution = 400.0

    /// The table macOS falls back to for a device that does not come with one.
    /// Properties cannot be removed from a device, so this is what takes the
    /// place of a custom table on such a device.
    static let systemFallback = Self(entries: [
        (0, [(0x10000, 0x10000)]),
        (0x10000, [
            (0x713B, 0x6000), (0x44EC5, 0x108000), (0xC0000, 0x5F0000),
            (0x16EC4F, 0x8B0000), (0x1D3B14, 0x948000), (0x227627, 0x960000),
            (0x246276, 0x960000), (0x260000, 0x960000), (0x280000, 0x960000)
        ])
    ])

    private static let framesPerSecond = 67.0
    private static let pointsPerInch = 96.0

    let data: Data

    /// - Parameter curve: The points after the origin, in ascending order.
    public init(curve: [Point]) {
        precondition(
            !curve.isEmpty && zip([.init(counts: 0, points: 0)] + curve, curve).allSatisfy { $0.counts < $1.counts },
            "An acceleration curve needs points in ascending order after the origin"
        )

        let points = curve.map {
            (
                x: Int32(($0.counts * Self.framesPerSecond / Self.resolution * 65_536).rounded()),
                y: Int32(($0.points * Self.framesPerSecond / Self.pointsPerInch * 65_536).rounded())
            )
        }
        // macOS blends the entries around the current pointer acceleration
        // value. Two identical entries spanning the whole range make the curve
        // independent of that value, which System Settings can change any time.
        self.init(entries: [(0, points), (40 << 16, points)])
    }

    private init(entries: [(acceleration: Int32, points: [(x: Int32, y: Int32)])]) {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
        }

        append(0x8000 as Int32)
        data.append(contentsOf: "@200".utf8)
        append(UInt16(entries.count))
        for entry in entries {
            append(entry.acceleration)
            append(UInt16(entry.points.count))
            for point in entry.points {
                append(point.x)
                append(point.y)
            }
        }
        self.data = data
    }
}
