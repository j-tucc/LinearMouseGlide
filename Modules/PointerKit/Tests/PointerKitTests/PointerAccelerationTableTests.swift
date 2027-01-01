// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation
@testable import PointerKit
import XCTest

final class PointerAccelerationTableTests: XCTestCase {
    private typealias Entry = (acceleration: Double, points: [(x: Double, y: Double)])

    private let curve: [PointerAccelerationTable.Point] = [
        .init(counts: 1.5, points: 0.85),
        .init(counts: 4.375, points: 3.3125),
        .init(counts: 140, points: 355)
    ]

    /// Reads the table like `ACCEL_TABLE` in Apple's IOHIDFamily.
    private func entries(of table: PointerAccelerationTable) -> [Entry] {
        let bytes = [UInt8](table.data)
        var offset = 0
        func read(_ count: Int) -> Int {
            defer { offset += count }
            return bytes[offset ..< offset + count].reduce(0) { $0 << 8 | Int($1) }
        }
        func readFixed() -> Double {
            Double(read(4)) / 65_536
        }

        _ = readFixed()
        XCTAssertEqual(Data(bytes[4 ..< 8]), Data("@200".utf8))
        offset = 8
        let entries: [Entry] = (0 ..< read(2)).map { _ in
            let acceleration = readFixed()
            return (acceleration, (0 ..< read(2)).map { _ in (readFixed(), readFixed()) })
        }
        XCTAssertEqual(offset, bytes.count)
        return entries
    }

    /// Evaluates one entry like `IOHIDTableAcceleration` at the table's resolution.
    private func distance(for counts: Double, in entry: Entry) -> Double {
        var previous = (x: 0.0, y: 0.0)
        var slope = 0.0
        for point in entry.points {
            let current = (x: point.x * PointerAccelerationTable.resolution / 67, y: point.y * 96 / 67)
            slope = (current.y - previous.y) / (current.x - previous.x)
            if counts <= current.x {
                return previous.y + slope * (counts - previous.x)
            }
            previous = current
        }
        return previous.y + slope * (counts - previous.x)
    }

    func testMacOSReproducesTheCurve() {
        let entry = entries(of: PointerAccelerationTable(curve: curve))[0]

        for point in curve {
            XCTAssertEqual(distance(for: point.counts, in: entry), point.points, accuracy: point.points * 0.0001)
        }
        // Halfway through the first line, and past the last point.
        XCTAssertEqual(distance(for: 0.75, in: entry), 0.425, accuracy: 0.0001)
        let lastSlope = (355 - 3.3125) / (140 - 4.375)
        XCTAssertEqual(distance(for: 200, in: entry), 355 + 60 * lastSlope, accuracy: 0.05)
    }

    func testCurveDoesNotDependOnTheAccelerationValue() {
        let entries = entries(of: PointerAccelerationTable(curve: curve))

        XCTAssertEqual(entries.map(\.acceleration), [0, 40])
        XCTAssertTrue(entries[0].points.elementsEqual(entries[1].points, by: ==))
    }

    func testSystemFallbackMatchesAppleTable() throws {
        // `defaultAccelTable` in IOHIDPointerScrollFilter.cpp
        let expected = try XCTUnwrap(Data(base64Encoded: """
        AACAAEAyMDAAAgAAAAAAAQABAAAAAQAAAAEAAAAJAABxOwAAYAAABE7FABCAAAAMAAAAXwAAABbsTwCLAAAAHTsUAJSAAAAidicA\
        lgAAACRidgCWAAAAJgAAAJYAAAAoAAAAlgAA
        """))

        XCTAssertEqual(PointerAccelerationTable.systemFallback.data, expected)
    }
}
