#!/usr/bin/env bash
# Minimize the active window in-place with native curved Genie animation when sidr-minimize
# is loaded, or fall back cleanly to silent special:minimized without switching workspaces.
# Optional args: [address:0x...[,dockX,dockY] | dock:x,y]
set -u

STATE_FILE="${XDG_RUNTIME_DIR:-/tmp}/sidr-minimized-stack.txt"
ARG="${1:-}"
TARGET_SPEC=""
DOCK_SUFFIX=""

if [ -n "$ARG" ]; then
    if [[ "$ARG" == address:* ]]; then
        TARGET_SPEC="${ARG%%,*}"
        if [[ "$ARG" == *,* ]]; then
            DOCK_SUFFIX=",${ARG#*,}"
        fi
    elif [[ "$ARG" == dock:* ]]; then
        DOCK_SUFFIX=",${ARG#dock:}"
    else
        DOCK_SUFFIX=",$ARG"
    fi
fi

if [ -n "$TARGET_SPEC" ]; then
    target_json="$(hyprctl clients -j 2>/dev/null | jq -c --arg a "${TARGET_SPEC#address:}" '.[] | select(.address == $a or .address == ("0x" + $a))' | head -n1 || true)"
else
    target_json="$(hyprctl activewindow -j 2>/dev/null || true)"
fi

addr="$(printf '%s' "$target_json" | jq -r '.address // ""' 2>/dev/null || true)"
mon_name="$(printf '%s' "$target_json" | jq -r '.monitor // ""' 2>/dev/null || true)"
ws_id="$(printf '%s' "$target_json" | jq -r '.workspace.id // ""' 2>/dev/null || true)"
ws_name="$(printf '%s' "$target_json" | jq -r '.workspace.name // ""' 2>/dev/null || true)"
is_hidden="$(printf '%s' "$target_json" | jq -r '.hidden // false' 2>/dev/null || true)"

if [ -z "$addr" ] || [ "$addr" = "null" ] || [ "$ws_name" = "special:minimized" ] || [ "$is_hidden" = "true" ]; then
    exit 0
fi

sel="address:$addr"
hyprctl dispatch "hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"unset\", window = \"$sel\" })" >/dev/null 2>&1 || true
hyprctl dispatch "hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\", window = \"$sel\" })" >/dev/null 2>&1 || true

# Prefer native in-workspace sidr-minimize plugin (true CWindow::setHidden + Genie warp)
if hyprctl plugins list 2>/dev/null | grep -q "sidr-minimize"; then
    if [ -z "$DOCK_SUFFIX" ]; then
        if [[ "$mon_name" =~ ^[0-9]+$ ]]; then
            mon_name="$(hyprctl monitors -j 2>/dev/null | jq -r --argjson id "$mon_name" '.[] | select(.id == $id) | .name // ""' | head -n1 || true)"
        fi
        dock_helper=""
        if [ -x "$HOME/.local/bin/sidr-dock-target" ]; then
            dock_helper="$HOME/.local/bin/sidr-dock-target"
        elif [ -x "$HOME/.config/pleamar/shells/vitreus/bin/sidr-dock-target" ]; then
            dock_helper="$HOME/.config/pleamar/shells/vitreus/bin/sidr-dock-target"
        fi
        if [ -n "$dock_helper" ]; then
            dock_pt="$("$dock_helper" "$mon_name" 2>/dev/null | tr -d '"\r\n[:space:]' || true)"
            if [[ "$dock_pt" =~ ^[0-9]+,[0-9]+$ ]]; then
                DOCK_SUFFIX=",${dock_pt}"
            fi
        fi
    fi
    dispatch_arg="${sel}${DOCK_SUFFIX}"
    lua_res="$(hyprctl dispatch "function() if hl and hl.plugin and hl.plugin.sidr and hl.plugin.sidr.minimize then return hl.plugin.sidr.minimize('$dispatch_arg') else error('sidr-minimize lua missing') end end" 2>&1 || true)"
    if printf '%s' "$lua_res" | grep -qi "error:"; then
        hyprctl dispatch "sidr:minimize $dispatch_arg" >/dev/null 2>&1 || true
    fi
else
    # Fallback: silent special:minimized without opening or lingering in special workspace
    hyprctl dispatch "hl.dsp.window.move({ workspace = \"special:minimized\", silent = true, window = \"$sel\" })" >/dev/null 2>&1 || true
    for _delay in 0 0.03; do
        [ "$_delay" != "0" ] && sleep "$_delay"
        if hyprctl monitors -j 2>/dev/null | jq -e '.[] | select(.specialWorkspace.name == "special:minimized")' >/dev/null 2>&1; then
            hyprctl dispatch 'hl.dsp.workspace.toggle_special("minimized")' >/dev/null 2>&1 || true
        fi
    done

    touch "$STATE_FILE" 2>/dev/null || true
    if [ -w "$STATE_FILE" ]; then
        grep -vxF "$addr" "$STATE_FILE" > "${STATE_FILE}.tmp" 2>/dev/null || true
        { cat "${STATE_FILE}.tmp" 2>/dev/null || true; printf '%s\n' "$addr"; } > "$STATE_FILE"
        rm -f "${STATE_FILE}.tmp"
    fi

    WS_MAP_FILE="${XDG_RUNTIME_DIR:-/tmp}/sidr-minimized-ws.tsv"
    if [ -n "$ws_id" ] && [ "$ws_id" != "null" ]; then
        touch "$WS_MAP_FILE" 2>/dev/null || true
        if [ -w "$WS_MAP_FILE" ]; then
            grep -v "^${addr}	" "$WS_MAP_FILE" > "${WS_MAP_FILE}.tmp" 2>/dev/null || true
            { cat "${WS_MAP_FILE}.tmp" 2>/dev/null || true; printf '%s\t%s\n' "$addr" "$ws_id"; } > "$WS_MAP_FILE"
            rm -f "${WS_MAP_FILE}.tmp"
        fi
    fi
fi
