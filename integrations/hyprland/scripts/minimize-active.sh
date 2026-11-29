#!/usr/bin/env bash
# Minimize the active window into special:minimized without leaving special:minimized open on screen.
set -u

hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = "maximized", action = "unset" })' >/dev/null 2>&1 || true
hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset" })' >/dev/null 2>&1 || true
hyprctl dispatch 'hl.dsp.window.move({ workspace = "special:minimized", silent = true })' >/dev/null 2>&1 || true

# Hyprland 0.57.2 Lua window.move to special:* still opens specialWorkspace on the monitor;
# close it immediately if it became active so the window truly disappears into the Dock.
if hyprctl monitors -j 2>/dev/null | grep -q '"name": "special:minimized"'; then
    hyprctl dispatch 'hl.dsp.workspace.toggle_special("minimized")' >/dev/null 2>&1 || true
fi

quickshell ipc -p "$HOME/projects/ai-native-shell/shell/shell.qml" call shell syncWindowState >/dev/null 2>&1 &
