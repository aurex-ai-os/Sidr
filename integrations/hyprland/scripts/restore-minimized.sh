#!/usr/bin/env bash
# Restore the most recently minimized window (or an explicit address:0x...) in-place with
# native Genie emerge animation when sidr-minimize is loaded, falling back cleanly otherwise.
# Optional args: [address:0x...[,dockX,dockY] | dock:x,y]
set -u

STATE_FILE="${XDG_RUNTIME_DIR:-/tmp}/sidr-minimized-stack.txt"
ARG="${1:-}"
EXPLICIT_ADDR=""
DOCK_SUFFIX=""

if [ -n "$ARG" ]; then
    if [[ "$ARG" == address:* ]]; then
        EXPLICIT_ADDR="${ARG%%,*}"
        EXPLICIT_ADDR="${EXPLICIT_ADDR#address:}"
        if [[ "$ARG" == *,* ]]; then
            DOCK_SUFFIX=",${ARG#*,}"
        fi
    elif [[ "$ARG" == dock:* ]]; then
        DOCK_SUFFIX="$ARG"
    fi
fi

clients_json="$(hyprctl clients -j 2>/dev/null || echo '[]')"

# 1. Native plugin path (in-workspace hidden + sidr-minimized tag)
if hyprctl plugins list 2>/dev/null | grep -q "sidr-minimize"; then
    has_native_target="false"
    if [ -n "$EXPLICIT_ADDR" ]; then
        if printf '%s' "$clients_json" | jq -e --arg a "$EXPLICIT_ADDR" '.[] | select((.address == $a or .address == ("0x" + $a)) and .hidden == true and ((.tags // []) | any(. == "sidr-minimized" or . == "sidr-minimized*")))' >/dev/null 2>&1; then
            has_native_target="true"
        fi
    else
        if printf '%s' "$clients_json" | jq -e '.[] | select(.hidden == true and ((.tags // []) | any(. == "sidr-minimized" or . == "sidr-minimized*")))' >/dev/null 2>&1; then
            has_native_target="true"
        fi
    fi

    if [ "$has_native_target" = "true" ]; then
        active_ws="$(hyprctl activeworkspace -j 2>/dev/null | jq -r '.id // 1' 2>/dev/null || echo 1)"
        if [ -z "$DOCK_SUFFIX" ]; then
            if [ -n "$EXPLICIT_ADDR" ]; then
                target_info="$(printf '%s' "$clients_json" | jq -r --arg a "$EXPLICIT_ADDR" '.[] | select(.address == $a or .address == ("0x" + $a)) | "\(.address)|\(.initialClass // .class // "")"' | head -n1 || true)"
            else
                target_info="$(printf '%s' "$clients_json" | jq -r --argjson ws "$active_ws" '[.[] | select(.hidden == true and ((.tags // []) | any(. == "sidr-minimized" or . == "sidr-minimized*")))] | sort_by([ (if .workspace.id == $ws then 0 else 1 end), .focusHistoryID ]) | .[0] | "\(.address // "")|\(.initialClass // .class // "")"' 2>/dev/null || true)"
            fi
            dock_pt="$(quickshell ipc -p "$HOME/projects/ai-native-shell/shell/shell.qml" call shell dockTargetFor "$target_info" 2>/dev/null | tr -d '"\r\n[:space:]' || true)"
            if [[ "$dock_pt" =~ ^[0-9]+,[0-9]+$ ]]; then
                if [ -n "$EXPLICIT_ADDR" ]; then
                    DOCK_SUFFIX=",${dock_pt}"
                else
                    DOCK_SUFFIX="dock:${dock_pt}"
                fi
            fi
        fi
        dispatch_arg=""
        if [ -n "$EXPLICIT_ADDR" ]; then
            dispatch_arg="address:${EXPLICIT_ADDR}${DOCK_SUFFIX}"
        elif [ -n "$DOCK_SUFFIX" ]; then
            dispatch_arg="${DOCK_SUFFIX}"
        fi
        lua_res="$(hyprctl dispatch "function() if hl and hl.plugin and hl.plugin.sidr and hl.plugin.sidr.restore then return hl.plugin.sidr.restore('$dispatch_arg') end end" 2>&1 || true)"
        if printf '%s' "$lua_res" | grep -qi "error:"; then
            hyprctl dispatch "sidr:restore $dispatch_arg" >/dev/null 2>&1 || true
        fi
        quickshell ipc -p "$HOME/projects/ai-native-shell/shell/shell.qml" call shell syncWindowState >/dev/null 2>&1 &
        (sleep 0.42 && quickshell ipc -p "$HOME/projects/ai-native-shell/shell/shell.qml" call shell syncWindowState >/dev/null 2>&1) &
        exit 0
    fi
fi

# 2. Fallback special:minimized path (for environments without sidr-minimize or legacy minimized windows)
min_addrs="$(printf '%s' "$clients_json" | jq -r '.[] | select(.workspace.name == "special:minimized") | .address' 2>/dev/null || true)"
[ -z "$min_addrs" ] && exit 0

target_addr=""
if [ -n "$EXPLICIT_ADDR" ] && printf '%s\n' "$min_addrs" | grep -qxF "$EXPLICIT_ADDR"; then
    target_addr="$EXPLICIT_ADDR"
elif [ -f "$STATE_FILE" ]; then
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
