#!/bin/bash -e
# Records one stack with the parity harness.
#
#   Tools/GlideParity/run.sh old <out.json>   LinearMouse + Mouse Glide
#   Tools/GlideParity/run.sh new <out.json>   LinearMouse Glide (Debug build)
#   Tools/GlideParity/run.sh again <out.json> record the running stack again (noise baseline)
#   Tools/GlideParity/run.sh compare <old.json> <new.json>
#   Tools/GlideParity/run.sh faults           break the Debug build on purpose, check it fails open

cd "$(dirname "$0")/../.."
HARNESS=build/glide-parity
NEW_APP=build/DerivedData/Build/Products/Debug/LinearMouse.app

mkdir -p build
if [[ ! -x $HARNESS || Tools/GlideParity/GlideParity.swift -nt $HARNESS ]]; then
    swiftc -O -o "$HARNESS" Tools/GlideParity/GlideParity.swift
fi

quit_all() {
    # One osascript per app: telling an app that isn't installed fails the
    # whole script.
    for id in com.tinfine.MouseGlide com.lujjjh.LinearMouse \
        app.linearmouseglide.dev.LinearMouseGlide app.linearmouseglide.LinearMouseGlide; do
        osascript -e "application id \"$id\" is running" 2>/dev/null | grep -q true &&
            osascript -e "tell application id \"$id\" to quit" >/dev/null 2>&1 || true
    done
    sleep 2
}

# Starts the Debug build and waits until it is really handling scrolls; it has
# its own Accessibility entry, separate from the installed app's.
open_new() {
    open "$NEW_APP"
    sleep 4
    local health="$HOME/Library/Application Support/LinearMouseGlide/health.json"
    if ! grep -q '"status" : "active"' "$health"; then
        echo "The test build isn't ready: $(sed -n 's/.*"reason" : "\(.*\)",*/\1/p' "$health")"
        echo "Turn on LinearMouse Glide in the settings pane its window opens. Waiting..."
        until grep -q '"status" : "active"' "$health"; do sleep 1; done
        sleep 4
    fi
}

case $1 in
old)
    quit_all
    open -a /Applications/LinearMouse.app
    open -a "/Applications/Mouse Glide.app"
    ;;
new)
    quit_all
    open_new
    ;;
again)
    # Record the already running stack again, keeping its last active device.
    GLIDE_PARITY_NOWAIT=1 exec "$HARNESS" record "$2"
    ;;
compare)
    exec "$HARNESS" compare "$2" "$3"
    ;;
faults)
    quit_all
    open_new
    exec "$HARNESS" faults
    ;;
*)
    echo "usage: $0 old|new|again <out.json> | compare <a.json> <b.json> | faults" >&2
    exit 2
    ;;
esac

sleep 4
"$HARNESS" record "$2"
