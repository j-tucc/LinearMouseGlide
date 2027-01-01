#!/usr/bin/env python3
"""Infers a wheel's mode from scroll timing and scores it on labelled recordings.

    Tools/WheelMode/detect.py build/recordings/<file>.jsonl ...

Both modes send identical single counts, so only their timing differs:
a notched wheel stops as soon as the finger leaves it, so a stroke is a few
quick counts and then a pause. A free wheel keeps turning.
"""
import json
import sys
from statistics import median_low

# Revised after each recording of 2026-12-31 (design, test, live), so none of
# them measures this version. Same rules as WheelModeDetector.swift in the app;
# LiveDetector in WheelRecorder.swift is older and lacks LOCK_TIME.
RUN_GAP = 110        # ms; a longer pause, or a change of direction, ends a stroke.
                     # Inside quick notched strokes: 83 at most; between them: 187 at least.
SMOOTH_COUNTS = 10   # counts in one stroke. Notched: 8 at most.
BRISK_GAP = 28       # ms; median gap of a brisk stroke. A free wheel would have kept turning:
                     # the briskest short smooth stroke was 31, most notched ones are under 26.
RELAXED_GAP = 65     # ms; gentler strokes look alike in both modes one by one, but only notched
RELAXED_COUNTS = range(5, 9)  # ones keep a steady 5-8 counts. Smooth: 2 in a row at most.
RELAXED_STROKES = 4
LOCK_TIME = 1500     # ms; after a free spin, a short stroke this soon is a finger stopping or
                     # turning the wheel, not the lock: two false switches in a back-and-forth session.


class Detector:
    def __init__(self, mode="unknown"):
        self.mode, self.stroke, self.sign, self.relaxed = mode, [], 0, 0
        self.free_at = float("-inf")

    def feed(self, t, delta):
        """Takes one wheel count (time in ms, signed delta) and returns the mode."""
        sign = 1 if delta > 0 else -1
        if self.stroke and (t - self.stroke[-1] > RUN_GAP or sign != self.sign):
            self._end_stroke()
        self.sign = sign
        self.stroke.append(t)
        if len(self.stroke) >= SMOOTH_COUNTS:
            self.mode = "smooth"
            self.free_at = t
        return self.mode

    def _end_stroke(self):
        count, start = len(self.stroke), self.stroke[0]
        gaps = [b - a for a, b in zip(self.stroke, self.stroke[1:])]
        self.stroke = []
        if count >= SMOOTH_COUNTS:
            self.relaxed = 0
            return
        pace = median_low(gaps) if gaps else float("inf")
        self.relaxed = self.relaxed + 1 if count in RELAXED_COUNTS and pace <= RELAXED_GAP else 0
        looks_notched = (count >= 3 and pace <= BRISK_GAP) or self.relaxed >= RELAXED_STROKES
        if looks_notched and start - self.free_at >= LOCK_TIME:
            self.mode = "notched"


def segments(path):
    """Yields (mode, [(step kind, time, delta)]) for each stretch in one mode."""
    mode, kind, counts = None, None, []
    for record in map(json.loads, open(path)):
        if record["k"] in ("step", "end"):
            new = record.get("mode")
            if new != mode:
                if counts and mode in ("notched", "smooth"):
                    yield mode, counts
                mode, counts = new, []
            kind = record.get("kind")
        elif record["k"] == "r" and record.get("wheel"):
            # Two counts can share one report.
            counts += [(f"{kind} {record['i']}", record["t"], record["wheel"])]


def score(path):
    detector, previous = Detector(), None
    right = wrong = undecided = switches = found = false = 0
    print(path)
    for mode, counts in segments(path):
        before = detector.mode
        correct_at, flips, seen = None, 0, before
        for index, (_, t, delta) in enumerate(counts):
            now = detector.feed(t, delta)
            right += now == mode
            undecided += now == "unknown"
            wrong += now not in (mode, "unknown")
            if now == mode and correct_at is None:
                correct_at = (index + 1, t - counts[0][1])
            if now != seen:
                flips += now != mode
                seen = now
        false += flips
        note = "start" if previous is None else "switch"
        if previous is not None and previous != mode:
            switches += 1
            found += correct_at is not None
        previous = mode
        when = f"right after {correct_at[0]} counts, {correct_at[1] / 1000:.1f} s" if correct_at else "never right"
        print(f"  {note:6} {mode:8} {len(counts):4} counts  {when}, {flips} false flips "
              f"({', '.join(dict.fromkeys(k for k, _, _ in counts))})")
    print(f"  switches {found}/{switches} found, {false} false; counts {right} right, {wrong} wrong, "
          f"{undecided} undecided")


if __name__ == "__main__":
    for argument in sys.argv[1:]:
        score(argument)
