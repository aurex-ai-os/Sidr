#!/usr/bin/env bash
# Toggle macOS-style edge-to-edge floating maximize using Hyprland window tags
# instead of fullscreen:1 lock, so Alt+Tab and overlapping windows stack freely
# without shrinking or click-through glitches.
set -euo pipefail

python3 - "${1:-}" <<'PY'
import json
import os
import subprocess
import sys
import time

selector = sys.argv[1].strip() if len(sys.argv) > 1 else ""
state_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
cfg_path = os.path.expanduser("~/.config/ai-native-shell/config.json")


def hypr_json(args):
    out = subprocess.check_output(["hyprctl", *args, "-j"], text=True)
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
if ws_name.startswith("special:"):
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
if os.path.exists(cfg_path):
    try:
        with open(cfg_path, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        bp = (cfg.get("panel") or {}).get("bar_position")
        if bp in ("top", "bottom"):
            bar_pos = bp
    except Exception:
        pass

bar_h = 34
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
sel = f"address:{addr}"

if is_max:
    if fs == 1:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "maximized", action = "unset", window = "{sel}" }})')
    elif fs == 2:
        dispatch(f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "unset", window = "{sel}" }})')

    if "maximized" in tags:
        dispatch(f'hl.dsp.window.tag({{ tag = "-maximized", window = "{sel}" }})')

    rx = ry = rw = rh = None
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
        ry = mon_y + bar_h + max(28, (target_h - rh) // 2)

    time.sleep(0.05)
    dispatch(f'hl.dsp.window.resize({{ x = {rw}, y = {rh}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {rx}, y = {ry}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
else:
    if not win.get("floating", False):
        dispatch(f'hl.dsp.window.float({{ action = "set", window = "{sel}" }})')
        time.sleep(0.03)

    cur_at = win.get("at") or [mon_x + 120, mon_y + 80]
    cur_sz = win.get("size") or [1100, 680]
    try:
        with open(geom_file, "w", encoding="utf-8") as fh:
            json.dump({"x": int(cur_at[0]), "y": int(cur_at[1]), "w": int(cur_sz[0]), "h": int(cur_sz[1])}, fh)
    except Exception:
        pass

    dispatch(f'hl.dsp.window.tag({{ tag = "+maximized", window = "{sel}" }})')
    time.sleep(0.05)
    dispatch(f'hl.dsp.window.resize({{ x = {target_w}, y = {target_h}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.move({{ x = {target_x}, y = {target_y}, relative = false, window = "{sel}" }})')
    dispatch(f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})')
PY
