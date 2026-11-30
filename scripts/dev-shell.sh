#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SHELL_ENTRY="$REPO_ROOT/shell/shell.qml"

if ! command -v quickshell >/dev/null 2>&1; then
    echo "Error: quickshell is not installed or not in PATH." >&2
    exit 1
fi

if [ ! -f "$SHELL_ENTRY" ]; then
    echo "Error: shell entry point not found at $SHELL_ENTRY" >&2
    exit 1
fi

case "${1:-}" in
    --toggle-launcher)
        exec quickshell ipc -p "$SHELL_ENTRY" call shell toggleLauncher
        ;;
    --replace)
        echo "Stopping temporary baseline shell processes (waybar/swaync/quickshell)..."
        pkill -x waybar 2>/dev/null || true
        pkill -x swaync 2>/dev/null || true
        pkill -x swaync-client 2>/dev/null || true
        pkill -x quickshell 2>/dev/null || true
        pkill -f "systemd-inhibit.*--who=ai-native-shell" 2>/dev/null || true
        if [ -x "$HOME/.config/hypr/scripts/set-wallpaper.sh" ]; then
            "$HOME/.config/hypr/scripts/set-wallpaper.sh" --restore >/dev/null 2>&1 || true
        fi
        sleep 0.4
        ;;
    "")
        ;;
    *)
        echo "Usage: $0 [--replace | --toggle-launcher]" >&2
        exit 1
        ;;
esac

echo "Launching ai-native-shell (config files in ~/.config/hypr remain untouched)..."
exec quickshell -p "$SHELL_ENTRY"
