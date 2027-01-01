// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation

/// Turns the whole steps of a free-spinning wheel back into continuous motion.
///
/// A wheel only reports "one more notch". Instead of animating each step on its
/// own, which pulses, this moves through each step in the time the wheel took
/// for it, so the page moves at the wheel's own speed. It is one step behind the
/// wheel (8-25 ms in a spin), and never travels further than the wheel turned,
/// except for a short fade-out when a spin runs down.
///
/// The whole spin is one gesture, as if fingers stayed on a trackpad. Reporting
/// the run-down as momentum doesn't work: AppKit then ignores the events and
/// plays its own short fade (measured: 756 of 2800 points).
struct FlywheelEngine {
    enum Phase: String {
        case began, changed, ended
    }

    struct Frame {
        var delta: Double
        var phase: Phase
    }

    /// Points per step at low speed.
    var distance = 40.0
    /// Extra distance per step in a fast spin: 1 doubles it.
    var boost = 1.0

    /// Time constant that rounds off speed changes between steps, in seconds.
    static let rounding = 0.022
    /// A step is assumed to take between these, whatever the last gap was.
    static let stepTime = 0.008 ... 0.16
    /// Steps per second at which `boost` starts and is fully applied.
    static let boostRange = 15.0 ... 90.0
    /// Steps before a run can count as a spin; a notched or held wheel stops sooner.
    static let spinSteps = 10
    /// A pause this long ends a gesture that isn't a spin.
    static let liftTime = 0.15

    private enum State { case idle, touching, coasting }

    private var state = State.idle
    private var direction = 0.0
    private var times: [Double] = [] // recent steps of this run
    private var steps = 0

    // The path to follow: a straight line to `goal`, then a fade-out.
    private var path = 0.0
    private var goal = 0.0
    private var speed = 0.0 // points per second along the path
    private var fade = 0.0 // time constant of the fade-out, 0 for none

    // What has been sent: the path after rounding.
    private var position = 0.0
    private var velocity = 0.0
    private var lastFrame = 0.0
    private var fastest = Double.infinity // shortest recent step time in this run
    private var slowest = 0.0 // longest step time since coasting began
    private var restart = false
    private var gestureOpen = false

    var isIdle: Bool { state == .idle && !restart }

    /// Time per step over the last few steps, which evens out the mouse's 8 ms grid.
    private func stepTime(last count: Int) -> Double? {
        guard times.count > 1 else {
            return nil
        }
        let used = min(count, times.count - 1)
        return (times[times.count - 1] - times[times.count - 1 - used]) / Double(used)
    }

    mutating func step(at now: Double, direction newDirection: Double) {
        if newDirection != direction || now - (times.last ?? -.infinity) > 0.4 {
            // Start over, but keep `position` and `velocity` so the page turns
            // around smoothly instead of jerking.
            restart = state != .idle && newDirection != direction
            direction = newDirection
            times = []
            steps = 0
            path = position
            goal = position
            fade = 0
            fastest = .infinity
            slowest = 0
        }
        if state == .idle {
            lastFrame = now
        }
        times.append(now)
        steps += 1
        if times.count > 8 {
            times.removeFirst()
        }

        guard let recent = stepTime(last: 4), let last = stepTime(last: 1) else {
            // A first step: nothing to pace it by, so let the rounding shape it.
            goal += direction * distance
            path = goal
            speed = 0
            if state == .idle { state = .touching }
            return
        }

        // While a spin slows down, each step takes a bit longer than the last.
        let trend = min(max(recent / (previousStepTime ?? recent), 1), 1.25)
        let expected = (max(recent, last > 2 * recent ? last : 0) * trend)
            .clamped(to: Self.stepTime)
        let rate = (1 / recent - Self.boostRange.lowerBound)
            / (Self.boostRange.upperBound - Self.boostRange.lowerBound)
        goal += direction * distance * (1 + boost * rate.clamped(to: 0 ... 1))
        speed = (goal - path) / expected
        if speed * direction < 0 { speed = 0 }
        fade = 0

        updateState(stepTime: recent)
        if state == .coasting {
            fade = 0.8 * expected
        }
    }

    private var previousStepTime: Double? {
        guard times.count > 5 else {
            return nil
        }
        return (times[times.count - 2] - times[times.count - 5]) / 3
    }

    private mutating func updateState(stepTime recent: Double) {
        fastest = min(fastest, recent)
        switch state {
        case .idle:
            state = .touching
        case .touching:
            if steps >= Self.spinSteps, recent > 1.2 * fastest {
                state = .coasting
                slowest = recent
            }
        case .coasting:
            slowest = max(slowest, recent)
            // Spinning up again means a finger is pushing.
            if recent < 0.65 * slowest {
                state = .touching
                fastest = recent
            }
        }
    }

    /// The movement for one display frame, or nil when there is nothing to send.
    mutating func frame(at now: Double) -> [Frame] {
        guard state != .idle else {
            return []
        }
        let dt = (now - lastFrame).clamped(to: 0.001 ... 0.05)
        lastFrame = now

        // Move along the path.
        let left = (goal - path) * direction
        let move = abs(speed) * dt
        if left > 0, move < left {
            path += direction * move
        } else if left > 0 {
            path = goal
        } else if fade > 0 {
            path += speed * dt
            speed *= exp(-dt / fade)
        }

        // Critically damped follow, solved exactly so frame rate doesn't matter.
        let w = 1 / Self.rounding
        let offset = position - path
        let k = velocity + w * offset
        let decay = exp(-w * dt)
        let next = path + (offset + k * dt) * decay
        velocity = (velocity - w * k * dt) * decay
        let delta = next - position
        position = next

        let sinceStep = now - (times.last ?? now)
        let settled = abs(position - path) < 0.3 && abs(velocity) < 15
        let patience = state == .coasting
            ? max(Self.liftTime, 2.2 * (stepTime(last: 1) ?? 0)) : Self.liftTime
        if sinceStep > patience, settled {
            self = finished()
            return [Frame(delta: delta, phase: .ended)]
        }

        var frames: [Frame] = []
        if restart, gestureOpen {
            frames.append(Frame(delta: 0, phase: .ended))
            gestureOpen = false
        }
        restart = false
        frames.append(Frame(delta: delta, phase: gestureOpen ? .changed : .began))
        gestureOpen = true
        return frames
    }

    private func finished() -> FlywheelEngine {
        var new = FlywheelEngine()
        new.distance = distance
        new.boost = boost
        return new
    }
}

/// Glide's own easing (see GlideScrollingEngine), to compare with.
struct GlideEngine {
    var distance = 80.0
    private var target = 0.0
    private var position = 0.0

    mutating func step(direction: Double) {
        if (target - position) * direction < 0 {
            target = 0
            position = 0
        }
        target += direction * distance
    }

    mutating func frame() -> Double? {
        let step = (target - position) * 0.1336
        guard abs(step) > 1 else {
            let moving = target != position
            target = 0
            position = 0
            return moving ? step : nil
        }
        position += step
        return step
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
