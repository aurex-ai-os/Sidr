#!/usr/bin/env bash
set -euo pipefail

SHELL_QML="$HOME/projects/ai-native-shell/shell/shell.qml"
WALLPAPER_SCRIPT="$HOME/.config/hypr/scripts/set-wallpaper.sh"

hyprctl reload >/dev/null 2>&1 || true

pkill -x waybar 2>/dev/null || true
pkill -x swaync 2>/dev/null || true
pkill -x swaync-client 2>/dev/null || true
pkill -x quickshell 2>/dev/null || true
pkill -f "[s]ystemd-inhibit.*--who=ai-native-shell" 2>/dev/null || true

sleep 0.4

if [ -x "$WALLPAPER_SCRIPT" ]; then
    "$WALLPAPER_SCRIPT" --restore >/dev/null 2>&1 || true
elif ! pgrep -x mpvpaper >/dev/null 2>&1; then
    pkill -x hyprpaper 2>/dev/null || true
    setsid -f hyprpaper >/dev/null 2>&1
fi

if [ -f "$SHELL_QML" ] && command -v quickshell >/dev/null 2>&1; then
    setsid -f quickshell -p "$SHELL_QML" >/tmp/ai-native-shell.log 2>&1
    sleep 0.8
    notify-send "Hyprland Shell" "Reloaded Hyprland, AI Native Shell, and Wallpaper." || true
else
    setsid -f waybar >/dev/null 2>&1
    setsid -f swaync >/dev/null 2>&1
    sleep 0.4
    notify-send "Hyprland Shell" "Reloaded Hyprland, Waybar, SwayNC, and Wallpaper." || true
fi
