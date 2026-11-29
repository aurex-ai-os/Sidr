#!/usr/bin/env python3
"""
Event-driven Windows-11 style drag-to-edge snap watcher for Hyprland.
Sleeps in kernel select() at 0% idle CPU; wakes while BTN_LEFT is down,
tracks real window movement drags (never text selection or edge resizes),
emits live ghost preview JSON lines, snaps on mouse release, and triggers Snap Assist.
"""

import fcntl
import glob
import json
import os
import select
import struct
import subprocess
import sys
import time

EV_KEY = 0x01
BTN_LEFT = 0x110
EVIOCGBIT_KEY = 0x80604521
EVIOCGKEY = 0x80604518
EVENT_SIZE = struct.calcsize("llHHI")

SNAP_SCRIPT = os.path.expanduser("~/.config/hypr/scripts/snap-window.sh")
CFG_PATH = os.path.expanduser("~/.config/ai-native-shell/config.json")
STATE_DIR = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"


def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def find_pointer_fds():
    fds = []
    for path in sorted(glob.glob("/dev/input/event*")):
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
            buf = bytearray(96)
            fcntl.ioctl(fd, EVIOCGBIT_KEY, buf)
            if buf[BTN_LEFT // 8] & (1 << (BTN_LEFT % 8)):
                fds.append(fd)
            else:
                os.close(fd)
        except Exception:
            pass
    return fds


def is_btn_left_down(fds):
    buf = bytearray(96)
    for fd in fds:
        try:
            fcntl.ioctl(fd, EVIOCGKEY, buf)
            if buf[BTN_LEFT // 8] & (1 << (BTN_LEFT % 8)):
                return True
        except Exception:
            pass
    return False


def hypr_json(args):
    try:
        out = subprocess.check_output(["hyprctl", *args, "-j"], text=True, stderr=subprocess.DEVNULL)
        return json.loads(out)
    except Exception:
        return None


def get_cursor_pos():
    try:
        raw = subprocess.check_output(["hyprctl", "cursorpos"], text=True, stderr=subprocess.DEVNULL).strip()
        parts = raw.split(",")
        return int(float(parts[0])), int(float(parts[1]))
    except Exception:
        return None


def get_bar_position():
    if os.path.exists(CFG_PATH):
        try:
            with open(CFG_PATH, "r", encoding="utf-8") as fh:
                bp = (json.load(fh).get("panel") or {}).get("bar_position")
                if bp in ("top", "bottom"):
                    return bp
        except Exception:
            pass
    return "top"


def monitor_for_cursor(monitors, cx, cy):
    for m in monitors or []:
        mx = int(m.get("x", 0))
        my = int(m.get("y", 0))
        mw = int(m.get("width", 1920))
        mh = int(m.get("height", 1080))
        if mx <= cx < mx + mw and my <= cy < my + mh:
            return mx, my, mw, mh
    if monitors:
        m = monitors[0]
        return int(m.get("x", 0)), int(m.get("y", 0)), int(m.get("width", 1920)), int(m.get("height", 1080))
    return 0, 0, 1920, 1080


def zone_rect(zone, mx, my, mw, mh, bar_pos):
    bar_h = 34
    gap = 6
    work_y = my + (bar_h if bar_pos == "top" else 0)
    work_h = mh - bar_h
    half_w = (mw - 3 * gap) // 2
    full_h = work_h - 2 * gap
    half_h = (work_h - 3 * gap) // 2
    x_left = mx + gap
    x_right = mx + 2 * gap + half_w
    y_top = work_y + gap
    y_bot = work_y + 2 * gap + half_h

    rects = {
        "max":   (mx + gap, work_y + gap, mw - 2 * gap, work_h - 2 * gap),
        "left":  (x_left,  y_top, half_w, full_h),
        "right": (x_right, y_top, half_w, full_h),
        "tl":    (x_left,  y_top, half_w, half_h),
        "tr":    (x_right, y_top, half_w, half_h),
        "bl":    (x_left,  y_bot, half_w, half_h),
        "br":    (x_right, y_bot, half_w, half_h),
    }
    return rects.get(zone)


def detect_hot_zone(cx, cy, mx, my, mw, mh, bar_pos):
    bar_h = 34
    work_y = my + (bar_h if bar_pos == "top" else 0)
    corner_w = 64
    corner_h = 52

    if cx <= mx + corner_w:
        if cy <= work_y + corner_h:
            return "tl"
        if cy >= my + mh - corner_h:
            return "bl"
    if cx >= mx + mw - corner_w:
        if cy <= work_y + corner_h:
            return "tr"
        if cy >= my + mh - corner_h:
            return "br"

    if bar_pos == "top" and cy <= my + bar_h + 10 and (mx + corner_w) < cx < (mx + mw - corner_w):
        return "max"
    if bar_pos == "bottom" and cy <= my + 14 and (mx + corner_w) < cx < (mx + mw - corner_w):
        return "max"

    if cx <= mx + 12:
        return "left"
    if cx >= mx + mw - 12:
        return "right"

    return ""


def unsnap_under_cursor(win, cx, cy, mx, my, mw, mh, bar_pos):
    addr = win.get("address", "")
    sel = f"address:{addr}"
    geom_file = os.path.join(STATE_DIR, f"hypr-max-{addr}.json")
    rw = rh = None
    if os.path.exists(geom_file):
        try:
            with open(geom_file, "r", encoding="utf-8") as fh:
                saved = json.load(fh)
            rw, rh = int(saved["w"]), int(saved["h"])
            os.remove(geom_file)
        except Exception:
            rw = rh = None
    if not rw or not rh or rw >= mw - 40 or rh >= mh - 70:
        cls = (win.get("class") or "").lower()
        if cls in ("zen", "firefox", "chromium", "google-chrome"):
            rw, rh = int(mw * 0.68), int(mh * 0.74)
        else:
            rw, rh = int(mw * 0.60), int(mh * 0.66)

    bar_h = 34
    min_y = my + (bar_h + 28 if bar_pos == "top" else 0)
    rx = max(mx, min(mx + mw - rw, cx - rw // 2))
    ry = max(min_y, min(my + mh - rh, cy - 12))
    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.window.tag({{ tag = "-snapped", window = "{sel}" }})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.window.resize({{ x = {rw}, y = {rh}, relative = false, window = "{sel}" }})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.window.move({{ x = {rx}, y = {ry}, relative = false, window = "{sel}" }})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return [rw, rh]


def acquire_singleton():
    pid_path = os.path.join(STATE_DIR, "snap-drag-watch.pid")
    if os.path.exists(pid_path):
        try:
            with open(pid_path, "r", encoding="utf-8") as fh:
                old_pid = int(fh.read().strip() or 0)
            if old_pid > 0 and old_pid != os.getpid():
                os.kill(old_pid, 15)
                time.sleep(0.05)
        except Exception:
            pass
    try:
        with open(pid_path, "w", encoding="utf-8") as fh:
            fh.write(str(os.getpid()))
    except Exception:
        pass


def main():
    acquire_singleton()
    fds = find_pointer_fds()
    if not fds:
        while not fds:
            time.sleep(2)
            fds = find_pointer_fds()

    comp_map = {
        "left": "right",
        "right": "left",
        "tl": "tr",
        "tr": "tl",
        "bl": "br",
        "br": "bl",
    }

    was_down = False
    press_addr = ""
    press_at = None
    press_sz = None
    press_tags = []
    dragging = False
    resizing = False
    unsnapped = False
    last_zone = ""
    last_mon = (0, 0, 1920, 1080)
    bar_pos = "top"
    monitors = hypr_json(["monitors"]) or []

    while True:
        timeout = 0.025 if was_down else None
        try:
            ready, _, _ = select.select(fds, [], [], timeout)
        except Exception:
            break

        for fd in ready:
            try:
                os.read(fd, EVENT_SIZE * 64)
            except BlockingIOError:
                pass
            except Exception:
                pass

        down = is_btn_left_down(fds)

        if down and not was_down:
            was_down = True
            dragging = False
            resizing = False
            unsnapped = False
            last_zone = ""
            bar_pos = get_bar_position()
            monitors = hypr_json(["monitors"]) or monitors
            aw = hypr_json(["activewindow"])
            if aw and aw.get("address") and not (aw.get("workspace") or {}).get("name", "").startswith("special:"):
                press_addr = aw["address"]
                press_at = aw.get("at")
                press_sz = aw.get("size")
                press_tags = aw.get("tags") or []
            else:
                press_addr = ""
                press_at = None
                press_sz = None
                press_tags = []

        elif down and was_down and press_addr and not resizing:
            aw = hypr_json(["activewindow"])
            if aw and aw.get("address") == press_addr:
                cur_at = aw.get("at")
                cur_sz = aw.get("size")
                if cur_sz and press_sz and (abs(cur_sz[0] - press_sz[0]) > 2 or abs(cur_sz[1] - press_sz[1]) > 2):
                    resizing = True
                    if last_zone:
                        last_zone = ""
                        emit({"type": "preview", "zone": ""})
                    continue

                if cur_at and press_at and (abs(cur_at[0] - press_at[0]) > 4 or abs(cur_at[1] - press_at[1]) > 4):
                    dragging = True

                if dragging:
                    cpos = get_cursor_pos()
                    if cpos:
                        cx, cy = cpos
                        mx, my, mw, mh = monitor_for_cursor(monitors, cx, cy)
                        last_mon = (mx, my, mw, mh)
                        if "snapped" in press_tags and not unsnapped:
                            unsnapped = True
                            press_sz = unsnap_under_cursor(aw, cx, cy, mx, my, mw, mh, bar_pos)
                            continue
                        zone = detect_hot_zone(cx, cy, mx, my, mw, mh, bar_pos)
                        if zone != last_zone:
                            last_zone = zone
                            if zone:
                                r = zone_rect(zone, mx, my, mw, mh, bar_pos)
                                if r:
                                    emit({"type": "preview", "zone": zone, "x": r[0], "y": r[1], "w": r[2], "h": r[3]})
                            else:
                                emit({"type": "preview", "zone": ""})

        elif not down and was_down:
            was_down = False
            snapped_addr = press_addr
            snap_zone = last_zone
            mon_box = last_mon
            dragging_now = dragging and not resizing
            press_addr = ""
            dragging = False
            resizing = False
            unsnapped = False
            last_zone = ""

            if snap_zone:
                emit({"type": "preview", "zone": ""})
                if dragging_now and snapped_addr:
                    subprocess.Popen([SNAP_SCRIPT, f"address:{snapped_addr}", snap_zone], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    if snap_zone in comp_map:
                        next_z = comp_map[snap_zone]
                        r = zone_rect(next_z, mon_box[0], mon_box[1], mon_box[2], mon_box[3], bar_pos)
                        if r:
                            emit({
                                "type": "assist",
                                "sourceAddr": snapped_addr,
                                "zones": [next_z],
                                "zone": next_z,
                                "x": r[0],
                                "y": r[1],
                                "w": r[2],
                                "h": r[3],
                            })

    for fd in fds:
        try:
            os.close(fd)
        except Exception:
            pass


if __name__ == "__main__":
    main()
