// MIT License
// Copyright (c) 2021-2026 LinearMouse

import CoreVideo
import Defaults
import Foundation
import os.log

/// A port of Mouse Glide 1.2.15's scroll engine.
///
/// Each wheel event adds `speed × max(|pointDelta|, 26)` points to a target,
/// and every display frame emits 13.36% of the remaining distance as a
/// continuous scroll event, until a frame would move 1 point or less.
///
/// Unlike the original, frames are posted with `CGEvent.post` at the same tap
/// location instead of re-using the tap proxy off the tap thread (which
/// crashed Mouse Glide), and every frame posts a fresh copy rather than
/// re-posting one shared event.
///
/// With `trackpadLike`, vertical steps drive a `FlywheelScrollingEngine`
/// instead, and its frames are posted as one trackpad gesture.
///
/// It also fails open: a wheel event is only swallowed when frames can replay
/// it. If no frame follows within `stallTimeout`, the remaining distance is
/// delivered at once; repeated stalls switch to passing wheel events through
/// unsmoothed, probing every `bypassRetryInterval` until frames come back.
final class GlideScrollingEngine {
    static let shared = GlideScrollingEngine()

    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier!, category: "GlideScrollingEngine")

    /// Fraction of the remaining distance emitted per display frame.
    static let easing = 0.1336
    /// Smallest distance, in points, a single wheel event glides.
    static let minimumDelta = 26.0
    /// Gliding stops once a frame would move this many points or fewer.
    static let stopThreshold = 1.0
    /// How far a trackpad-like step goes, compared with a gliding one. Fast
    /// spins double it, so they travel a little further than a glide.
    static let trackpadLikeScale = 0.625

    /// A glide with no frame for this long is flushed and its frame source rebuilt.
    static let stallTimeout: TimeInterval = 0.15
    /// This many stalls within `stallWindow` switch to passing events through.
    static let stallsBeforeBypass = 2
    static let stallWindow: TimeInterval = 30
    /// While passing through, one wheel event this often probes for frames.
    static let bypassRetryInterval: TimeInterval = 5

    private var lock = os_unfair_lock()
    private var template: CGEvent?
    private var horizontal = false
    private var position = 0.0
    private var target = 0.0
    private var lastDelta = 0.0
    /// Active while not idle. What is left of a glide then fades out with it.
    private var flywheel = FlywheelScrollingEngine()
    /// Ends a gesture that a glide took over from; posted before the next frame.
    private var gestureEnd: CGEvent?
    private var enabled = Defaults[.glideEnabled]
    private var lastTickAt: UInt64 = 0
    private var stallTimes: [UInt64] = []
    private var bypassing = false
    private var bypassRetryAt: UInt64 = 0

    /// Guards only the display link reference; never held while starting or
    /// stopping it, since stopping waits for an in-flight frame callback.
    private var linkLock = os_unfair_lock()
    private var displayLink: CVDisplayLink?

    private let watchdogQueue = DispatchQueue(label: "app.linearmouseglide.glide-watchdog", qos: .userInteractive)

    /// Frames are copies of events already addressed by the window server,
    /// re-entering where they were captured, so they keep their target and
    /// never move the cursor. AppKit scrolls and bounces on their phases alone,
    /// without the gesture events that accompany a real trackpad's.
    var post: (CGEvent) -> Void = { $0.post(tap: .cgAnnotatedSessionEventTap) }

    /// Makes sure `tick` runs for every display frame. Tests run it themselves.
    lazy var startsFrames: () -> Bool = { [unowned self] in startDisplayLink() }

    init() {
        Defaults.observe(.glideEnabled, options: []) { [weak self] change in
            self?.setEnabled(change.newValue)
        }
        .tieToLifetime(of: self)
    }

    var isEnabled: Bool {
        withLock { enabled }
    }

    private func setEnabled(_ newValue: Bool) {
        withLock { enabled = newValue }
        if !newValue {
            stop()
        }
    }

    /// False for trackpads and Magic Mouse, which already scroll smoothly.
    static func isWheelStep(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0
            && event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0
            && event.getIntegerValueField(.scrollWheelEventScrollCount) == 0
    }

    /// Returns true when the event was consumed and will be replayed as a glide.
    /// `leftMultiplier` scales leftward horizontal wheel input only.
    /// `trackpadLike` applies to plain vertical input: shortcuts such as
    /// Command-scroll to zoom work in notches, and keep gliding.
    func feed(
        _ event: CGEvent,
        speed: Double,
        reverse: Bool,
        leftMultiplier: Double = 1,
        trackpadLike: Bool = false
    ) -> Bool {
        guard Self.isWheelStep(event) else {
            return false
        }

        var delta = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        var lineField = CGEventField.scrollWheelEventDeltaAxis1
        var isHorizontalInput = false
        if delta == 0 {
            delta = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
            lineField = .scrollWheelEventDeltaAxis2
            isHorizontalInput = true
        }
        guard delta != 0 else {
            return false
        }

        let now = Self.now()
        let passThrough = withLock { () -> Bool in
            guard bypassing else {
                return false
            }
            guard now >= bypassRetryAt else {
                return true
            }
            // Let this one event probe whether frames are back.
            bypassRetryAt = now + Self.nanoseconds(Self.bypassRetryInterval)
            return false
        }
        guard !passThrough else {
            return false
        }

        // Only swallow the event once frames can replay it.
        guard startsFrames() else {
            enterBypass(reason: NSLocalizedString("Glide couldn't start its display timer.", comment: ""))
            return false
        }
        guard let copy = event.copy() else {
            return false
        }

        // Side wheels report left as negative.
        let scale = isHorizontalInput && delta < 0 ? leftMultiplier : 1

        if reverse {
            delta = -delta
            copy.setIntegerValueField(lineField, value: -copy.getIntegerValueField(lineField))
        }
        let clamped = delta > 0 ? max(delta, Self.minimumDelta) : min(delta, -Self.minimumDelta)

        let followsWheel = trackpadLike && !isHorizontalInput
            && event.flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl, .maskShift])

        withLock {
            if followsWheel {
                // What is left of a glide fades out along with the flywheel,
                // unless it went another way.
                if horizontal || (target - position) * clamped < 0 {
                    target = position
                }
                template = copy
                horizontal = false
                lastDelta = 0
                flywheel.step(at: Self.seconds(now), distance: speed * Self.trackpadLikeScale * clamped)
                return
            }
            let wasFollowingWheel = !flywheel.isIdle
            if wasFollowingWheel {
                endFlywheel()
            }

            template = copy
            // Shift turns a vertical wheel sideways, as in the original. Unlike
            // the original, horizontal wheels (tilt or side wheels) also glide
            // sideways instead of being redirected vertically.
            horizontal = isHorizontalInput || event.flags.contains(.maskShift)
            if wasFollowingWheel, horizontal {
                lastDelta = 0
            }
            if clamped * lastDelta <= 0 {
                target = speed * scale * clamped
                position = 0
            } else {
                target += speed * scale * clamped
            }
            lastDelta = clamped
        }

        watchdogQueue.asyncAfter(deadline: .now() + Self.stallTimeout) { [weak self] in
            self?.checkForStall(fedAt: now)
        }
        return true
    }

    func stop() {
        if let link = currentDisplayLink() {
            CVDisplayLinkStop(link)
        }
        let (wasBypassing, gestureEnd) = withLock { () -> (Bool, CGEvent?) in
            let gestureEnd = takeGestureEnd()
            resetGlide()
            let wasBypassing = bypassing
            bypassing = false
            stallTimes.removeAll()
            return (wasBypassing, gestureEnd)
        }
        if let gestureEnd {
            post(gestureEnd)
        }
        if wasBypassing {
            GlideHealth.shared.report(.frames, problem: nil)
        }
    }

    /// Releases the frame source; the next glide creates a fresh one.
    func dropDisplayLink() {
        let old = withLinkLock { () -> CVDisplayLink? in
            let old = displayLink
            displayLink = nil
            return old
        }
        if let old {
            CVDisplayLinkStop(old)
        }
    }

    // MARK: - Watchdog

    /// Runs on the watchdog queue. If no frame has run since the wheel event
    /// was swallowed, deliver its whole remaining distance now.
    private func checkForStall(fedAt: UInt64) {
        let stalled = withLock { () -> (remaining: Double, template: CGEvent, horizontal: Bool, end: CGEvent?)? in
            guard let template, lastTickAt < fedAt else {
                return nil
            }
            let result = (target - position + flywheel.remaining, template, horizontal, takeGestureEnd())
            resetGlide()
            return result
        }
        guard let stalled else {
            return
        }

        if let end = stalled.end {
            post(end)
        }
        if abs(stalled.remaining) >= 1 {
            postFrame(from: stalled.template, step: stalled.remaining, horizontal: stalled.horizontal)
        }
        dropDisplayLink()

        let now = Self.now()
        let window = Self.nanoseconds(Self.stallWindow)
        let stalls = withLock { () -> Int in
            stallTimes = stallTimes.filter { now - $0 < window } + [now]
            return stallTimes.count
        }
        os_log("Glide frames stalled (%d in window); flushed %.1f pt", log: Self.log, type: .error, stalls, stalled.remaining)

        if stalls >= Self.stallsBeforeBypass {
            enterBypass(reason: NSLocalizedString("Glide stopped receiving display frames.", comment: ""))
        } else {
            GlideHealth.shared.count("frameStallsFlushed")
        }
    }

    private func enterBypass(reason: String) {
        let now = Self.now()
        withLock {
            bypassing = true
            bypassRetryAt = now + Self.nanoseconds(Self.bypassRetryInterval)
        }
        GlideHealth.shared.report(.frames, problem: reason)
    }

    // MARK: - Frames

    private func currentDisplayLink() -> CVDisplayLink? {
        withLinkLock { displayLink }
    }

    private func startDisplayLink() -> Bool {
        #if DEBUG
            if GlideFaults.shared.failLink {
                return false
            }
        #endif

        if startOrCreateDisplayLink() {
            return true
        }
        // A link can't be started again once the thread that created it has
        // exited (the tap thread, after macOS removes the tap and it is
        // rebuilt), so replace it before giving up.
        dropDisplayLink()
        return startOrCreateDisplayLink()
    }

    private func startOrCreateDisplayLink() -> Bool {
        var link = currentDisplayLink()
        if link == nil {
            var created: CVDisplayLink?
            guard CVDisplayLinkCreateWithActiveCGDisplays(&created) == kCVReturnSuccess, let created else {
                os_log("Failed to create display link", log: Self.log, type: .error)
                return false
            }
            CVDisplayLinkSetOutputCallback(created, { _, _, _, _, _, context in
                Unmanaged<GlideScrollingEngine>.fromOpaque(context!).takeUnretainedValue().tick()
                return kCVReturnSuccess
            }, Unmanaged.passUnretained(self).toOpaque())
            link = withLinkLock { () -> CVDisplayLink in
                if displayLink == nil {
                    displayLink = created
                }
                return displayLink!
            }
        }

        guard let link else {
            return false
        }
        if !CVDisplayLinkIsRunning(link), CVDisplayLinkStart(link) != kCVReturnSuccess {
            os_log("Failed to start display link", log: Self.log, type: .error)
            return false
        }
        return true
    }

    /// Runs on the display link thread.
    private func tick() {
        #if DEBUG
            if GlideFaults.shared.stallFrames {
                return
            }
        #endif

        if tick(at: Self.now()), let link = currentDisplayLink() {
            CVDisplayLinkStop(link)
            if withLock({ self.template != nil }) {
                CVDisplayLinkStart(link)
            }
        }
    }

    /// Posts one display frame. Returns true when nothing is left to scroll.
    func tick(at now: UInt64) -> Bool {
        var events: [CGEvent] = []
        let (finished, recovered) = withLock { () -> (Bool, Bool) in
            lastTickAt = now
            let recovered = bypassing
            if recovered {
                bypassing = false
                stallTimes.removeAll()
            }

            if let gestureEnd {
                events.append(gestureEnd)
                self.gestureEnd = nil
            }

            let step = (target - position) * Self.easing
            guard let template else {
                return (true, recovered)
            }
            if !flywheel.isIdle {
                let isGliding = abs(step) > Self.stopThreshold
                position = isGliding ? position + step : target
                for frame in flywheel.frame(at: Self.seconds(now), extra: isGliding ? step : 0) {
                    if let event = Self.gestureEvent(from: template, points: frame.delta, phase: frame.phase) {
                        events.append(event)
                    }
                }
            } else {
                if let event = Self.glideEvent(from: template, step: step, horizontal: horizontal) {
                    events.append(event)
                }
                position += step
            }

            // Reset under the lock so input arriving now starts a fresh glide.
            let finished = flywheel.isIdle && abs(step) <= Self.stopThreshold
            if finished {
                resetGlide()
            }
            return (finished, recovered)
        }

        if recovered {
            GlideHealth.shared.report(.frames, problem: nil)
        }
        events.forEach(post)
        return finished
    }

    private func postFrame(from template: CGEvent, step: Double, horizontal: Bool) {
        if let event = Self.glideEvent(from: template, step: step, horizontal: horizontal) {
            post(event)
        }
    }

    private static func glideEvent(from template: CGEvent, step: Double, horizontal: Bool) -> CGEvent? {
        guard let event = template.copy() else {
            return nil
        }
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: horizontal ? 0 : step)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: horizontal ? step : 0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.isLinearMouseSyntheticEvent = true
        return event
    }

    private static func gestureEvent(
        from template: CGEvent,
        points: Double,
        phase: FlywheelScrollingEngine.Phase
    ) -> CGEvent? {
        guard let event = glideEvent(from: template, step: points, horizontal: false) else {
            return nil
        }
        let scrollPhase: CGScrollPhase
        switch phase {
        case .began: scrollPhase = .began
        case .changed: scrollPhase = .changed
        case .ended: scrollPhase = .ended
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(scrollPhase.rawValue))
        // Apps that read lines rather than points expect 10 points a line.
        // Setting lines also sets points, so these go in this order.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(points / 10))
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: points / 10)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: points)
        return event
    }

    // MARK: - Helpers

    /// The event that closes an open gesture, if there is one. Apps would
    /// otherwise wait for its end. Call with `lock` held.
    private func takeGestureEnd() -> CGEvent? {
        defer { gestureEnd = nil }
        guard flywheel.isGestureOpen, let template else {
            return gestureEnd
        }
        return Self.gestureEvent(from: template, points: 0, phase: .ended)
    }

    /// Hands what the flywheel hasn't sent yet to a glide. Call with `lock` held.
    private func endFlywheel() {
        gestureEnd = takeGestureEnd()
        target = target - position + flywheel.remaining
        position = 0
        lastDelta = target
        flywheel = FlywheelScrollingEngine()
    }

    /// Call with `lock` held.
    private func resetGlide() {
        flywheel = FlywheelScrollingEngine()
        template = nil
        position = 0
        target = 0
        lastDelta = 0
    }

    private static func now() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    private static func seconds(_ nanoseconds: UInt64) -> Double {
        Double(nanoseconds) / 1_000_000_000
    }

    private static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        UInt64(seconds * 1_000_000_000)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return body()
    }

    private func withLinkLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&linkLock)
        defer { os_unfair_lock_unlock(&linkLock) }
        return body()
    }
}
