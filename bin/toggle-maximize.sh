#!/usr/bin/env bash
# Toggle macOS-style edge-to-edge floating maximize using Hyprland window tags
# instead of fullscreen:1 lock, so Alt+Tab and overlapping windows stack freely.
# Keeps hyprbars visible (app title + traffic lights) and aligns flush against
# Sidr's live bar/frame geometry both with AND without auto-hide.
#
# Usage:
#   toggle-maximize.sh [address:0x...]
#   toggle-maximize.sh --snap [address:0x...]
#   toggle-maximize.sh --snap-all
#   toggle-maximize.sh --drag-restore [address:0x...]
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"

python3 - "$@" <<'PY'
import json
import math
import os
import subprocess
import sys
import time

args = sys.argv[1:]
mode = "toggle"
selector = ""
for a in args:
    if a in ("--snap", "--snap-all", "--drag-restore", "--toggle"):
        mode = a.lstrip("-")
    elif not selector:
        selector = a.strip()

state_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"


def hypr_json(cmd_args):
    out = subprocess.check_output(["hyprctl", *cmd_args, "-j"], text=True)
    return json.loads(out)


def dispatch(expr):
    subprocess.run(["hyprctl", "dispatch", expr], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


def get_fact(name, default=""):
    try:
        out = subprocess.check_output(["pleamar", "--say", "vitreus", f"get {name}"], text=True, stderr=subprocess.DEVNULL).strip().strip('"')
        if not out or out.startswith("?"):
            return default
        return out
    except Exception:
        return default


def get_hyprbar_height(win):
    if int(win.get("fullscreen", 0) or 0) == 2:
        return 0
    tags = win.get("tags") or []
    if "compact-bar" in tags:
        return 0
    try:
        en = subprocess.check_output(["hyprctl", "getoption", "plugin:hyprbars:enabled", "-j"], text=True, stderr=subprocess.DEVNULL)
        en_data = json.loads(en)
        enabled = en_data.get("bool") if "bool" in en_data else bool(en_data.get("int", 0))
        if not enabled:
            return 0
        h_raw = subprocess.check_output(["hyprctl", "getoption", "plugin:hyprbars:bar_height", "-j"], text=True, stderr=subprocess.DEVNULL)
        return max(0, int(json.loads(h_raw).get("int", 28)))
    except Exception:
        return 0


def read_sidr_state():
    ah = get_fact("bar_ah", "false").lower() in ("true", "1")
    frame = get_fact("bar_frame", "false").lower() in ("true", "1")
    seg = get_fact("bar_seg", "false").lower() in ("true", "1")
    anchor = get_fact("bar_anchor", "top").lower() or "top"
    try:
        bsize = float(get_fact("bar_size", "1"))
    except Exception:
        bsize = 1.0
    bsize = max(0.7, min(1.25, bsize))
    return ah, frame, seg, anchor, bsize


def safe_rect_for(mon, sidr_state):
    ah, frame, seg, anchor, bsize = sidr_state
    scale = float(mon.get("scale", 1) or 1)
    mon_x = int(mon.get("x", 0))
    mon_y = int(mon.get("y", 0))
    mon_w = int(math.floor((mon.get("width", 1920) or 1920) / scale))
    mon_h = int(math.floor((mon.get("height", 1080) or 1080) / scale))
    res = mon.get("reserved") or [0, 0, 0, 0]
    rl = int(res[0]) if len(res) > 0 else 0
    rt = int(res[1]) if len(res) > 1 else 0
    rr = int(res[2]) if len(res) > 2 else 0
    rb = int(res[3]) if len(res) > 3 else 0

    if frame:
        # Match vitreus.plm drawn frame (8 * 1.35 = 11 px) and strip (40 or 36 * 1.35 * bar_size)
        fpx = int(round(1.35 * 8))
        strip = int(round(1.35 * (36 if seg else 40) * bsize))
        in_l = strip if anchor == "left" else fpx
        in_r = strip if anchor == "right" else fpx
        in_t = strip if anchor == "top" else fpx
        in_b = strip if anchor == "bottom" else fpx
    elif ah:
        # Island auto-hide ON: full edge-to-edge (zero dead wallpaper strip)
        in_l = in_r = in_t = in_b = 0
    else:
        # Island visible: flush below the floating pill (8 top margin + 40 * 1.35 * bar_size + 4 breathing gap)
        in_l, in_r, in_b = rl, rr, rb
        in_t = max(rt, int(math.ceil(8 + 40 * 1.35 * bsize)) + 4)

    sx = mon_x + in_l
    sy = mon_y + in_t
    sw = max(200, mon_w - in_l - in_r)
    sh = max(160, mon_h - in_t - in_b)
    return mon_x, mon_y, mon_w, mon_h, sx, sy, sw, sh, in_t, in_b


def write_lock_rect(lock_file, zone, x, y, w, h):
    try:
        with open(lock_file, "w", encoding="utf-8") as fh:
            json.dump({"zone": zone, "x": int(x), "y": int(y), "w": int(w), "h": int(h)}, fh)
    except Exception:
        pass


def clear_lock_rect(lock_file):
    try:
        if os.path.exists(lock_file):
            os.remove(lock_file)
    except Exception:
        pass


def find_monitor(win, monitors):
    for m in monitors:
        if m.get("id") == win.get("monitor"):
            return m
    return monitors[0] if monitors else None


def apply_maximized(win, mon, sidr_state):
    addr = win["address"]
    tags = win.get("tags") or []
    sel = f"address:{addr}"
    lock_file = os.path.join(state_dir, f"hypr-snap-lock-{addr}.json")
    _, _, _, _, sx, sy, sw, sh, _, _ = safe_rect_for(mon, sidr_state)
    bar_h = get_hyprbar_height(win)

    # hyprbars is part of the window frame above the client area: offset y by bar_h so
    # the titlebar top sits flush at sy and the client bottom sits flush at sy + sh.
    target_x = sx
    target_y = sy + bar_h
    target_w = sw
    target_h = max(120, sh - bar_h)

    if "snapped" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-snapped", window = "{sel}" }})')
    if "compact-bar" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-compact-bar", window = "{sel}" }})')
    if "maximized" not in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "+maximized", window = "{sel}" }})')
    if not win.get("floating", False):
        dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
        time.sleep(0.02)
    write_lock_rect(lock_file, "max", target_x, target_y, target_w, target_h)
    dispatch(f'hl.dsp.window.resize({{ x = {target_w}, y = {target_h}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {target_x}, y = {target_y}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')


