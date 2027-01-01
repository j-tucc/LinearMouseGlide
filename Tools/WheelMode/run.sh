#!/bin/bash -e
# Records labelled wheel input with the guided recorder. Listen only.
#
#   Tools/WheelMode/run.sh design test     run these scripts one after another
#   Tools/WheelMode/run.sh reconnect       see WheelRecorder.swift for the scripts
#
# Recordings go to build/recordings/<date>-<script>.jsonl.

cd "$(dirname "$0")/../.."
RECORDER=build/wheel-recorder
mkdir -p build/recordings
if [[ ! -x $RECORDER || Tools/WheelMode/WheelRecorder.swift -nt $RECORDER ]]; then
    swiftc -O -o "$RECORDER" Tools/WheelMode/WheelRecorder.swift
fi
for script in "$@"; do
    "$RECORDER" record "$script" "build/recordings/$(date +%Y%m%d-%H%M%S)-$script.jsonl"
done
