// MIT License
// Copyright (c) 2021-2026 LinearMouse

// Wheel mode recorder: an investigation tool, not part of the app.
//
//   wheel-recorder probe [seconds]           which interfaces open, and how many reports each sends
//   wheel-recorder record <script> <out>     guided, labelled recording (see `scripts` below)
//   wheel-recorder watch <out>               small panel to label the mode during normal use
//
// It answers whether a mouse whose wheel can be switched between notched and
// free-spinning says so over HID, and records the wheel input to compare.
//
// Listen only: it never sends an output report, never reads or writes a
// feature report, and never changes or blocks an event. Keyboard reports are
// logged as a count of pressed keys, never as which keys.

import AppKit
import Foundation
import IOKit.hid

// MARK: - Guided scripts

enum WheelMode: String {
    case notched, smooth, switching, off
}

struct Step {
    var mode: WheelMode
    var kind: String
    var text: String
}

private func notched(_ kind: String, _ text: String) -> Step {
    Step(mode: .notched, kind: kind, text: "NOTCHED\n" + text)
}

private func smooth(_ kind: String, _ text: String) -> Step {
    Step(mode: .smooth, kind: kind, text: "SMOOTH\n" + text)
}

private func toggle(to mode: WheelMode) -> Step {
    Step(
        mode: .switching, kind: "to-\(mode.rawValue)",
        text: "Take your finger off the wheel, then press the\nwheel-mode button once → \(mode.rawValue.uppercased())"
    )
}

private let slowDown = "Scroll DOWN slowly, about 10 small steps"
private let slowUp = "Scroll UP slowly, about 10 small steps"
private let readDown = "Scroll DOWN as if reading a page, for about 5 seconds"
private let readUp = "Scroll UP as if reading a page, for about 5 seconds"
private let fastDown = "Scroll DOWN fast: 4 hard flicks, letting the wheel stop each time"
private let fastUp = "Scroll UP fast: 4 hard flicks, letting the wheel stop each time"
private let mixed = "Scroll however you like, both directions, for about 8 seconds"

let scripts: [String: [Step]] = [
    // Used to design the detector.
    "design": [
        notched("idle", "Make sure the wheel is in notched mode.\nThen leave the mouse alone for 3 seconds"),
        notched("slow-down", slowDown), notched("slow-up", slowUp),
        notched("read-down", readDown), notched("read-up", readUp),
        notched("fast-down", fastDown), notched("fast-up", fastUp),
        toggle(to: .smooth),
        smooth("slow-down", slowDown), smooth("slow-up", slowUp),
        smooth("read-down", readDown), smooth("read-up", readUp),
        smooth("fast-down", fastDown), smooth("fast-up", fastUp),
        toggle(to: .notched), notched("mixed", mixed),
        toggle(to: .smooth), smooth("mixed", mixed),
        toggle(to: .notched)
    ],
    // Used only to measure it. Different order, more switches.
    "test": [
        notched("idle", "Make sure the wheel is in notched mode.\nThen leave the mouse alone for 3 seconds"),
        notched("read-down", readDown),
        toggle(to: .smooth), smooth("slow-down", slowDown), smooth("read-up", readUp),
        toggle(to: .notched), notched("slow-up", slowUp), notched("fast-down", fastDown),
        toggle(to: .smooth), smooth("fast-up", fastUp),
        toggle(to: .notched), notched("mixed", mixed),
        toggle(to: .smooth), smooth("mixed", mixed),
        toggle(to: .notched), notched("slow-down", slowDown), notched("read-up", readUp),
        toggle(to: .smooth), smooth("slow-up", slowUp), smooth("fast-down", fastDown),
        toggle(to: .notched), notched("fast-up", fastUp),
        toggle(to: .smooth), smooth("read-down", readDown),
        toggle(to: .notched)
    ],
    // Does the mouse say anything about the mode when it connects?
    "reconnect": [
        notched("read-down", readDown),
        Step(mode: .off, kind: "power-off", text: "Turn the mouse OFF with the switch underneath.\nPress the SPACE BAR to continue"),
        Step(mode: .off, kind: "toggle-while-off", text: "While it's off, press the wheel-mode button\nonce → SMOOTH. Then press SPACE"),
        smooth("power-on", "Turn the mouse back ON, wait until the\npointer moves, then press SPACE"),
        smooth("read-down", readDown),
        Step(mode: .off, kind: "power-off", text: "Turn the mouse OFF again. Press SPACE"),
        Step(mode: .off, kind: "toggle-while-off", text: "While it's off, press the wheel-mode button\nonce → NOTCHED. Then press SPACE"),
        notched("power-on", "Turn the mouse back ON, wait until the\npointer moves, then press SPACE"),
        notched("read-down", readDown)
    ],
    // Short pass for another connection (Bluetooth or cable).
    "short": [
        notched("read-down", readDown), notched("fast-up", fastUp), notched("slow-down", slowDown),
        toggle(to: .smooth),
        smooth("read-down", readDown), smooth("fast-up", fastUp), smooth("slow-down", slowDown),
        toggle(to: .notched), notched("mixed", mixed),
        toggle(to: .smooth), smooth("mixed", mixed),
        toggle(to: .notched)
    ]
]

