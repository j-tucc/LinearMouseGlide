// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit

/// Floating controls to compare scrolling styles in any app. Starts on "As
/// now", so nothing changes until a style is picked.
final class Panel: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let scroller = Scroller()
    private var panel: NSPanel!
    private let styles = NSSegmentedControl(
        labels: ["As now", "Glide", "Trackpad-like"], trackingMode: .selectOne, target: nil, action: nil
    )
    private let distance = NSSlider(value: 40, minValue: 10, maxValue: 120, target: nil, action: nil)
    private let boost = NSSlider(value: 1, minValue: 0, maxValue: 4, target: nil, action: nil)
    private let distanceLabel = NSTextField(labelWithString: "")
    private let boostLabel = NSTextField(labelWithString: "")
    private let flip = NSButton(checkboxWithTitle: "Reverse direction", target: nil, action: nil)
    private let note = NSTextField(labelWithString: "Close this window to go back to normal.")
    private let received = NSTextField(labelWithString: " ")
    private var plainSteps = 0
    private var glideFrames = 0

    func applicationDidFinishLaunching(_: Notification) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 260),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false
        )
        panel.title = "Smooth wheel experiment"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        styles.selectedSegment = 0
        styles.segmentDistribution = .fillEqually
        styles.controlSize = .large
        for control in [styles, distance, boost, flip] as [NSControl] {
            control.target = self
            control.action = #selector(changed)
        }
        flip.state = .off
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 11)

        let stack = NSStackView(views: [styles, received, distanceLabel, distance, boostLabel, boost, flip, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = panel.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            styles.widthAnchor.constraint(equalToConstant: 360),
            distance.widthAnchor.constraint(equalToConstant: 360),
            boost.widthAnchor.constraint(equalToConstant: 360)
        ])
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 16, y: screen.maxY - 16))
        }
        panel.orderFrontRegardless()

        changed()
        if !scroller.startTap() {
            note.stringValue = "macOS didn't allow this to read the wheel (Accessibility permission)."
            styles.isEnabled = false
        }
        watchDelivery()
    }

    /// On "As now", shows what LinearMouse Glide makes of the wheel: listens
    /// after its last tap, where Glide's frames carry its marker.
    private func watchDelivery() {
        guard let tap = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
            callback: { _, _, event, context in
                Unmanaged<Panel>.fromOpaque(context!).takeUnretainedValue().delivered(event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func delivered(_ event: CGEvent) {
        guard styles.selectedSegment == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else {
            return
        }
        if event.getIntegerValueField(.eventSourceUserData) == Scroller.marker {
            glideFrames += 1
        } else if event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 {
            plainSteps += 1
        }
        showDelivery()
    }

    private func showDelivery() {
        received.stringValue = switch (styles.selectedSegment, glideFrames, plainSteps) {
        case (0, 0, 0): "Scroll to see what apps receive now"
        case (0, 0, _): "Apps receive plain jumps: Glide is not acting (\(plainSteps))"
        case (0, _, 0): "Apps receive Glide's smoothed frames (\(glideFrames))"
        case (0, _, _): "Apps receive both: \(glideFrames) Glide frames, \(plainSteps) plain jumps"
        default: " "
        }
    }

    @objc private func changed() {
        let style = Scroller.Style(rawValue: styles.selectedSegment) ?? .asNow
        scroller.reversed = flip.state == .off
        scroller.set(distance: distance.doubleValue, boost: boost.doubleValue)
        scroller.set(style: style)
        distanceLabel.stringValue = "Distance per step: \(Int(distance.doubleValue)) points"
        boostLabel.stringValue = String(format: "Extra distance in fast spins: +%.0f%%", boost.doubleValue * 100)
        showDelivery()
        print("style \(styles.label(forSegment: style.rawValue) ?? "?"), \(distanceLabel.stringValue), "
            + "\(boostLabel.stringValue), reverse direction \(flip.state == .on)")
        for view in [distance, boost] {
            view.isEnabled = style == .trackpad
        }
    }

    func windowWillClose(_: Notification) {
        scroller.set(style: .asNow)
        print("as now: \(plainSteps) plain jumps, \(glideFrames) Glide frames")
        NSApp.terminate(nil)
    }
}

/// Plays recorded spins into a scroll view in a window under the pointer, the
/// way real events arrive, and reports what the scroll view did with them. It
/// stops posting if the pointer leaves the window, so no other app scrolls.
final class SelfTest: NSObject, NSApplicationDelegate {
    private let down: [(time: Double, direction: Double)]
    private let up: [(time: Double, direction: Double)]
    private let scroller = Scroller()
    private var window: NSWindow!
    private let scrollView = NSScrollView()
    private var phases: [String: Int] = [:]
    private var positions: [Double] = []
    private var left = false

    init(down: [(time: Double, direction: Double)], up: [(time: Double, direction: Double)]) {
        self.down = down
        self.up = up
    }

    func applicationDidFinishLaunching(_: Notification) {
        let pointer = NSEvent.mouseLocation
        window = NSWindow(
            contentRect: NSRect(x: pointer.x - 300, y: pointer.y - 200, width: 600, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.level = .screenSaver
        final class Flipped: NSView { override var isFlipped: Bool { true } }
        scrollView.documentView = Flipped(frame: NSRect(x: 0, y: 0, width: 600, height: 60000))
        scrollView.verticalScrollElasticity = .allowed
        scrollView.frame = window.contentView!.bounds
        window.contentView!.addSubview(scrollView)
        window.orderFrontRegardless()

        let frame = window.frame
        scroller.post = { [weak self] event in
            // CGEvent locations count from the top of the main screen.
            let height = CGDisplayBounds(CGMainDisplayID()).height
            guard let self, let at = CGEvent(source: nil)?.location,
                  frame.insetBy(dx: 5, dy: 5).contains(NSPoint(x: at.x, y: height - at.y)) else {
                self?.left = true
                return
            }
            let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
            let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
            if event.type == .scrollWheel {
                phases["\(phase)/\(momentum)", default: 0] += 1
            }
            event.post(tap: .cgSessionEventTap)
        }
        scroller.set(distance: 40, boost: 0)
        scroller.set(style: .trackpad)

        let sampler = Timer(timeInterval: 1 / 120, repeats: true) { [self] _ in
            positions.append(scrollView.contentView.bounds.origin.y)
        }
        RunLoop.main.add(sampler, forMode: .common)
        play(down, from: 30000, name: "down, mid-page") { [self] in
            play(up, from: 0, name: "up, at the top") { NSApp.terminate(nil) }
        }
    }

    private func play(
        _ steps: [(time: Double, direction: Double)], from origin: Double, name: String, then: @escaping () -> Void
    ) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: origin))
        positions = []
        phases = [:]
        // A plain thread: dispatch timers may fire late and bunch steps up.
        let length = steps.last!.time - steps[0].time
        Thread.detachNewThread { [self] in
            let start = ProcessInfo.processInfo.systemUptime + 0.3
            for step in steps {
                let wait = start + step.time - steps[0].time - ProcessInfo.processInfo.systemUptime
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                _ = scroller.step(direction: step.direction)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + length + 1.5) { [self] in
            let seen = phases.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            // Frames that stood still while the page was travelling.
            let moving = positions.drop { $0 == origin }
            let travelled = (positions.last ?? origin) - origin
            let active = moving.prefix { abs($0 - (positions.last ?? 0)) > 2 }
            let still = zip(active, active.dropFirst()).filter { $0 == $1 }.count
            print("\(name): \(steps.count) steps = \(steps.count * 40) pt, page moved \(travelled) pt, "
                + "furthest up \(positions.min() ?? 0), samples standing still \(still)/\(active.count)"
                + (left ? ", STOPPED: pointer left the window" : ""))
            print("  events by phase/momentum: \(seen)")
            then()
        }
    }
}
