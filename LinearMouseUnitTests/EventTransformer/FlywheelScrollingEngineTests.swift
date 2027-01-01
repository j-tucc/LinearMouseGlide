// MIT License
// Copyright (c) 2021-2026 LinearMouse

@testable import LinearMouse
import XCTest

final class FlywheelScrollingEngineTests: XCTestCase {
    private typealias Frame = FlywheelScrollingEngine.Frame

    /// Plays steps, as (seconds, signed distance), at 120 frames per second
    /// until the engine is idle again.
    private func play(_ steps: [(time: Double, distance: Double)]) -> [(time: Double, frame: Frame)] {
        var engine = FlywheelScrollingEngine()
        var frames: [(time: Double, frame: Frame)] = []
        var pending = steps[...]
        var now = 0.0
        while now < 60, !pending.isEmpty || !engine.isIdle {
            now += 1.0 / 120
            while let step = pending.first, step.time <= now {
                engine.step(at: step.time, distance: step.distance)
                pending.removeFirst()
            }
            frames += engine.frame(at: now).map { (now, $0) }
        }
        XCTAssertTrue(engine.isIdle)
        return frames
    }

    /// A spin that slows down, on the 8 ms grid of a wireless mouse.
    private func spin(steps: Int, from first: Double, growth: Double, at start: Double = 0.1) -> [(Double, Double)] {
        var time = start
        var gap = first
        return (0 ..< steps).map { _ in
            defer {
                time += gap
                gap *= growth
            }
            return ((time / 0.008).rounded() * 0.008, 40)
        }
    }

    func testSingleStepIsOneSmallGesture() {
        let frames = play([(0.1, 40)]).map(\.frame)

        XCTAssertEqual(frames.reduce(0) { $0 + $1.delta }, 40, accuracy: 1)
        XCTAssertEqual(frames.first?.phase, .began)
        XCTAssertEqual(frames.last?.phase, .ended)
        XCTAssertTrue(frames.dropFirst().dropLast().allSatisfy { $0.phase == .changed })
        XCTAssertLessThan(frames.map(\.delta).max() ?? 0, 10)
    }

    func testSlowSpinTravelsAsFarAsTheWheel() {
        // Slower than the speed at which steps start to grow.
        let frames = play(spin(steps: 30, from: 0.07, growth: 1.02)).map(\.frame)

        let distance = frames.reduce(0) { $0 + $1.delta }
        XCTAssertGreaterThanOrEqual(distance, 30 * 40 - 1)
        XCTAssertLessThan(distance, 31 * 40)
    }

    func testFastSpinTravelsUpToTwiceAsFar() {
        let frames = play(spin(steps: 100, from: 0.008, growth: 1)).map(\.frame)

        let distance = frames.reduce(0) { $0 + $1.delta }
        XCTAssertGreaterThan(distance, 1.9 * 100 * 40)
        XCTAssertLessThanOrEqual(distance, 2 * 100 * 40 + 40)
    }

    func testSpinMovesEvenlyInOneGesture() {
        let steps = spin(steps: 60, from: 0.016, growth: 1.03)
        let frames = play(steps)

        XCTAssertEqual(frames.filter { $0.frame.phase == .began }.count, 1)
        XCTAssertEqual(frames.filter { $0.frame.phase == .ended }.count, 1)
        XCTAssertTrue(frames.allSatisfy { $0.frame.delta >= 0 })

        // Once up to speed no frame stands out from its neighbours, although
        // most frames near the end have no wheel step of their own.
        let moving = frames.filter { $0.time > 0.3 && $0.time < steps.last!.0 }.map(\.frame.delta)
        XCTAssertGreaterThan(moving.count, 100)
        for (previous, next) in zip(moving, moving.dropFirst()) {
            XCTAssertLessThanOrEqual(abs(next - previous), max(2, 0.25 * previous))
        }
    }

    func testTurningAroundStartsANewGesture() {
        let down = spin(steps: 15, from: 0.02, growth: 1)
        let up = spin(steps: 15, from: 0.02, growth: 1, at: down.last!.0 + 0.03).map { ($0.0, -$0.1) }
        let phases = play(down + up).map(\.frame.phase)

        XCTAssertEqual(phases.filter { $0 == .began }.count, 2)
        XCTAssertEqual(phases.filter { $0 == .ended }.count, 2)
        for (previous, next) in zip(phases, phases.dropFirst()) {
            XCTAssertEqual(next == .began, previous == .ended)
        }
    }

    func testEveryGestureOnlyMovesOneWay() {
        // Fast enough that the page is still moving down when the wheel turns.
        let down = spin(steps: 40, from: 0.01, growth: 1)
        let up = spin(steps: 40, from: 0.01, growth: 1, at: down.last!.0 + 0.03).map { ($0.0, -$0.1) }
        let frames = play(down + up).map(\.frame)

        var gestures: [[Double]] = []
        for frame in frames {
            if frame.phase == .began {
                gestures.append([])
            }
            gestures[gestures.count - 1].append(frame.delta)
        }
        XCTAssertEqual(gestures.count, 2)
        XCTAssertTrue(gestures[0].allSatisfy { $0 >= 0 })
        XCTAssertTrue(gestures[1].allSatisfy { $0 <= 0 })
        XCTAssertLessThan(gestures[1].first ?? 0, 0)
    }

    func testStepsReportedTogetherStayFinite() {
        let frames = play([(0.1, 40), (0.1, 40), (0.1, 40)]).map(\.frame)

        XCTAssertTrue(frames.allSatisfy(\.delta.isFinite))
        XCTAssertLessThanOrEqual(frames.reduce(0) { $0 + $1.delta }, 240)
    }
}