// MARK: - Output

final class Log {
    private let handle: FileHandle?
    private let start = mach_absolute_time()
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    init(path: String?) {
        if let path {
            FileManager.default.createFile(atPath: path, contents: nil)
            handle = FileHandle(forWritingAtPath: path)
        } else {
            handle = nil
        }
    }

    /// Milliseconds since the recording started.
    func ms(_ machTime: UInt64) -> Double {
        let delta = Double(Int64(bitPattern: machTime &- start))
        return (delta * Double(timebase.numer) / Double(timebase.denom) / 1000).rounded() / 1000
    }

    var now: Double { ms(mach_absolute_time()) }

    func write(_ record: [String: Any]) {
        guard let handle, let data = try? JSONSerialization.data(withJSONObject: record, options: .sortedKeys) else {
            return
        }
        handle.write(data + Data("\n".utf8))
    }
}

// MARK: - HID interfaces

final class Interface {
    let device: IOHIDDevice
    let usagePage: Int
    let usage: Int
    let productID: Int
    let transport: String
    let name: String
    let buffer: UnsafeMutablePointer<UInt8>
    let length: Int
    unowned let listener: HIDListener

    var reports = 0
    /// Last button byte, to log changes. All 8 bits, including the 3 the
    /// descriptor calls padding, in case the firmware hides something there.
    var lastButtons: UInt8 = 0
    var movesSinceLast = 0

    init(device: IOHIDDevice, listener: HIDListener) {
        func number(_ key: String) -> Int { IOHIDDeviceGetProperty(device, key as CFString) as? Int ?? 0 }
        self.device = device
        self.listener = listener
        usagePage = number(kIOHIDPrimaryUsagePageKey)
        usage = number(kIOHIDPrimaryUsageKey)
        productID = number(kIOHIDProductIDKey)
        transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? "?"
        name = String(format: "%04x/%x:%x", productID, usagePage, usage)
        length = max(number(kIOHIDMaxInputReportSizeKey), 64)
        buffer = .allocate(capacity: length)
        buffer.initialize(repeating: 0, count: length)
    }
}

final class HIDListener {
    /// The mouse over USB/Bluetooth and its receivers. Deliberately not every
    /// Keychron product, so a Keychron keyboard is never listened to.
    static let productIDs = [0xD030, 0xD031, 0xD029, 0xD03F]

    let log: Log
    var onWheel: (() -> Void)?
    private(set) var interfaces: [Interface] = []
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    init(log: Log) {
        self.log = log
    }

