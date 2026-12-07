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
        pkill -f "[s]ystemd-inhibit.*--who=ai-native-shell" 2>/dev/null || true
        _list_qs_pids() {
            ps -C quickshell -o pid=,stat=,args= 2>/dev/null \
                | awk '$2 !~ /^Z/ && $0 !~ /settings-app\.qml|LockscreenPreviewWindow\.qml/ {print $1}' \
                || true
        }
        mapfile -t _qs_pids < <(_list_qs_pids)
        if (( ${#_qs_pids[@]} > 0 )); then
            kill -TERM "${_qs_pids[@]}" 2>/dev/null || true
            for _ in $(seq 1 20); do
                sleep 0.1
                mapfile -t _qs_pids < <(_list_qs_pids)
                (( ${#_qs_pids[@]} == 0 )) && break
            done
            if (( ${#_qs_pids[@]} > 0 )); then
                kill -KILL "${_qs_pids[@]}" 2>/dev/null || true
                sleep 0.15
            fi
        fi
        if [ -x "$HOME/.config/hypr/scripts/set-wallpaper.sh" ]; then
            "$HOME/.config/hypr/scripts/set-wallpaper.sh" --restore >/dev/null 2>&1 || true
        fi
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
