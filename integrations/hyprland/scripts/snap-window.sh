#!/usr/bin/env bash
# Snap a Hyprland window cleanly into Windows-11 style zones (max, left, right, quarters, 2/3+1/3, 3-cols)
# while accounting for TopPanel (34px) and hyprbars (28px) height and preserving pre-snap floating geometry.
# Usage:
#   snap-window.sh <address:0x...|active> <zone> [target_workspace_id]
set -euo pipefail

python3 - "$@" <<'PY'
import json
import os
import subprocess
import sys
import time

selector = sys.argv[1].strip() if len(sys.argv) > 1 else "active"
zone = (sys.argv[2].strip().lower() if len(sys.argv) > 2 else "max")
target_ws_arg = sys.argv[3].strip() if len(sys.argv) > 3 else ""

state_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
cfg_path = os.path.expanduser("~/.config/ai-native-shell/config.json")


def hypr_json(args):
    out = subprocess.check_output(["hyprctl", *args, "-j"], text=True)
    return json.loads(out)


def dispatch(expr):
    subprocess.run(["hyprctl", "dispatch", expr], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


win = None
if selector and selector != "active":
    target = selector.removeprefix("address:")
    for c in hypr_json(["clients"]):
        if c.get("address") == target:
            win = c
            break
else:
    win = hypr_json(["activewindow"])

if not win or not win.get("address"):
    sys.exit(0)

addr = win["address"]
sel = f"address:{addr}"
ws_name = (win.get("workspace") or {}).get("name", "")

# Determine target monitor & workspace
monitors = hypr_json(["monitors"])
active_ws = hypr_json(["activeworkspace"])
target_ws = int(target_ws_arg) if target_ws_arg.isdigit() else int(active_ws.get("id", 1))
mon_id = active_ws.get("monitorID", win.get("monitor"))
mon = None
for m in monitors:
    if m.get("id") == mon_id:
        mon = m
        break
if mon is None and monitors:
    mon = monitors[0]
if mon is None:
    sys.exit(0)

bar_pos = "top"
panel_h = 38
if os.path.exists(cfg_path):
    try:
        with open(cfg_path, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        p_cfg = cfg.get("panel") or {}
        bp = p_cfg.get("bar_position")
        if bp in ("top", "bottom"):
            bar_pos = bp
        ph = int(p_cfg.get("height", 38) or 38)
        if ph >= 24:
            panel_h = ph
    except Exception:
        pass

max_bar_h = 34
float_bar_h = panel_h + 8
hyprbar_h = 28 if b"hyprbars" in subprocess.run(["hyprctl", "plugins", "list"], capture_output=True).stdout.lower() else 0
border_w = 2
try:
    b_out = subprocess.check_output(["hyprctl", "getoption", "general:border_size", "-j"], text=True, stderr=subprocess.DEVNULL)
    border_w = max(0, int(json.loads(b_out).get("int", 2)))
except Exception:
    pass
gap = 8
mon_x = int(mon.get("x", 0))
mon_y = int(mon.get("y", 0))
mon_w = int(mon.get("width", 1920))
mon_h = int(mon.get("height", 1080))
max_work_y = mon_y + (max_bar_h if bar_pos == "top" else 0)
max_work_h = mon_h - max_bar_h
work_y = mon_y + (float_bar_h if bar_pos == "top" else 0)
work_h = mon_h - float_bar_h

tags = win.get("tags") or []
fs = int(win.get("fullscreen", 0) or 0)
was_special = ws_name.startswith("special:")
lock_file = os.path.join(state_dir, f"hypr-snap-lock-{addr}.json")


def write_lock_rect(z, x, y, w, h):
    try:
        with open(lock_file, "w", encoding="utf-8") as fh:
            json.dump({"zone": z, "x": int(x), "y": int(y), "w": int(w), "h": int(h)}, fh)
    except Exception:
        pass


def sync_quickshell():
    subprocess.Popen(
        [
            "quickshell",
            "ipc",
            "-p",
            os.path.expanduser("~/projects/ai-native-shell/shell/shell.qml"),
            "call",
            "shell",
            "syncWindowState",
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


if was_special:
    dispatch(f'hl.dsp.window.move({{ workspace = {target_ws}, window = "{sel}" }})')
    time.sleep(0.03)

if zone == "max":
    geom_file = os.path.join(state_dir, f"hypr-max-{addr}.json")
    if "maximized" not in tags and "snapped" not in tags and fs == 0 and not os.path.exists(geom_file):
        cur_at = win.get("at") or [mon_x + 120, mon_y + 80]
        cur_sz = win.get("size") or [1100, 680]
        try:
            with open(geom_file, "w", encoding="utf-8") as fh:
                json.dump({"x": int(cur_at[0]), "y": int(cur_at[1]), "w": int(cur_sz[0]), "h": int(cur_sz[1])}, fh)
        except Exception:
            pass
    if "snapped" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-snapped", window = "{sel}" }})')
    if "compact-bar" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-compact-bar", window = "{sel}" }})')
    if fs == 1:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
    elif fs == 2:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')
    if not win.get("floating", False):
        dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
    if "maximized" not in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "+maximized", window = "{sel}" }})')
    write_lock_rect("max", mon_x, max_work_y, mon_w, max_work_h)
    time.sleep(0.04)
    dispatch(f'hl.dsp.window.resize({{ x = {mon_w}, y = {max_work_h}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {mon_x}, y = {max_work_y}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.focus({{ window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
    sync_quickshell()
    sys.exit(0)

# Save original floating size once before first snap
geom_file = os.path.join(state_dir, f"hypr-max-{addr}.json")
if "maximized" not in tags and "snapped" not in tags and fs == 0 and not os.path.exists(geom_file):
    cur_at = win.get("at") or [mon_x + 120, mon_y + 80]
    cur_sz = win.get("size") or [1100, 680]
    try:
        with open(geom_file, "w", encoding="utf-8") as fh:
            json.dump({"x": int(cur_at[0]), "y": int(cur_at[1]), "w": int(cur_sz[0]), "h": int(cur_sz[1])}, fh)
    except Exception:
        pass

if fs == 1:
    dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
elif fs == 2:
    dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')
if "maximized" in tags:
    dispatch(f'hl.dsp.window.tag({{ tag = "-maximized", window = "{sel}" }})')
if "compact-bar" in tags:
    dispatch(f'hl.dsp.window.tag({{ tag = "-compact-bar", window = "{sel}" }})')
if not win.get("floating", False):
    dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
if "snapped" not in tags:
    dispatch(f'hl.dsp.window.tag({{ tag = "+snapped", window = "{sel}" }})')

# Visual zone rects (outer visual rect including hyprbar top chrome)
half_w = (mon_w - 3 * gap) // 2
two_third_w = int((mon_w - 3 * gap) * 2 / 3)
one_third_w = (mon_w - 3 * gap) - two_third_w
col_w = (mon_w - 4 * gap) // 3
full_h = work_h - 2 * gap
half_h = (work_h - 3 * gap) // 2

x_left = mon_x + gap
x_right = mon_x + 2 * gap + half_w
x_right13 = mon_x + 2 * gap + two_third_w
x_col1 = mon_x + gap
x_col2 = mon_x + 2 * gap + col_w
x_col3 = mon_x + 3 * gap + 2 * col_w

y_top = work_y + gap
y_bot = work_y + 2 * gap + half_h

zones = {
    "left":    (x_left,    y_top, half_w,      full_h),
    "right":   (x_right,   y_top, half_w,      full_h),
    "top":     (x_left,    y_top, mon_w - 2 * gap, half_h),
    "bottom":  (x_left,    y_bot, mon_w - 2 * gap, half_h),
    "tl":      (x_left,    y_top, half_w,      half_h),
    "tr":      (x_right,   y_top, half_w,      half_h),
    "bl":      (x_left,    y_bot, half_w,      half_h),
    "br":      (x_right,   y_bot, half_w,      half_h),
    "left23":  (x_left,    y_top, two_third_w, full_h),
    "right13": (x_right13, y_top, one_third_w, full_h),
    "col1":    (x_col1,    y_top, col_w,       full_h),
    "col2":    (x_col2,    y_top, col_w,       full_h),
    "col3":    (x_col3,    y_top, mon_w - gap - (x_col3 - mon_x), full_h),
}

if zone not in zones:
    sys.exit(0)

vx, vy, vw, vh = zones[zone]
cx = int(vx + border_w)
cy = int(vy + hyprbar_h + border_w)
cw = max(240, int(vw - 2 * border_w))
ch = max(180, int(vh - hyprbar_h - 2 * border_w))
final_x, final_y, final_w, final_h = cx, cy, cw, ch

time.sleep(0.03)
dispatch(f'hl.dsp.window.resize({{ x = {cw}, y = {ch}, relative = false, window = "{sel}" }})')
dispatch(f'hl.dsp.window.move({{ x = {cx}, y = {cy}, relative = false, window = "{sel}" }})')

# If client enforces an XDG min_height taller than ch (e.g., Zen Browser in quarter splits),
# hide hyprbars via +compact-bar so all 28px of titlebar height stays inside the zone without overflow.
if hyprbar_h > 0:
    time.sleep(0.05)
    for c in hypr_json(["clients"]):
        if c.get("address") == addr:
            act_h = int((c.get("size") or [0, ch])[1])
            if act_h > ch:
                dispatch(f'hl.dsp.window.tag({{ tag = "+compact-bar", window = "{sel}" }})')
                no_bar_cy = int(vy + border_w)
                no_bar_ch = max(ch, min(int(vh - 2 * border_w), act_h))
                final_y, final_h = no_bar_cy, no_bar_ch
                time.sleep(0.03)
                dispatch(f'hl.dsp.window.resize({{ x = {cw}, y = {no_bar_ch}, relative = false, window = "{sel}" }})')
                dispatch(f'hl.dsp.window.move({{ x = {cx}, y = {no_bar_cy}, relative = false, window = "{sel}" }})')
            break

write_lock_rect(zone, final_x, final_y, final_w, final_h)
dispatch(f'hl.dsp.focus({{ window = "{sel}" }})')
dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
sync_quickshell()
PY
