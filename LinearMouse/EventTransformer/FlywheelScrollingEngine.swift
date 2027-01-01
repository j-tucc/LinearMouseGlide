// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation

/// Turns the whole steps of a free-spinning wheel back into continuous motion.
///
/// Such a wheel still only reports "one more step". Easing every step on its
/// own, as Glide does for notches, pulses. This moves through each step in the
/// time the wheel took for it instead, so the page moves at the wheel's speed.
/// It runs one step behind the wheel, and apart from a short fade-out when a
/// spin runs down it never travels further than the wheel turned.
///
/// The whole spin is one scroll gesture, as if fingers stayed on a trackpad.
/// Reporting the run-down as momentum doesn't work: AppKit then ignores the
/// deltas and plays its own, much shorter fade. Turning around starts another
/// gesture, which never begins with movement left over from the old direction:
/// browsers choose what a gesture scrolls by how it begins, so at the end of a
/// page the whole spin back would be lost.
struct FlywheelScrollingEngine {
    enum Phase {
        case began, changed, ended
    }

    struct Frame: Equatable {
        /// Whole points, as apps read them. The rest carries over.
        var delta: Double
        var phase: Phase
    }

    /// Time constant that rounds off speed changes between steps, in seconds.
    private static let rounding = 0.022
    /// A step is assumed to take between these, whatever the last gap was.
    private static let stepTimeRange = 0.008 ... 0.16
    /// Steps per second between which a step grows to twice its distance.
    private static let boostRange = 15.0 ... 90.0
    /// Steps before a run can count as a spin that is running down.
    private static let spinSteps = 10
    /// The gesture ends after a pause this long, in seconds.
    private static let liftTime = 0.15
    /// A step this long after the last one starts a new run, in seconds.
    private static let runGap = 0.4

    private enum State { case idle, pushed, coasting }

    private var state = State.idle
    private var direction = 0.0
    private var times: [Double] = [] // recent steps of this run
    private var steps = 0
    private var fastest = Double.infinity // shortest step time while pushed
    private var slowest = 0.0 // longest step time while coasting

    // The path to follow: a straight line to `goal`, then a fade-out.
    private var path = 0.0
    private var goal = 0.0
    private var speed = 0.0 // points per second along the path
    private var fade = 0.0 // time constant of the fade-out, 0 for none

    // What has been sent: the path, rounded off.
    private var position = 0.0
    private var velocity = 0.0
    private var remainder = 0.0
    private var lastFrame = 0.0

    private var gestureDirection = 0.0
    private(set) var isGestureOpen = false

    var isIdle: Bool {
        state == .idle
    }

    /// Distance the wheel has turned that hasn't been sent yet.
    var remaining: Double {
        isIdle ? 0 : goal - position + remainder
    }

    /// Takes one wheel step. `distance` is signed, in points, at low speed.
    mutating func step(at now: Double, distance: Double) {
        let newDirection = distance < 0 ? -1.0 : 1.0
        if newDirection != direction || now - (times.last ?? now) > Self.runGap {
            // Keep `position` and `velocity`, so turning around isn't a jerk.
            direction = newDirection
            times = []
            steps = 0
            path = position
            goal = position
            fade = 0
            fastest = .infinity
            slowest = 0
        }
        if isIdle {
            state = .pushed
            lastFrame = now
        }
        times.append(now)
        steps += 1
        if times.count > 8 {
            times.removeFirst()
        }

        guard let recent = stepTime(last: 4), let last = stepTime(last: 1) else {
            // Nothing to pace a first step by, so let the rounding shape it.
            goal += distance
            path = goal
            speed = 0
            return
        }

        // While a spin slows down, each step takes a bit longer than the last.
        let trend = (recent / (previousStepTime ?? recent)).clamped(to: 1 ... 1.25)
        let expected = (max(recent, last > 2 * recent ? last : 0) * trend).clamped(to: Self.stepTimeRange)
        let boost = (1 / recent - Self.boostRange.lowerBound)
            / (Self.boostRange.upperBound - Self.boostRange.lowerBound)
        goal += distance * (1 + boost.clamped(to: 0 ... 1))
        speed = (goal - path) / expected
        if speed * direction < 0 {
            speed = 0
        }
        updateState(stepTime: recent)
        fade = state == .coasting ? 0.8 * expected : 0
    }

    /// The events for one display frame. `extra` is distance to add to it.
    mutating func frame(at now: Double, extra: Double = 0) -> [Frame] {
        guard !isIdle else {
            return []
        }
        let elapsed = (now - lastFrame).clamped(to: 0.001 ... 0.05)
        lastFrame = now
        remainder += advance(by: elapsed) + extra
        let points = remainder.rounded(.towardZero)
        remainder -= points

        var frames: [Frame] = []
        if isGestureOpen, points * gestureDirection < 0 {
            frames.append(Frame(delta: 0, phase: .ended))
            isGestureOpen = false
        }

        let settled = abs(position - path) < 0.3 && abs(velocity) < 15
        let patience = state == .coasting ? max(Self.liftTime, 2.2 * (stepTime(last: 1) ?? 0)) : Self.liftTime
        if settled, now - (times.last ?? now) > patience {
            if isGestureOpen {
                frames.append(Frame(delta: points, phase: .ended))
            }
            self = Self()
        } else if points != 0 {
            frames.append(Frame(delta: points, phase: isGestureOpen ? .changed : .began))
            gestureDirection = points
            isGestureOpen = true
        }
        return frames
    }

    /// Moves along the path and returns the distance covered.
    private mutating func advance(by elapsed: Double) -> Double {
        let left = (goal - path) * direction
        let move = abs(speed) * elapsed
        if left > 0 {
            path = move < left ? path + direction * move : goal
        } else if fade > 0 {
            path += speed * elapsed
            speed *= exp(-elapsed / fade)
        }

        // Critically damped, solved exactly so the frame rate doesn't matter.
        let stiffness = 1 / Self.rounding
        let offset = position - path
        let pull = velocity + stiffness * offset
        let decay = exp(-stiffness * elapsed)
        let next = path + (offset + pull * elapsed) * decay
        velocity = (velocity - stiffness * pull * elapsed) * decay
        defer { position = next }
        return next - position
    }

    /// Time per step over the last few steps. Averaging hides the coarse
    /// timing of wireless mice (8 ms steps on a Keychron M6).
    private func stepTime(last count: Int) -> Double? {
        guard times.count > 1 else {
            return nil
        }
        let used = min(count, times.count - 1)
        return max(times[times.count - 1] - times[times.count - 1 - used], 0.001) / Double(used)
    }

    private var previousStepTime: Double? {
        guard times.count > 5 else {
            return nil
        }
        return max(times[times.count - 2] - times[times.count - 5], 0.001) / 3
    }

    private mutating func updateState(stepTime recent: Double) {
        fastest = min(fastest, recent)
        if state == .pushed, steps >= Self.spinSteps, recent > 1.2 * fastest {
            state = .coasting
            slowest = recent
        } else if state == .coasting {
            slowest = max(slowest, recent)
            // Spinning up again means a finger is pushing.
            if recent < 0.65 * slowest {
                state = .pushed
                fastest = recent
            }
        }
    }
}
