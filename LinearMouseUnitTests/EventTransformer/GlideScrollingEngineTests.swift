// MIT License
// Copyright (c) 2021-2026 LinearMouse

@testable import LinearMouse
import XCTest

final class GlideScrollingEngineTests: XCTestCase {
    private var engine: GlideScrollingEngine!
    private var posted: [CGEvent] = []
    private var now: UInt64 = 0

    override func setUp() {
        engine = GlideScrollingEngine()
        engine.startsFrames = { true }
        engine.post = { [unowned self] in posted.append($0) }
        posted = []
        now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    private func feed(_ lines: Int32, trackpadLike: Bool, flags: CGEventFlags = []) throws {
        let event = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0
        ))
        event.flags = flags
        XCTAssertTrue(engine.feed(event, speed: 2, reverse: false, trackpadLike: trackpadLike))
    }

    /// Runs display frames, and returns true once nothing is left to scroll.
    @discardableResult
    private func run(frames: Int) -> Bool {
        for _ in 0 ..< frames {
            now += 1_000_000_000 / 120
            if engine.tick(at: now) {
                return true
            }
        }
        return false
    }

    private func phase(_ event: CGEvent) -> Int64 {
        event.getIntegerValueField(.scrollWheelEventScrollPhase)
    }

    private func points(_ event: CGEvent) -> Double {
        event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
    }

    /// Gliding falls short of its target: it stops early, and events drop the
    /// fraction of a point that each frame has.
    private func glideRange(_ target: Double) -> ClosedRange<Double> {
        target - 7 - Double(posted.count) ... target
    }

    func testGlidingHasNoPhases() throws {
        try feed(1, trackpadLike: false)
        XCTAssertTrue(run(frames: 240))

        XCTAssertTrue(posted.allSatisfy { phase($0) == 0 && $0.isLinearMouseSyntheticEvent })
        XCTAssertTrue(glideRange(2 * 26).contains(posted.reduce(0) { $0 + points($1) }))
    }

    func testTrackpadLikeStepIsACompleteGesture() throws {
        try feed(-1, trackpadLike: true)
        XCTAssertTrue(run(frames: 240))

        XCTAssertEqual(posted.first.map(phase), 1)
        XCTAssertEqual(posted.last.map(phase), 4)
        XCTAssertTrue(posted.dropFirst().dropLast().allSatisfy { phase($0) == 2 })
        XCTAssertTrue(posted.allSatisfy {
            $0.isLinearMouseSyntheticEvent && $0.getIntegerValueField(.scrollWheelEventIsContinuous) == 1
        })
        XCTAssertEqual(posted.reduce(0) { $0 + points($1) }, -2 * 0.625 * 26, accuracy: 1)
    }

    func testModifiersKeepGliding() throws {
        try feed(1, trackpadLike: true, flags: .maskCommand)
        XCTAssertTrue(run(frames: 240))

        XCTAssertFalse(posted.isEmpty)
        XCTAssertTrue(posted.allSatisfy { phase($0) == 0 })
    }

    func testGlideTakingOverEndsTheGesture() throws {
        try feed(1, trackpadLike: true)
        run(frames: 4)
        let sent = posted.count
        XCTAssertEqual(posted.last.map(phase), 2)

        try feed(1, trackpadLike: false)
        XCTAssertTrue(run(frames: 240))

        XCTAssertEqual(phase(posted[sent]), 4)
        XCTAssertTrue(posted[(sent + 1)...].allSatisfy { phase($0) == 0 })
        XCTAssertTrue(glideRange((2 * 0.625 + 2) * 26).contains(posted.reduce(0) { $0 + points($1) }))
    }

    func testTrackpadLikeTakingOverKeepsTheRestOfTheGlide() throws {
        try feed(4, trackpadLike: false)
        run(frames: 2)
        try feed(4, trackpadLike: true)
        XCTAssertTrue(run(frames: 240))

        let step = points(try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 4, wheel2: 0, wheel3: 0
        )))
        XCTAssertEqual(posted.last.map(phase), 4)
        XCTAssertEqual(posted.reduce(0) { $0 + points($1) }, (2 + 2 * 0.625) * step, accuracy: 9)
    }

    func testStoppingEndsTheGesture() throws {
        try feed(1, trackpadLike: true)
        run(frames: 4)
        engine.stop()

        XCTAssertEqual(posted.last.map(phase), 4)
        XCTAssertTrue(engine.tick(at: now + 1))
        XCTAssertEqual(posted.filter { phase($0) == 4 }.count, 1)
    }
}
