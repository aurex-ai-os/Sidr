#!/usr/bin/env bash
# Minimize the active window cleanly (LIFO tracked) without ever leaving special:minimized open.
set -u

STATE_FILE="${XDG_RUNTIME_DIR:-/tmp}/sidr-minimized-stack.txt"

active_json="$(hyprctl activewindow -j 2>/dev/null || true)"
addr="$(printf '%s' "$active_json" | jq -r '.address // ""' 2>/dev/null || true)"
ws_name="$(printf '%s' "$active_json" | jq -r '.workspace.name // ""' 2>/dev/null || true)"

if [ -z "$addr" ] || [ "$addr" = "null" ] || [ "$ws_name" = "special:minimized" ]; then
    exit 0
fi

sel="address:$addr"
hyprctl dispatch "hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"unset\", window = \"$sel\" })" >/dev/null 2>&1 || true
hyprctl dispatch "hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\", window = \"$sel\" })" >/dev/null 2>&1 || true
hyprctl dispatch "hl.dsp.window.move({ workspace = \"special:minimized\", silent = true, window = \"$sel\" })" >/dev/null 2>&1 || true

# Ensure Hyprland never opens or leaves special:minimized visible on any monitor
for _delay in 0 0.03; do
    [ "$_delay" != "0" ] && sleep "$_delay"
    if hyprctl monitors -j 2>/dev/null | jq -e '.[] | select(.specialWorkspace.name == "special:minimized")' >/dev/null 2>&1; then
        hyprctl dispatch 'hl.dsp.workspace.toggle_special("minimized")' >/dev/null 2>&1 || true
    fi
done

# Record LIFO restore stack cleanly
touch "$STATE_FILE" 2>/dev/null || true
if [ -w "$STATE_FILE" ]; then
    grep -vxF "$addr" "$STATE_FILE" > "${STATE_FILE}.tmp" 2>/dev/null || true
    { cat "${STATE_FILE}.tmp" 2>/dev/null || true; printf '%s\n' "$addr"; } > "$STATE_FILE"
    rm -f "${STATE_FILE}.tmp"
fi

quickshell ipc -p "$HOME/projects/ai-native-shell/shell/shell.qml" call shell syncWindowState >/dev/null 2>&1 &