    func start() {
        IOHIDManagerSetDeviceMatchingMultiple(manager, Self.productIDs.map {
            [kIOHIDVendorIDKey: 0x3434, kIOHIDProductIDKey: $0]
        } as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            Unmanaged<HIDListener>.fromOpaque(context!).takeUnretainedValue().add(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            Unmanaged<HIDListener>.fromOpaque(context!).takeUnretainedValue().remove(device)
        }, context)
        // Not opening the manager: each interface is opened on its own, so one
        // refusal doesn't hide the others.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func add(_ device: IOHIDDevice) {
        let interface = Interface(device: device, listener: self)
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        log.write(["k": "open", "t": log.now, "i": interface.name, "transport": interface.transport,
                   "result": String(format: "0x%08x", UInt32(bitPattern: result))])
        print(String(format: "%@ (%@) open: 0x%08x", interface.name, interface.transport, UInt32(bitPattern: result)))
        guard result == kIOReturnSuccess else {
            return
        }
        interfaces.append(interface)
        IOHIDDeviceRegisterInputReportWithTimeStampCallback(
            device, interface.buffer, interface.length,
            { context, _, _, _, reportID, report, length, timestamp in
                let interface = Unmanaged<Interface>.fromOpaque(context!).takeUnretainedValue()
                interface.listener.received(
                    interface, id: reportID, UnsafeBufferPointer(start: report, count: length), at: timestamp
                )
            },
            Unmanaged.passUnretained(interface).toOpaque()
        )
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func remove(_ device: IOHIDDevice) {
        // The Interface stays alive: IOKit may still hold its buffer.
        if let interface = interfaces.first(where: { $0.device == device }) {
            log.write(["k": "gone", "t": log.now, "i": interface.name])
        }
    }

    private func received(_ interface: Interface, id: UInt32, _ bytes: UnsafeBufferPointer<UInt8>, at time: UInt64) {
        interface.reports += 1
        var record: [String: Any] = ["k": "r", "t": log.ms(time), "a": log.now, "i": interface.name, "id": id]

        if interface.usagePage == kHIDPage_GenericDesktop, interface.usage == kHIDUsage_GD_Keyboard {
            // Report 2 is consumer keys; everything else may hold typed keys.
            if id == 2 {
                record["b"] = hex(bytes)
            } else {
                record["keysDown"] = bytes.dropFirst().reduce(0) { $0 + ($1 == 0 ? 0 : 1) }
            }
        } else if interface.usagePage == kHIDPage_GenericDesktop, interface.usage == kHIDUsage_GD_Mouse,
                  bytes.count >= 8 {
            // [id, buttons, x, x, y, y, wheel, tilt]. Movement is only counted.
            let isWheel = bytes[6] != 0 || bytes[7] != 0
            guard isWheel || bytes[1] != interface.lastButtons || bytes.count != 8 else {
                interface.movesSinceLast += 1
                return
            }
            interface.lastButtons = bytes[1]
            record["buttons"] = bytes[1]
            record["wheel"] = Int(Int8(bitPattern: bytes[6]))
            record["tilt"] = Int(Int8(bitPattern: bytes[7]))
            record["moves"] = interface.movesSinceLast
            if bytes.count != 8 {
                record["b"] = hex(bytes)
            }
            interface.movesSinceLast = 0
            if isWheel {
                onWheel?()
            }
        } else {
            record["b"] = hex(bytes)
        }
        log.write(record)
    }

    private func hex(_ bytes: UnsafeBufferPointer<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Scroll events as macOS reports them

/// Listen-only tap at the earliest point, before LinearMouse Glide changes
/// anything, to compare macOS's events with the raw reports.
final class ScrollTap {
    private let log: Log
    private var tap: CFMachPort?

    init(log: Log) {
        self.log = log
    }

    func start() -> Bool {
        tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
            callback: { _, _, event, context in
                Unmanaged<ScrollTap>.fromOpaque(context!).takeUnretainedValue().record(event)
                return Unmanaged.passUnretained(event)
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

    private func record(_ event: CGEvent) {
        // Physical input only, as in GlideParity's sampler.
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0,
              event.getIntegerValueField(.eventSourceUserData) != 0x534D_4F4F_5448 else {
            return
        }
        log.write([
            "k": "cg", "t": log.now,
            "line": event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            "point": event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1),
            "fixed": event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
            "lineX": event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            "continuous": event.getIntegerValueField(.scrollWheelEventIsContinuous),
            "phase": event.getIntegerValueField(.scrollWheelEventScrollPhase)
        ])
    }
}

// MARK: - Guided window

final class Guide: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let title: String
    private let steps: [Step]
    private let log: Log
    private let listener: HIDListener
    private let tap: ScrollTap
    private var index = -1
    private var wheelReports = 0

    private var window: NSWindow!
    private let progress = NSTextField(labelWithString: "")
    private let instruction = NSTextField(wrappingLabelWithString: "")
    private let counter = NSTextField(labelWithString: "")
    private let button = NSButton(title: "Start  (Space)", target: nil, action: nil)

    init(title: String, steps: [Step], log: Log) {
        self.title = title
        self.steps = steps
        self.log = log
        listener = HIDListener(log: log)
        tap = ScrollTap(log: log)
    }

    func applicationDidFinishLaunching(_: Notification) {
        buildWindow()
        listener.onWheel = { [weak self] in
            guard let self else {
                return
            }
            wheelReports += 1
            counter.stringValue = "Wheel reports in this step: \(wheelReports)"
        }
        listener.start()
        if !tap.start() {
            log.write(["k": "note", "t": log.now, "text": "no CGEvent tap"])
        }
        instruction.stringValue = "Follow each instruction, then click Next or press the space bar.\n"
            + "Scroll over this window. Nothing else on your Mac will change."
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 380),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "Wheel mode recorder"
        window.level = .floating
        window.delegate = self
        progress.font = .systemFont(ofSize: 15)
        progress.textColor = .secondaryLabelColor
        instruction.font = .systemFont(ofSize: 25, weight: .semibold)
        instruction.alignment = .center
        instruction.preferredMaxLayoutWidth = 670
        counter.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        counter.textColor = .secondaryLabelColor
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.keyEquivalent = " "
        button.target = self
        button.action = #selector(next)

        let stack = NSStackView(views: [progress, instruction, counter, button])
        stack.orientation = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 670)
        ])
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func next() {
        index += 1
        wheelReports = 0
        guard index < steps.count else {
            log.write(["k": "end", "t": log.now, "complete": true])
            NSApp.terminate(nil)
            return
        }
        let step = steps[index]
        log.write(["k": "step", "t": log.now, "n": index, "mode": step.mode.rawValue, "kind": step.kind])
        progress.stringValue = "\(title): step \(index + 1) of \(steps.count)"
        instruction.stringValue = step.text
        instruction.textColor = switch step.mode {
        case .notched: .systemBlue
        case .smooth: .systemGreen
        case .switching, .off: .systemOrange
        }
        counter.stringValue = "Wheel reports in this step: 0"
        button.title = index == steps.count - 1 ? "Finish  (Space)" : "Next  (Space)"
    }

