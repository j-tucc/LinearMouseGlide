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

# Chosen on the 2026-12-31 "design" recording, then revised after the partial
# "test" recording of the same day, so neither of them measures this version.
RUN_GAP = 110      # ms; a longer pause, or a change of direction, ends a stroke.
                   # Inside notched strokes: 83 at most; between them: 187 at least.
SMOOTH_COUNTS = 12 # counts in one stroke. Notched: 8 at most; smooth: 17 at least.
QUICK_GAP = 65     # ms; median gap of a quick stroke. Notched reading: 49 at most; slow,
                   # short smooth strokes: 88 at least. Slower ones look alike in both modes.
NOTCHED_STROKES = 2  # quick, short strokes in a row


class Detector:
    def __init__(self, mode="unknown"):
        self.mode, self.stroke, self.sign, self.short = mode, [], 0, 0

    def feed(self, t, delta):
        """Takes one wheel count (time in ms, signed delta) and returns the mode."""
        sign = 1 if delta > 0 else -1
        if self.stroke and (t - self.stroke[-1] > RUN_GAP or sign != self.sign):
            self._end_stroke()
        self.sign = sign
        self.stroke.append(t)
        if len(self.stroke) >= SMOOTH_COUNTS:
            self.mode, self.short = "smooth", 0
        return self.mode

    def _end_stroke(self):
        gaps = [b - a for a, b in zip(self.stroke, self.stroke[1:])]
        if 3 <= len(self.stroke) < SMOOTH_COUNTS and median_low(gaps) <= QUICK_GAP:
            self.short += 1
            if self.short >= NOTCHED_STROKES:
                self.mode = "notched"
        self.stroke = []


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
