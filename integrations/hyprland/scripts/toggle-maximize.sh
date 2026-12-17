#!/usr/bin/env bash
# Toggle macOS-style edge-to-edge floating maximize using Hyprland window tags
# instead of fullscreen:1 lock, so Alt+Tab and overlapping windows stack freely
# without shrinking or click-through glitches.
# Usage:
#   toggle-maximize.sh [address:0x...]
#   toggle-maximize.sh --snap [address:0x...]
#   toggle-maximize.sh --drag-restore [address:0x...]
set -euo pipefail

python3 - "$@" <<'PY'
import json
import os
import subprocess
import sys
import time

args = sys.argv[1:]
mode = "toggle"
selector = ""
for a in args:
    if a in ("--snap", "--drag-restore", "--toggle"):
        mode = a.lstrip("-")
    elif not selector:
        selector = a.strip()

state_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
cfg_path = os.path.expanduser("~/.config/ai-native-shell/config.json")


def hypr_json(cmd_args):
    out = subprocess.check_output(["hyprctl", *cmd_args, "-j"], text=True)
    return json.loads(out)


def dispatch(expr):
    subprocess.run(["hyprctl", "dispatch", expr], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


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

monitors = hypr_json(["monitors"])
mon = None
for m in monitors:
    if m.get("id") == win.get("monitor"):
        mon = m
        break
if mon is None and monitors:
    mon = monitors[0]
if mon is None:
    sys.exit(0)

bar_pos = "top"
bar_style = "minimal-pills"
if os.path.exists(cfg_path):
    try:
        with open(cfg_path, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        p_cfg = cfg.get("panel") or {}
        bp = p_cfg.get("bar_position")
        if bp in ("top", "bottom"):
            bar_pos = bp
        bs = p_cfg.get("bar_style")
        if isinstance(bs, str) and bs:
            bar_style = bs
    except Exception:
        pass

if bar_style == "ricelin":
    # Ricelin's pill is top-anchored (38px height + 8px top gap = 46px); leave clear margin
    bar_pos = "top"
    reserved = mon.get("reserved") or [0, 0, 0, 0]
    reserved_top = int(reserved[1]) if len(reserved) > 1 else 0
    bar_h = max(48, reserved_top)
else:
    bar_h = 34
hyprbar_h = 28
mon_x = int(mon.get("x", 0))
mon_y = int(mon.get("y", 0))
mon_w = int(mon.get("width", 1920))
mon_h = int(mon.get("height", 1080))

target_x = mon_x
target_y = mon_y + (bar_h if bar_pos == "top" else 0)
target_w = mon_w
target_h = mon_h - bar_h

tags = win.get("tags") or []
fs = int(win.get("fullscreen", 0) or 0)
is_max = ("maximized" in tags) or (fs == 1)

geom_file = os.path.join(state_dir, f"hypr-max-{addr}.json")
lock_file = os.path.join(state_dir, f"hypr-snap-lock-{addr}.json")
sel = f"address:{addr}"


def write_lock_rect(zone, x, y, w, h):
    try:
        with open(lock_file, "w", encoding="utf-8") as fh:
            json.dump({"zone": zone, "x": int(x), "y": int(y), "w": int(w), "h": int(h)}, fh)
    except Exception:
        pass


def clear_lock_rect():
    try:
        if os.path.exists(lock_file):
            os.remove(lock_file)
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


def apply_maximized_geometry():
    if "snapped" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-snapped", window = "{sel}" }})')
    if "compact-bar" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-compact-bar", window = "{sel}" }})')
    if "maximized" not in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "+maximized", window = "{sel}" }})')
    if not win.get("floating", False):
        dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
        time.sleep(0.02)
    write_lock_rect("max", target_x, target_y, target_w, target_h)
    dispatch(f'hl.dsp.window.resize({{ x = {target_w}, y = {target_h}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {target_x}, y = {target_y}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
    sync_quickshell()


def resolve_restored_size():
    rw = rh = rx = ry = None
    if os.path.exists(geom_file):
        try:
            with open(geom_file, "r", encoding="utf-8") as fh:
                saved = json.load(fh)
            rx, ry, rw, rh = int(saved["x"]), int(saved["y"]), int(saved["w"]), int(saved["h"])
            os.remove(geom_file)
        except Exception:
            rx = ry = rw = rh = None

    if rw is None or rh is None or rw >= target_w - 40 or rh >= target_h - 40:
        cls = (win.get("class") or "").lower()
        if cls in ("zen", "firefox", "chromium", "google-chrome"):
            rw = int(mon_w * 0.68)
            rh = int(mon_h * 0.74)
        else:
            rw = int(mon_w * 0.60)
            rh = int(mon_h * 0.66)
        rx = mon_x + (mon_w - rw) // 2
        ry = mon_y + bar_h + max(hyprbar_h + 4, (target_h - rh) // 2)
    else:
        min_y = mon_y + (bar_h + hyprbar_h if bar_pos == "top" else 0)
        max_x = mon_x + max(0, mon_w - rw)
        max_y = mon_y + max(0, mon_h - rh - (bar_h if bar_pos == "bottom" else 0))
        rx = max(mon_x, min(max_x, rx))
        ry = max(min_y, min(max_y, ry))
    return rx, ry, rw, rh


if mode == "snap":
    if is_max:
        apply_maximized_geometry()
    sys.exit(0)

if mode == "drag-restore":
    if not is_max:
        dispatch("hl.dsp.window.drag()")
        sys.exit(0)
    if fs == 1:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
    elif fs == 2:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')
    if "maximized" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-maximized", window = "{sel}" }})')
    if "snapped" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-snapped", window = "{sel}" }})')
    if "compact-bar" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-compact-bar", window = "{sel}" }})')
    clear_lock_rect()

    _, _, rw, rh = resolve_restored_size()
    cx = mon_x + mon_w // 2
    cy = mon_y + bar_h + hyprbar_h + 10
    try:
        cpos = subprocess.check_output(["hyprctl", "cursorpos"], text=True).strip()
        parts = [int(float(p.strip())) for p in cpos.split(",")]
        if len(parts) >= 2:
            cx, cy = parts[0], parts[1]
    except Exception:
        pass

    min_y = mon_y + (bar_h + hyprbar_h if bar_pos == "top" else 0)
    rx = max(mon_x, min(mon_x + mon_w - rw, cx - rw // 2))
    ry = max(min_y, min(mon_y + mon_h - rh, cy - 12))
    time.sleep(0.03)
    dispatch(f'hl.dsp.window.resize({{ x = {rw}, y = {rh}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {rx}, y = {ry}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
    sync_quickshell()
    dispatch("hl.dsp.window.drag()")
    sys.exit(0)

if is_max:
    if fs == 1:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
    elif fs == 2:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')

    if "maximized" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-maximized", window = "{sel}" }})')
    if "snapped" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-snapped", window = "{sel}" }})')
    if "compact-bar" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-compact-bar", window = "{sel}" }})')
    clear_lock_rect()

    rx, ry, rw, rh = resolve_restored_size()
    time.sleep(0.03)
    dispatch(f'hl.dsp.window.resize({{ x = {rw}, y = {rh}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {rx}, y = {ry}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
    sync_quickshell()
else:
    if not win.get("floating", False):
        dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
        time.sleep(0.03)

    cur_at = win.get("at") or [mon_x + 120, mon_y + 80]
    cur_sz = win.get("size") or [1100, 680]
    if "snapped" not in tags and not os.path.exists(geom_file):
        try:
            with open(geom_file, "w", encoding="utf-8") as fh:
                json.dump({"x": int(cur_at[0]), "y": int(cur_at[1]), "w": int(cur_sz[0]), "h": int(cur_sz[1])}, fh)
        except Exception:
            pass

    apply_maximized_geometry()
PY