    func windowWillClose(_: Notification) {
        if index < steps.count {
            log.write(["k": "end", "t": log.now, "complete": false])
        }
        NSApp.terminate(nil)
    }
}

// MARK: - Panel for normal use

/// Floats in a corner without taking focus. The user works as usual and clicks
/// the matching half whenever they press the wheel-mode button.
final class Watcher: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let log: Log
    private let listener: HIDListener
    private let tap: ScrollTap
    private var panel: NSPanel!
    private let modes = NSSegmentedControl(
        labels: ["Notched", "Smooth"], trackingMode: .selectOne, target: nil, action: nil
    )
    private let status = NSTextField(labelWithString: "Click the mode your wheel is in now")
    private var counts = 0
    private var switches = -1

    init(log: Log) {
        self.log = log
        listener = HIDListener(log: log)
        tap = ScrollTap(log: log)
    }

    func applicationDidFinishLaunching(_: Notification) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 92),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false
        )
        panel.title = "Wheel mode: click when you switch"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        modes.target = self
        modes.action = #selector(modeClicked)
        modes.controlSize = .large
        modes.segmentDistribution = .fillEqually
        status.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [modes, status])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = panel.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            modes.widthAnchor.constraint(equalToConstant: 260)
        ])
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 16, y: screen.maxY - 16))
        }
        panel.orderFrontRegardless()

        listener.onWheel = { [weak self] in
            guard let self, switches >= 0 else {
                return
            }
            counts += 1
            showStatus()
        }
        listener.start()
        if !tap.start() {
            log.write(["k": "note", "t": log.now, "text": "no CGEvent tap"])
        }
    }

    private func showStatus() {
        status.stringValue = "\(switches) switches, \(counts) wheel steps. Close when done."
    }

    @objc private func modeClicked() {
        let mode: WheelMode = modes.selectedSegment == 0 ? .notched : .smooth
        switches += 1
        log.write(["k": "step", "t": log.now, "n": switches, "mode": mode.rawValue, "kind": "natural"])
        showStatus()
    }

    func windowWillClose(_: Notification) {
        log.write(["k": "end", "t": log.now, "complete": true])
        NSApp.terminate(nil)
    }
}

// MARK: - Main

setvbuf(stdout, nil, _IOLBF, 0)
let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
let accessText = access == kIOHIDAccessTypeGranted ? "granted" : access == kIOHIDAccessTypeDenied ? "denied" : "not asked yet"
print("Input Monitoring: \(accessText)")

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "probe":
    let listener = HIDListener(log: Log(path: nil))
    listener.start()
    CFRunLoopRunInMode(.defaultMode, arguments.count > 2 ? Double(arguments[2]) ?? 5 : 5, false)
    for interface in listener.interfaces {
        print("\(interface.name): \(interface.reports) reports")
    }
case "record" where arguments.count == 4 && scripts[arguments[2]] != nil:
    let log = Log(path: arguments[3])
    log.write(["k": "meta", "script": arguments[2], "date": ISO8601DateFormatter().string(from: Date()),
               "inputMonitoring": accessText])
    let guide = Guide(title: arguments[2].capitalized, steps: scripts[arguments[2]]!, log: log)
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = guide
    app.run()
case "watch" where arguments.count == 3:
    let log = Log(path: arguments[2])
    log.write(["k": "meta", "script": "watch", "date": ISO8601DateFormatter().string(from: Date()),
               "inputMonitoring": accessText])
    let watcher = Watcher(log: log)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = watcher
    app.run()
default:
    print("usage: wheel-recorder probe [seconds] | watch <out.jsonl> | record <\(scripts.keys.sorted().joined(separator: "|"))> <out.jsonl>")
    exit(2)
}
