// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation

enum WheelMode {
    case notched, freeSpinning
}

/// Infers from timing alone whether a wheel with a ratchet lock is notched or
/// spinning freely. Mice like the Keychron M6 send the same single steps in
/// both modes and don't report the switch.
///
/// A notched wheel stops as soon as the finger leaves it, so a stroke is a few
/// quick steps and then a pause. A free wheel keeps turning. Gentle strokes look
/// the same in both modes, so they keep the last answer. The numbers come from
/// labelled recordings of an M6; `Tools/WheelMode/detect.py` explains them.
struct WheelModeDetector {
    /// A longer pause, or a change of direction, ends a stroke. In seconds.
    private static let strokeGap = 0.110
    /// Steps in one stroke that only a free wheel reaches.
    private static let freeSteps = 10
    /// Median gap of a brisk stroke, after which a free wheel would keep turning.
    private static let briskGap = 0.028
    /// Gentler strokes need several in a row of an even, notched length.
    private static let relaxedGap = 0.065
    private static let relaxedSteps = 5 ... 8
    private static let relaxedStrokes = 4
    /// Nobody locks the wheel this soon after a free spin, in seconds. A short
    /// stroke then is a finger stopping or turning the wheel.
    private static let lockTime = 1.5

    private(set) var mode: WheelMode?
    private var stroke: [Double] = []
    private var isForward = false
    private var relaxed = 0
    private var lastFreeStep = -Double.infinity

    /// Takes one wheel step, `now` in seconds.
    mutating func step(at now: Double, isForward: Bool) {
        if let last = stroke.last, now - last > Self.strokeGap || isForward != self.isForward {
            endStroke()
        }
        self.isForward = isForward
        stroke.append(now)
        if stroke.count >= Self.freeSteps {
            mode = .freeSpinning
            lastFreeStep = now
            // Only the count and the last time matter from here on.
            stroke.removeFirst(stroke.count - Self.freeSteps)
        }
    }

    private mutating func endStroke() {
        let count = stroke.count
        let start = stroke.first ?? 0
        let gaps = zip(stroke, stroke.dropFirst()).map { $1 - $0 }.sorted()
        stroke.removeAll()
        guard count < Self.freeSteps else {
            relaxed = 0
            return
        }
        let pace = gaps.isEmpty ? .infinity : gaps[(gaps.count - 1) / 2]
        relaxed = Self.relaxedSteps.contains(count) && pace <= Self.relaxedGap ? relaxed + 1 : 0
        let looksNotched = count >= 3 && pace <= Self.briskGap || relaxed >= Self.relaxedStrokes
        if looksNotched, start - lastFreeStep >= Self.lockTime {
            mode = .notched
        }
    }
}