monitors = hypr_json(["monitors"])
sidr_state = read_sidr_state()

if mode == "snap-all":
    clients = hypr_json(["clients"])
    for c in clients:
        tags = c.get("tags") or []
        fs = int(c.get("fullscreen", 0) or 0)
        if ("maximized" in tags or fs == 1) and c.get("address"):
            m = find_monitor(c, monitors)
            if m:
                apply_maximized(c, m, sidr_state)
    sys.exit(0)

win = None
if selector:
    clients = hypr_json(["clients"])
    target = selector.removeprefix("address:")
    for c in clients:
        if c.get("address") == target:
            win = c
            break
else:
    win = hypr_json(["activewindow"])

if not win or not win.get("address"):
    sys.exit(0)

addr = win["address"]
ws_name = (win.get("workspace") or {}).get("name", "")
if ws_name.startswith("special:") and mode != "snap":
    sys.exit(0)

mon = find_monitor(win, monitors)
if mon is None:
    sys.exit(0)

tags = win.get("tags") or []
fs = int(win.get("fullscreen", 0) or 0)
is_max = ("maximized" in tags) or (fs == 1)
geom_file = os.path.join(state_dir, f"hypr-max-{addr}.json")
lock_file = os.path.join(state_dir, f"hypr-snap-lock-{addr}.json")
sel = f"address:{addr}"


