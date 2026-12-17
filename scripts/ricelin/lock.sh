#!/bin/sh
umask 077
dir="${XDG_RUNTIME_DIR:-/tmp}"
SHELL_QML="/home/hell/projects/ai-native-shell/shell/shell.qml"
SCRIPTS_DIR="/home/hell/projects/ai-native-shell/scripts/ricelin"

# If Ricelin's standalone lock config is not installed, route directly to ai-native-shell's lockScreen IPC (or hyprlock).
if [ ! -d "${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/lock" ] && ! pgrep -f "qs -c lock$" >/dev/null 2>&1; then
    if quickshell ipc -p "$SHELL_QML" call shell lockScreen >/dev/null 2>&1; then
        exit 0
    fi
    if command -v hyprlock >/dev/null 2>&1; then
        exec hyprlock
    fi
    exit 1
fi

# Grab every monitor first so the desktop is captured while it is still live and
# on screen, then lock. The lock surface reveals onto these grabs, so they must
# exist before it mounts; showing the live desktop during the grab reads as the
# desktop simply blurring into the lock, with no flash.
for out in $(hyprctl monitors -j | jq -r '.[].name'); do
    [ -n "$out" ] || continue
    rm -f "$dir/ricelin-lock-$out.png"
    grim -o "$out" "$dir/ricelin-lock-$out.png" 2>/dev/null &
done
wait

# Poke the lock daemon through its file watch instead of spawning a whole qs client,
# which shaves the Qt client startup off the lock delay.
date +%s%N > "$dir/ricelin-lock-trigger"

# Confirm the lock; a down or still-starting daemon (deaf for 800 ms) gets started and asked over IPC.
locked() {
    i=0
    while [ "$i" -lt "$1" ]; do
        [ -s "$dir/ricelin-locked" ] && return 0
        sleep 0.1
        i=$((i + 1))
    done
    return 1
}
locked 20 && exit 0
pgrep -f "qs -c lock$" >/dev/null || setsid -f "$SCRIPTS_DIR/watchdog.sh" lock >/dev/null 2>&1
i=0
until quickshell ipc -c lock call lock lock >/dev/null 2>&1; do
    i=$((i + 1))
    [ "$i" -ge 30 ] && break
    sleep 0.2
done
locked 30
