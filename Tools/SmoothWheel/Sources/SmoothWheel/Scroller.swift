// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit
import CoreVideo
import GestureKit

/// Takes physical wheel steps before LinearMouse Glide sees them, and posts
/// continuous scrolling after it. Quitting, or "As now", hands the wheel back.
final class Scroller {
    enum Style: Int {
        case asNow, glide, trackpad
    }

    /// LinearMouse's own marker, so Glide never smooths these again.
    static let marker: Int64 = 0x534D_4F4F_5448

    var post: (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }
    /// Scrolls follow the user's reversed wheel setting in LinearMouse Glide.
    var reversed = true

    private let lock = NSLock()
    private var style = Style.asNow
    private var flywheel = FlywheelEngine()
    private var glide = GlideEngine()
    private var link: CVDisplayLink?
    private var tap: CFMachPort?
    private var remainder = 0.0
    private var seriesOpen = false

    // MARK: Settings

    func set(style new: Style) {
        lock.lock()
        defer { lock.unlock() }
        finish()
        style = new
    }

    func set(distance: Double, boost: Double) {
        lock.lock()
        defer { lock.unlock() }
        flywheel.distance = distance
        flywheel.boost = boost
    }

    /// Closes an open gesture, so no app is left waiting for its end.
    /// Call with `lock` held.
    private func finish() {
        if seriesOpen {
            send(.init(delta: 0, phase: .ended))
        }
        var new = FlywheelEngine()
        new.distance = flywheel.distance
        new.boost = flywheel.boost
        flywheel = new
        glide = GlideEngine()
        remainder = 0
    }

    // MARK: Input

    func startTap() -> Bool {
        tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
            callback: { _, type, event, context in
                let scroller = Unmanaged<Scroller>.fromOpaque(context!).takeUnretainedValue()
                return scroller.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let tap else {
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Returns true when the event was taken over.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }
        // Only plain vertical steps from a physical wheel. Trackpads, side
        // wheels, other apps' events and modifier shortcuts pass untouched.
        let delta = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        guard delta != 0,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
              event.getIntegerValueField(.eventSourceUnixProcessID) == 0,
              event.flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl, .maskShift]) else {
            return false
        }
        return step(direction: (delta > 0) == reversed ? -1 : 1)
    }

    func step(direction: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        // Never swallow a step that no frame would replay.
        guard style != .asNow, startLink() else {
            return false
        }
        switch style {
        case .glide:
            glide.step(direction: direction)
        default:
            flywheel.step(at: Self.now, direction: direction)
        }
        return true
    }

    // MARK: Output

    private func startLink() -> Bool {
        if link == nil {
            CVDisplayLinkCreateWithActiveCGDisplays(&link)
            if let link {
                CVDisplayLinkSetOutputCallback(link, { _, _, _, _, _, context in
                    Unmanaged<Scroller>.fromOpaque(context!).takeUnretainedValue().tick()
                    return kCVReturnSuccess
                }, Unmanaged.passUnretained(self).toOpaque())
            }
        }
        guard let link else {
            return false
        }
        return CVDisplayLinkIsRunning(link) || CVDisplayLinkStart(link) == kCVReturnSuccess
    }

    /// Runs on the display link's thread, once per screen refresh. It keeps
    /// running once started: an idle tick is only this check.
    private func tick() {
        lock.lock()
        defer { lock.unlock() }
        switch style {
        case .asNow:
            break
        case .glide:
            if let delta = glide.frame() {
                sendPlain(delta)
            }
        case .trackpad:
            flywheel.frame(at: Self.now).forEach(send)
        }
    }

    private static var now: Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    private func makeEvent(_ delta: Double) -> CGEvent? {
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0
        )
        event?.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event?.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: delta)
        return event
    }

    /// As Glide posts its frames: continuous, but not part of a gesture.
    private func sendPlain(_ delta: Double) {
        if let event = makeEvent(delta) {
            post(event)
        }
    }

    /// As a trackpad posts while fingers move, with the matching gesture
    /// events that scroll views use for bouncing.
    private func send(_ frame: FlywheelEngine.Frame) {
        // Apps read whole points; carry the rest to the next frame.
        remainder += frame.delta
        let points = remainder.rounded(.towardZero)
        remainder -= points
        guard let event = makeEvent(points) else {
            return
        }
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: points)

        let gesture: CGSGesturePhase = switch frame.phase {
        case .began: .began
        case .changed: .changed
        case .ended: .ended
        }
        if gesture == .began {
            GestureEvent(scrollSource: nil, phase: .mayBegin, deltaX: 0, deltaY: 0)?.send(to: post)
            GestureEvent(scrollSeriesSource: nil, started: true)?.send(to: post)
            seriesOpen = true
        }
        GestureEvent(scrollSource: nil, phase: gesture, deltaX: 0, deltaY: points)?.send(to: post)
        if gesture == .ended {
            GestureEvent(scrollSeriesSource: nil, started: false)?.send(to: post)
            seriesOpen = false
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(gesture.rawValue))
        post(event)
        if frame.phase == .ended {
            remainder = 0
        }
    }
}