def resolve_restored_size():
    mon_x, mon_y, mon_w, mon_h, sx, sy, sw, sh, _, _ = safe_rect_for(mon, sidr_state)
    bar_h = get_hyprbar_height(win)
    rw = rh = rx = ry = None
    if os.path.exists(geom_file):
        try:
            with open(geom_file, "r", encoding="utf-8") as fh:
                saved = json.load(fh)
            rx, ry, rw, rh = int(saved["x"]), int(saved["y"]), int(saved["w"]), int(saved["h"])
            os.remove(geom_file)
        except Exception:
            rx = ry = rw = rh = None

    if rw is None or rh is None or rw >= sw - 40 or rh >= sh - 40:
        cls = (win.get("class") or "").lower()
        if cls in ("zen", "zen-alpha", "zen-browser", "firefox", "firefox-esr", "librewolf", "floorp", "chromium", "google-chrome", "brave-browser", "vivaldi-stable", "microsoft-edge", "falkon"):
            rw, rh = int(mon_w * 0.82), int(mon_h * 0.84)
        elif cls in ("org.kde.dolphin", "dolphin", "thunar", "nemo", "pcmanfm", "org.gnome.nautilus", "nautilus"):
            rw, rh = int(mon_w * 0.72), int(mon_h * 0.76)
        elif cls in ("kitty", "alacritty", "foot", "org.wezfurlong.wezterm", "wezterm", "com.mitchellh.ghostty", "ghostty", "org.kde.konsole", "konsole"):
            rw, rh = int(mon_w * 0.68), int(mon_h * 0.72)
        else:
            rw, rh = int(mon_w * 0.70), int(mon_h * 0.75)
        rx = sx + max(0, (sw - rw) // 2)
        ry = sy + max(bar_h + 6, (sh - rh) // 2)
    else:
        rx = max(sx, min(sx + max(0, sw - rw), rx))
        ry = max(sy + bar_h, min(sy + max(0, sh - rh), ry))
    return rx, ry, rw, rh, sy, bar_h, mon_x, mon_y, mon_w, mon_h


if mode == "snap":
    if is_max:
        apply_maximized(win, mon, sidr_state)
    sys.exit(0)

if mode == "drag-restore":
    if not is_max:
        dispatch("hl.dsp.window.drag()")
        sys.exit(0)
    if fs == 1:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
    elif fs == 2:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')
    for tg in ("maximized", "snapped", "compact-bar"):
        if tg in tags:
            dispatch(f'hl.dsp.window.tag({{ tag = "-{tg}", window = "{sel}" }})')
    clear_lock_rect(lock_file)

    _, _, rw, rh, sy, bar_h, mon_x, mon_y, mon_w, mon_h = resolve_restored_size()
    cx, cy = mon_x + mon_w // 2, sy + bar_h + 10
    try:
        cpos = subprocess.check_output(["hyprctl", "cursorpos"], text=True).strip()
        parts = [int(float(p.strip())) for p in cpos.split(",")]
        if len(parts) >= 2:
            cx, cy = parts[0], parts[1]
    except Exception:
        pass
    rx = max(mon_x, min(mon_x + mon_w - rw, cx - rw // 2))
    ry = max(sy + bar_h, min(mon_y + mon_h - rh, cy - 12))
    time.sleep(0.03)
    dispatch(f'hl.dsp.window.resize({{ x = {rw}, y = {rh}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {rx}, y = {ry}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
    dispatch("hl.dsp.window.drag()")
    sys.exit(0)

if is_max:
    if fs == 1:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
    elif fs == 2:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')
    for tg in ("maximized", "snapped", "compact-bar"):
        if tg in tags:
            dispatch(f'hl.dsp.window.tag({{ tag = "-{tg}", window = "{sel}" }})')
    clear_lock_rect(lock_file)
    rx, ry, rw, rh, *_ = resolve_restored_size()
    time.sleep(0.03)
    dispatch(f'hl.dsp.window.resize({{ x = {rw}, y = {rh}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {rx}, y = {ry}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
else:
    if not win.get("floating", False):
        dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
        time.sleep(0.03)
    cur_at = win.get("at") or [120, 80]
    cur_sz = win.get("size") or [1100, 680]
    if "snapped" not in tags and not os.path.exists(geom_file):
        try:
            with open(geom_file, "w", encoding="utf-8") as fh:
                json.dump({"x": int(cur_at[0]), "y": int(cur_at[1]), "w": int(cur_sz[0]), "h": int(cur_sz[1])}, fh)
        except Exception:
            pass
    apply_maximized(win, mon, sidr_state)
PY
