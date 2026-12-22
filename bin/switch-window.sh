#!/usr/bin/env bash
# Instant workspace-isolated window switcher for Alt+Tab (handles background & minimized windows)
# Usage: switch-window.sh <forward|backward>
set -euo pipefail

DIRECTION="${1:-forward}"

python3 - "$DIRECTION" <<'PY'
import json
import os
import subprocess
import sys

direction = 1 if (len(sys.argv) < 2 or sys.argv[1] != "backward") else -1

active_ws = json.loads(subprocess.check_output(["hyprctl", "activeworkspace", "-j"], text=True))
ws_id = active_ws.get("id")
mon_id = active_ws.get("monitorID")
if ws_id is None:
    sys.exit(0)

clients = json.loads(subprocess.check_output(["hyprctl", "clients", "-j"], text=True))
try:
    active_win = json.loads(subprocess.check_output(["hyprctl", "activewindow", "-j"], text=True))
except Exception:
    active_win = {}

state_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
ws_map_file = os.path.join(state_dir, "sidr-minimized-ws.tsv")
origin_ws = {}
if os.path.exists(ws_map_file):
    try:
        with open(ws_map_file, "r", encoding="utf-8") as fh:
            for line in fh:
                parts = line.rstrip("\n").split("\t")
                if len(parts) == 2 and parts[1].lstrip("-").isdigit():
                    origin_ws[parts[0]] = int(parts[1])
    except Exception:
        pass

def is_minimized(w):
    tags = w.get("tags") or []
    ws_name = (w.get("workspace") or {}).get("name", "")
    return bool(w.get("hidden")) or ws_name == "special:minimized" or any(t in ("sidr-minimized", "sidr-minimized*") for t in tags)

candidates = []
for w in clients:
    if not w.get("mapped"):
        continue
    ws_obj = w.get("workspace") or {}
    in_active_ws = (ws_obj.get("id") == ws_id)
    in_special_min = (ws_obj.get("name") == "special:minimized") and (origin_ws.get(w.get("address", "")) == ws_id)
    if not (in_active_ws or in_special_min):
        continue
    if mon_id is not None and w.get("monitor") is not None and w.get("monitor") != mon_id:
        continue
    if not w.get("acceptsInput", True) and not w.get("class") and not w.get("title"):
        continue
    candidates.append(w)

if not candidates:
    sys.exit(0)

candidates.sort(key=lambda w: (1 if is_minimized(w) else 0, int(w.get("focusHistoryID", 9999)), w.get("address", "")))

active_addr = active_win.get("address") if (active_win.get("workspace") or {}).get("id") == ws_id else None
active_idx = next((i for i, w in enumerate(candidates) if w.get("address") == active_addr), -1)

if active_idx >= 0:
    target_idx = (active_idx + direction) % len(candidates)
else:
    target_idx = 0 if direction > 0 else len(candidates) - 1

target = candidates[target_idx]
addr = target.get("address")
if not addr:
    sys.exit(0)

sel = f"address:{addr}"
target_ws_name = (target.get("workspace") or {}).get("name", "")
if target_ws_name == "special:minimized":
    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.window.move({{ workspace = {ws_id}, window = "{sel}" }})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    if os.path.exists(ws_map_file):
        try:
            with open(ws_map_file, "r", encoding="utf-8") as fh:
                kept = [ln for ln in fh if not ln.startswith(f"{addr}\t")]
            with open(ws_map_file, "w", encoding="utf-8") as fh:
                fh.writelines(kept)
        except Exception:
            pass
elif is_minimized(target):
    restore_script = next(
        (
            p for p in (
                os.path.expanduser("~/.local/bin/restore-minimized.sh"),
                os.path.expanduser("~/.config/pleamar/shells/vitreus/bin/restore-minimized.sh"),
                os.path.expanduser("~/.config/hypr/scripts/restore-minimized.sh"),
            )
            if os.path.isfile(p) and os.access(p, os.X_OK)
        ),
        "",
    )
    if restore_script:
        subprocess.run([restore_script, sel], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    else:
        subprocess.run(
            ["hyprctl", "dispatch", f"function() if hl and hl.plugin and hl.plugin.sidr and hl.plugin.sidr.restore then return hl.plugin.sidr.restore('{sel}') end end"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )

subprocess.run(["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "{sel}" }})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
subprocess.run(["hyprctl", "dispatch", f'hl.dsp.window.alter_zorder({{ mode = "top", window = "{sel}" }})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
PY
