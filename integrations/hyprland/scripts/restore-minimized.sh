#!/usr/bin/env bash
# Restore the most recently minimized window directly onto the active workspace (no workspace switch).
set -u

STATE_FILE="${XDG_RUNTIME_DIR:-/tmp}/sidr-minimized-stack.txt"

clients_json="$(hyprctl clients -j 2>/dev/null || echo '[]')"
min_addrs="$(printf '%s' "$clients_json" | jq -r '.[] | select(.workspace.name == "special:minimized") | .address' 2>/dev/null || true)"
[ -z "$min_addrs" ] && exit 0

target_addr=""
if [ -f "$STATE_FILE" ]; then
    while IFS= read -r candidate; do
        [ -z "$candidate" ] && continue
        if printf '%s\n' "$min_addrs" | grep -qxF "$candidate"; then
            target_addr="$candidate"
        fi
    done < "$STATE_FILE"
fi

if [ -z "$target_addr" ]; then
    target_addr="$(printf '%s' "$clients_json" | jq -r '[.[] | select(.workspace.name == "special:minimized")] | sort_by(.focusHistoryID) | .[0].address // ""' 2>/dev/null || true)"
fi
[ -z "$target_addr" ] || [ "$target_addr" = "null" ] && exit 0

active_ws="$(hyprctl activeworkspace -j 2>/dev/null | jq -r '.id // 1' 2>/dev/null || echo 1)"
sel="address:$target_addr"

if hyprctl monitors -j 2>/dev/null | jq -e '.[] | select(.specialWorkspace.name == "special:minimized")' >/dev/null 2>&1; then
    hyprctl dispatch 'hl.dsp.workspace.toggle_special("minimized")' >/dev/null 2>&1 || true
fi

hyprctl dispatch "hl.dsp.window.move({ workspace = $active_ws, window = \"$sel\" })" >/dev/null 2>&1 || true
hyprctl dispatch "hl.dsp.focus({ window = \"$sel\" })" >/dev/null 2>&1 || true
hyprctl dispatch "hl.dsp.window.alter_zorder({ mode = \"top\", window = \"$sel\" })" >/dev/null 2>&1 || true

if [ -f "$STATE_FILE" ] && [ -w "$STATE_FILE" ]; then
    grep -vxF "$target_addr" "$STATE_FILE" > "${STATE_FILE}.tmp" 2>/dev/null || true
    mv -f "${STATE_FILE}.tmp" "$STATE_FILE"
fi

quickshell ipc -p "$HOME/projects/ai-native-shell/shell/shell.qml" call shell syncWindowState >/dev/null 2>&1 &
