#!/bin/bash -e
# Records labelled wheel input with the guided recorder. Listen only.
#
#   Tools/WheelMode/run.sh design test     run these scripts one after another
#   Tools/WheelMode/run.sh reconnect       see WheelRecorder.swift for the scripts
#   Tools/WheelMode/run.sh watch           small panel to label the mode during normal use
#
# Recordings go to build/recordings/<date>-<script>.jsonl.

cd "$(dirname "$0")/../.."
RECORDER=build/wheel-recorder
mkdir -p build/recordings
if [[ ! -x $RECORDER || Tools/WheelMode/WheelRecorder.swift -nt $RECORDER ]]; then
    swiftc -O -o "$RECORDER" Tools/WheelMode/WheelRecorder.swift
fi
for script in "$@"; do
    out="build/recordings/$(date +%Y%m%d-%H%M%S)-$script.jsonl"
    if [[ $script == watch ]]; then
        "$RECORDER" watch "$out"
    else
        "$RECORDER" record "$script" "$out"
    fi
done
