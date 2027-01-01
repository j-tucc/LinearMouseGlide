// MIT License
// Copyright (c) 2021-2026 LinearMouse

// Experiment: trackpad-like scrolling for a free-spinning wheel.
//
//   SmoothWheel                               floating panel to try it in any app
//   SmoothWheel simulate <recording> [boost]  every 120 Hz frame for a Tools/WheelMode recording
//   SmoothWheel selftest <recording>          play two spins into a test window under the pointer

import AppKit

func load(_ path: String) -> [(time: Double, direction: Double)] {
    var steps: [(time: Double, direction: Double)] = []
    for line in (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n") ?? [] {
        if let record = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
           let wheel = record["wheel"] as? Int, wheel != 0, let ms = record["t"] as? Double {
            steps.append((ms / 1000, wheel > 0 ? 1 : -1))
        }
    }
    return steps
}

func longestSpin(_ steps: [(time: Double, direction: Double)], up: Bool) -> [(time: Double, direction: Double)] {
    var best: ArraySlice<(time: Double, direction: Double)> = []
    var start = 0
    for index in steps.indices {
        if index > 0, steps[index].time - steps[index - 1].time > 0.3
            || steps[index].direction != steps[index - 1].direction {
            start = index
        }
        if index - start >= best.count, (steps[index].direction > 0) == up {
            best = steps[start ... index]
        }
    }
    return Array(best)
}

func simulate(_ path: String, boost: Double) {
    let steps = load(path)
    var engine = FlywheelEngine()
    engine.boost = boost
    var index = 0
    var now = (steps.first?.0 ?? 0) - 0.01
    while index < steps.count || !engine.isIdle {
        now += 1.0 / 120
        while index < steps.count, steps[index].0 <= now {
            engine.step(at: steps[index].0, direction: steps[index].1)
            index += 1
        }
        for frame in engine.frame(at: now) {
            print(String(format: "%.4f %.4f %@", now * 1000, frame.delta, frame.phase.rawValue))
        }
    }
}

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "simulate" where arguments.count >= 3:
    simulate(arguments[2], boost: arguments.count > 3 ? Double(arguments[3]) ?? 0 : 0)
case "selftest" where arguments.count >= 3:
    let steps = load(arguments[2])
    let test = SelfTest(
        down: Array(longestSpin(steps, up: false).suffix(70)), up: Array(longestSpin(steps, up: true).suffix(50))
    )
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.delegate = test
    NSApplication.shared.run()
case nil:
    setvbuf(stdout, nil, _IOLBF, 0)
    let panel = Panel()
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.delegate = panel
    NSApplication.shared.run()
default:
    print("usage: SmoothWheel [simulate <recording> [boost] | selftest <recording>]")
}
