#!/usr/bin/env python3
"""Windows Precision Touchpad Gestures & Hyprland Lua Gesture Generator for Sidr.

Provides all Windows 10/11 Precision Touchpad gestures (3-finger & 4-finger swipes,
3-finger & 4-finger taps, 2-finger pinch, and touchpad ergonomics), persists user
preferences in ~/.config/ai-native-shell/gestures.json, generates Hyprland Lua
configuration (~/.config/hypr/lua/gestures.lua and repo integrations/hyprland/gestures.lua),
implements smart Windows-style "Show Desktop" toggling, and runs an optional zero-CPU
libevdev tap daemon for 3-finger / 4-finger touchpad taps when enabled.
"""

from __future__ import annotations

import argparse
import contextlib
import copy
import errno
import glob
import json
import os
import select
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

try:
    import libevdev  # type: ignore[import-untyped]
    from libevdev import EV_ABS, EV_KEY
except ImportError:
    libevdev = None
    EV_ABS = EV_KEY = None

CONFIG_DIR = Path.home() / ".config" / "ai-native-shell"
CONFIG_PATH = CONFIG_DIR / "gestures.json"
CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")) / "ai-native-shell"
PID_PATH = CACHE_DIR / "sidr-gestures.pid"
LOG_PATH = CACHE_DIR / "sidr-gestures.log"
RUNTIME_DIR = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
SHOW_DESKTOP_STATE = RUNTIME_DIR / "sidr-show-desktop.json"

# Preserve logical symlink path (e.g. ~/projects/ai-native-shell) so `quickshell ipc -p`
# matches running instances launched via symlink rather than resolved target path
REPO_ROOT = Path(os.path.abspath(__file__)).parent.parent
if not (REPO_ROOT / "shell" / "shell.qml").exists():
    REPO_ROOT = Path(__file__).resolve().parent.parent
SHELL_QML = REPO_ROOT / "shell" / "shell.qml"
DEFAULT_HYPR_LUA = Path.home() / ".config" / "hypr" / "lua" / "gestures.lua"
REPO_HYPR_LUA = REPO_ROOT / "integrations" / "hyprland" / "gestures.lua"

GESTURE_SLOTS: tuple[str, ...] = (
    "swipe_3_up",
    "swipe_3_down",
    "swipe_3_left",
    "swipe_3_right",
    "tap_3",
    "swipe_4_up",
    "swipe_4_down",
    "swipe_4_horizontal",
    "tap_4",
    "pinch_2_in",
    "pinch_2_out",
)

ACTION_CATALOG: list[dict[str, str]] = [
    {"id": "overview", "label": "Task View (Mission Control)", "category": "Windows"},
    {"id": "show_desktop", "label": "Show Desktop (Toggle Minimize All)", "category": "Windows"},
    {"id": "switch_apps_next", "label": "Switch Apps (Next Window)", "category": "Windows"},
    {"id": "switch_apps_prev", "label": "Switch Apps (Previous Window)", "category": "Windows"},
    {
        "id": "workspace_swipe",
        "label": "Switch Virtual Desktops (1:1 Swipe)",
        "category": "Workspaces",
    },
    {"id": "workspace_next", "label": "Next Virtual Desktop", "category": "Workspaces"},
    {"id": "workspace_prev", "label": "Previous Virtual Desktop", "category": "Workspaces"},
    {"id": "minimize_active", "label": "Minimize Active Window (Genie)", "category": "Windows"},
    {"id": "restore_minimized", "label": "Restore Last Minimized Window", "category": "Windows"},
    {"id": "maximize_toggle", "label": "Maximize / Restore Window", "category": "Windows"},
    {"id": "snap_layouts", "label": "Snap Layouts (Windows 11 Grid)", "category": "Windows"},
    {"id": "close_window", "label": "Close Active Window", "category": "Windows"},
    {"id": "search_scout", "label": "Search (Sidr Scout)", "category": "Shell"},
    {"id": "notifications", "label": "Action / Notification Center", "category": "Shell"},
    {"id": "quick_settings", "label": "Quick Settings", "category": "Shell"},
    {"id": "ask_ai", "label": "Ask Sidr AI", "category": "Shell"},
    {"id": "screenshot", "label": "Capture Screenshot HUD", "category": "Media"},
    {"id": "media_play_pause", "label": "Media Play / Pause", "category": "Media"},
    {"id": "volume_up", "label": "Volume Up", "category": "Media"},
    {"id": "volume_down", "label": "Volume Down", "category": "Media"},
    {"id": "close_overview", "label": "Close Task View / Overview", "category": "Windows"},
    {"id": "middle_click", "label": "Middle Mouse Click (Native Tap)", "category": "Pointer"},
    {"id": "none", "label": "Disabled", "category": "Other"},
    {"id": "custom", "label": "Custom Shell Command", "category": "Other"},
]

VALID_ACTION_IDS = frozenset(item["id"] for item in ACTION_CATALOG)

PRESETS: dict[str, dict[str, Any]] = {
    "windows_11": {
        "name": "Windows 11 Precision",
        "description": "Authentic Windows 11 touchpad: 3-finger Task View, Show Desktop, App Switch & Search tap; 4-finger Virtual Desktops & Notification Center.",
        "actions": {
            "swipe_3_up": "overview",
            "swipe_3_down": "show_desktop",
            "swipe_3_left": "switch_apps_next",
            "swipe_3_right": "switch_apps_prev",
            "tap_3": "search_scout",
            "swipe_4_up": "maximize_toggle",
            "swipe_4_down": "minimize_active",
            "swipe_4_horizontal": "workspace_swipe",
            "tap_4": "notifications",
            "pinch_2_in": "overview",
            "pinch_2_out": "close_overview",
        },
    },
    "windows_workspaces": {
        "name": "Windows Workspaces First",
        "description": "3-finger horizontal switches virtual desktops 1:1; 4-finger horizontal switches apps; 3-finger tap middle-clicks.",
        "actions": {
            "swipe_3_up": "overview",
            "swipe_3_down": "show_desktop",
            "swipe_3_left": "workspace_next",
            "swipe_3_right": "workspace_prev",
            "tap_3": "middle_click",
            "swipe_4_up": "maximize_toggle",
            "swipe_4_down": "minimize_active",
            "swipe_4_horizontal": "switch_apps_next",
            "tap_4": "notifications",
            "pinch_2_in": "overview",
            "pinch_2_out": "close_overview",
        },
    },
    "sidr_power": {
        "name": "Sidr Power User",
        "description": "3-finger tap asks Sidr AI, 4-finger tap opens Quick Settings, 4-finger up opens Snap Layouts.",
        "actions": {
            "swipe_3_up": "overview",
            "swipe_3_down": "minimize_active",
            "swipe_3_left": "switch_apps_next",
            "swipe_3_right": "switch_apps_prev",
            "tap_3": "ask_ai",
            "swipe_4_up": "snap_layouts",
            "swipe_4_down": "show_desktop",
            "swipe_4_horizontal": "workspace_swipe",
            "tap_4": "quick_settings",
            "pinch_2_in": "overview",
            "pinch_2_out": "close_overview",
        },
    },
}


def default_config() -> dict[str, Any]:
    return {
        "schema_version": 1,
        "enabled": True,
        "active_preset": "windows_11",
        "natural_scroll": True,
        "tap_to_click": True,
        "tap_and_drag": True,
        "drag_lock": False,
        "disable_while_typing": True,
        "clickfinger_behavior": True,
        "scroll_factor": 1.0,
        "sensitivity": 0.0,
        "swipe_distance": 300,
        "swipe_invert": True,
        "actions": dict(PRESETS["windows_11"]["actions"]),
        "custom_commands": {slot: "" for slot in GESTURE_SLOTS},
    }


def sanitize_config(raw: dict[str, Any] | None) -> dict[str, Any]:
    cfg = default_config()
    if not isinstance(raw, dict):
        return cfg

    for bool_key in (
        "enabled",
        "natural_scroll",
        "tap_to_click",
        "tap_and_drag",
        "drag_lock",
        "disable_while_typing",
        "clickfinger_behavior",
        "swipe_invert",
    ):
        if isinstance(raw.get(bool_key), bool):
            cfg[bool_key] = raw[bool_key]

    preset = str(raw.get("active_preset") or "windows_11").strip()
    if preset in PRESETS or preset == "custom":
        cfg["active_preset"] = preset

    try:
        sf = float(raw.get("scroll_factor", cfg["scroll_factor"]))
        cfg["scroll_factor"] = round(max(0.2, min(3.0, sf)), 2)
    except (TypeError, ValueError):
        pass

    try:
        sens = float(raw.get("sensitivity", cfg["sensitivity"]))
        cfg["sensitivity"] = round(max(-1.0, min(1.0, sens)), 2)
    except (TypeError, ValueError):
        pass

    try:
        dist = int(raw.get("swipe_distance", cfg["swipe_distance"]))
        cfg["swipe_distance"] = max(120, min(700, dist))
    except (TypeError, ValueError):
        pass

    raw_actions = raw.get("actions")
    if isinstance(raw_actions, dict):
        for slot in GESTURE_SLOTS:
            val = str(raw_actions.get(slot, cfg["actions"][slot])).strip()
            if val in VALID_ACTION_IDS:
                cfg["actions"][slot] = val

    raw_custom = raw.get("custom_commands")
    if isinstance(raw_custom, dict):
        for slot in GESTURE_SLOTS:
            val = raw_custom.get(slot, "")
            if isinstance(val, str):
                cfg["custom_commands"][slot] = val.strip()[:400]

    return cfg


def load_config(path: Path | None = None) -> dict[str, Any]:
    target = path or CONFIG_PATH
    if not target.is_file():
        return default_config()
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
        return sanitize_config(data)
    except (OSError, json.JSONDecodeError):
        return default_config()


def save_config(cfg: dict[str, Any], path: Path | None = None) -> dict[str, Any]:
    clean = sanitize_config(cfg)
    target = path or CONFIG_PATH
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_name(target.name + ".tmp")
    tmp.write_text(json.dumps(clean, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, target)
    return clean


def _lua_escape(text: str) -> str:
    return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def _portable_path(p: Path) -> str:
    home = str(Path.home())
    s = str(p)
    if s.startswith(home + "/"):
        return "$HOME/" + s[len(home) + 1 :]
    return s


def _resolve_shell_command(action_id: str, custom_cmd: str = "") -> str:
    shell_qml = _portable_path(SHELL_QML)
    qipc = f'quickshell ipc -p "{shell_qml}" call shell'
    home_scripts = "$HOME/.config/hypr/scripts"
    self_py = f'python3 "{_portable_path(Path(__file__).resolve())}"'

    mapping = {
        "overview": f"{qipc} toggleOverview",
        "close_overview": f"{qipc} closeOverview",
        "show_desktop": f"{self_py} show-desktop",
        "switch_apps_next": "hyprctl dispatch cyclenext",
        "switch_apps_prev": "hyprctl dispatch cyclenext prev",
        "workspace_next": "hyprctl dispatch workspace e+1",
        "workspace_prev": "hyprctl dispatch workspace e-1",
        "minimize_active": f'"{home_scripts}/minimize-active.sh"',
        "restore_minimized": f'"{home_scripts}/restore-minimized.sh"',
        "maximize_toggle": f'"{home_scripts}/toggle-maximize.sh"',
        "snap_layouts": f"{qipc} toggleSnapLayouts",
        "close_window": "hyprctl dispatch killactive",
        "search_scout": f"{qipc} toggleLauncher",
        "notifications": f"{qipc} toggleNotifications",
        "quick_settings": f"{qipc} toggleQuickSettings",
        "ask_ai": f"{qipc} toggleAiOverlay",
        "screenshot": f"{qipc} toggleCapture",
        "media_play_pause": "playerctl play-pause",
        "volume_up": "wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+",
        "volume_down": "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-",
    }
    if action_id == "custom":
        return custom_cmd.strip()
    return mapping.get(action_id, "")


def render_hyprland_lua(cfg: dict[str, Any]) -> str:
    """Render Hyprland 0.57+ Lua configuration for touchpad & Precision gestures."""
    clean = sanitize_config(cfg)
    lines: list[str] = [
        "-- Sidr Precision Touchpad & Windows Gestures (auto-generated by sidr-gestures.py)",
        "-- Do not edit manually; changes are managed from Sidr Settings -> Touchpad & Gestures.",
        "",
        "hl.config({",
        "    input = {",
        f"        sensitivity = {clean['sensitivity']},",
        "        touchpad = {",
        f"            natural_scroll = {'true' if clean['natural_scroll'] else 'false'},",
        f"            tap_to_click = {'true' if clean['tap_to_click'] else 'false'},",
        '            tap_button_map = "lrm",',
        f"            tap_and_drag = {'true' if clean['tap_and_drag'] else 'false'},",
        f"            drag_lock = {'true' if clean['drag_lock'] else 'false'},",
        f"            disable_while_typing = {'true' if clean['disable_while_typing'] else 'false'},",
        f"            clickfinger_behavior = {'true' if clean['clickfinger_behavior'] else 'false'},",
        f"            scroll_factor = {clean['scroll_factor']},",
        "        },",
        "    },",
        "    gestures = {",
        f"        workspace_swipe_distance = {clean['swipe_distance']},",
        f"        workspace_swipe_invert = {'true' if clean['swipe_invert'] else 'false'},",
        "        workspace_swipe_cancel_ratio = 0.35,",
        "        workspace_swipe_min_speed_to_force = 20,",
        "        workspace_swipe_direction_lock = true,",
        "        workspace_swipe_create_new = true,",
        "    },",
        "})",
        "",
    ]

    if not clean["enabled"]:
        lines.append("-- Touchpad swipe gestures disabled in Sidr Settings")
        return "\n".join(lines) + "\n"

    actions = clean["actions"]
    custom = clean["custom_commands"]

    def add_cmd_gesture(fingers: int, direction: str, slot: str) -> None:
        act = actions.get(slot, "none")
        if act in ("none", "middle_click"):
            return
        if act == "workspace_swipe":
            if direction in ("horizontal", "left", "right"):
                lines.append(
                    f'hl.gesture({{ fingers = {fingers}, direction = "horizontal", action = "workspace" }})'
                )
            return
        cmd = _resolve_shell_command(act, custom.get(slot, ""))
        if not cmd:
            return
        esc = _lua_escape(cmd)
        lines.append(
            f'hl.gesture({{ fingers = {fingers}, direction = "{direction}", '
            f'action = function() hl.dispatch(hl.dsp.exec_cmd("{esc}")) end }})'
        )

    # 3-finger swipes
    add_cmd_gesture(3, "up", "swipe_3_up")
    add_cmd_gesture(3, "down", "swipe_3_down")
    if (
        actions.get("swipe_3_left") == "workspace_swipe"
        or actions.get("swipe_3_right") == "workspace_swipe"
    ):
        lines.append('hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })')
    else:
        add_cmd_gesture(3, "left", "swipe_3_left")
        add_cmd_gesture(3, "right", "swipe_3_right")

    # 4-finger swipes
    add_cmd_gesture(4, "up", "swipe_4_up")
    add_cmd_gesture(4, "down", "swipe_4_down")
    h4 = actions.get("swipe_4_horizontal", "workspace_swipe")
    if h4 == "workspace_swipe":
        lines.append('hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace" })')
    elif h4 == "switch_apps_next":
        cmd_next = _lua_escape(_resolve_shell_command("switch_apps_next"))
        cmd_prev = _lua_escape(_resolve_shell_command("switch_apps_prev"))
        lines.append(
            f'hl.gesture({{ fingers = 4, direction = "left", action = function() hl.dispatch(hl.dsp.exec_cmd("{cmd_next}")) end }})'
        )
        lines.append(
            f'hl.gesture({{ fingers = 4, direction = "right", action = function() hl.dispatch(hl.dsp.exec_cmd("{cmd_prev}")) end }})'
        )
    elif h4 not in ("none", "middle_click"):
        cmd = _lua_escape(_resolve_shell_command(h4, custom.get("swipe_4_horizontal", "")))
        if cmd:
            lines.append(
                f'hl.gesture({{ fingers = 4, direction = "horizontal", action = function() hl.dispatch(hl.dsp.exec_cmd("{cmd}")) end }})'
            )

    # 2-finger pinches
    add_cmd_gesture(2, "pinchin", "pinch_2_in")
    add_cmd_gesture(2, "pinchout", "pinch_2_out")

    return "\n".join(lines) + "\n"


def _ensure_hyprland_lua_requires_gestures(hypr_main: Path | None = None) -> None:
    target = hypr_main or (Path.home() / ".config" / "hypr" / "hyprland.lua")
    if not target.is_file():
        return
    txt = target.read_text(encoding="utf-8")
    if (
        'require("gestures")' in txt
        or "require('gestures')" in txt
        or "gestures.lua" in txt
    ):
        return
    uses_dofile = "dofile(" in txt
    loader_line = 'dofile(luaDir .. "/gestures.lua")' if uses_dofile else 'require("gestures")'
    if uses_dofile:
        if 'dofile(luaDir .. "/input.lua")' in txt:
            txt = txt.replace(
                'dofile(luaDir .. "/input.lua")',
                f'dofile(luaDir .. "/input.lua")\n{loader_line}',
                1,
            )
        else:
            txt = txt.rstrip() + f"\n{loader_line}\n"
    elif 'require("input")' in txt:
        txt = txt.replace('require("input")', f'require("input")\n{loader_line}', 1)
    else:
        txt = txt.rstrip() + f"\n{loader_line}\n"
    target.write_text(txt, encoding="utf-8")


def apply_gestures(cfg: dict[str, Any], *, reload_hypr: bool = True) -> dict[str, Any]:
    clean = save_config(cfg)
    lua_src = render_hyprland_lua(clean)
    DEFAULT_HYPR_LUA.parent.mkdir(parents=True, exist_ok=True)
    DEFAULT_HYPR_LUA.write_text(lua_src, encoding="utf-8")
    if REPO_HYPR_LUA.parent.is_dir():
        REPO_HYPR_LUA.write_text(lua_src, encoding="utf-8")
    _ensure_hyprland_lua_requires_gestures()

    # Stop any stale tap daemon, then start if needed and touchpad hardware exists
    stop_tap_daemon()
    needs_tap_daemon = clean["enabled"] and (
        clean["actions"].get("tap_3") not in ("none", "middle_click")
        or clean["actions"].get("tap_4") not in ("none", "middle_click")
    )
    if needs_tap_daemon and detect_touchpads():
        start_tap_daemon()

    if reload_hypr and os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        subprocess.run(["hyprctl", "reload"], capture_output=True, check=False)

    return clean


def _open_evdev(path: str) -> tuple[Any, Any] | None:
    if libevdev is None:
        return None
    fobj = None
    try:
        fobj = open(path, "rb", buffering=0)  # noqa: SIM115
        os.set_blocking(fobj.fileno(), False)
        dev = libevdev.Device(fobj)
        return fobj, dev
    except (OSError, ValueError, RuntimeError):
        if fobj is not None:
            with contextlib.suppress(OSError):
                fobj.close()
        return None


def _is_touchpad_dev(dev: Any) -> bool:
    return bool(
        dev.has(EV_KEY.BTN_TOUCH)
        and (dev.has(EV_KEY.BTN_TOOL_TRIPLETAP) or dev.has(EV_ABS.ABS_MT_POSITION_X))
    )


def detect_touchpads() -> list[dict[str, Any]]:
    pads: list[dict[str, Any]] = []
    # Check via Hyprland devices JSON first
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        try:
            res = subprocess.run(
                ["hyprctl", "devices", "-j"], check=False, capture_output=True, text=True, timeout=2
            )
            if res.returncode == 0 and res.stdout.strip():
                data = json.loads(res.stdout)
                for m in data.get("mice", []):
                    name = str(m.get("name", ""))
                    low = name.lower()
                    if any(
                        tok in low
                        for tok in ("touchpad", "trackpad", "synaptics", "elan", "alps", "bcm5974")
                    ):
                        pads.append({"name": name, "source": "hyprctl"})
        except (OSError, subprocess.SubprocessError, ValueError):
            pads = []

    # Fallback/augment via /dev/input/event* + libevdev
    if libevdev is not None:
        for path in sorted(glob.glob("/dev/input/event*")):
            opened = _open_evdev(path)
            if opened is None:
                continue
            fobj, dev = opened
            try:
                if _is_touchpad_dev(dev):
                    name = dev.name or path
                    if not any(p["name"].lower() == name.lower() for p in pads):
                        pads.append({"name": name, "node": path, "source": "libevdev"})
            finally:
                with contextlib.suppress(OSError):
                    fobj.close()
    return pads


def _run_action_id(action_id: str, custom_cmd: str = "") -> None:
    cmd = _resolve_shell_command(action_id, custom_cmd)
    if not cmd:
        return
    subprocess.Popen(
        ["sh", "-c", cmd],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def show_desktop_toggle() -> dict[str, Any]:
    """Windows-style Show Desktop: minimize all non-hidden windows on active workspace, or restore them."""
    if not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return {"ok": False, "error": "Hyprland session inactive"}

    try:
        ws_res = subprocess.run(
            ["hyprctl", "activeworkspace", "-j"],
            check=False,
            capture_output=True,
            text=True,
            timeout=2,
        )
        ws_id = int(json.loads(ws_res.stdout).get("id", 1))
        cl_res = subprocess.run(
            ["hyprctl", "clients", "-j"], check=False, capture_output=True, text=True, timeout=2
        )
        clients = json.loads(cl_res.stdout)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        return {"ok": False, "error": str(exc)}

    active_addrs = [
        c["address"]
        for c in clients
        if c.get("workspace", {}).get("id") == ws_id
        and not c.get("hidden", False)
        and c.get("mapped", True)
    ]

    min_script = Path.home() / ".config" / "hypr" / "scripts" / "minimize-active.sh"
    rest_script = Path.home() / ".config" / "hypr" / "scripts" / "restore-minimized.sh"

    # If there are visible windows, minimize them and save list
    if active_addrs:
        SHOW_DESKTOP_STATE.write_text(
            json.dumps({"workspace": ws_id, "addresses": active_addrs}),
            encoding="utf-8",
        )
        for addr in active_addrs:
            subprocess.run([str(min_script), f"address:{addr}"], capture_output=True, check=False)
        return {"ok": True, "mode": "minimized", "count": len(active_addrs)}

    # Otherwise restore previously minimized windows on this workspace
    saved_addrs: list[str] = []
    if SHOW_DESKTOP_STATE.is_file():
        try:
            saved = json.loads(SHOW_DESKTOP_STATE.read_text(encoding="utf-8"))
            if int(saved.get("workspace", -1)) == ws_id:
                saved_addrs = [str(a) for a in saved.get("addresses", [])]
        except (OSError, ValueError):
            saved_addrs = []
    if saved_addrs:
        for addr in reversed(saved_addrs):
            subprocess.run([str(rest_script), f"address:{addr}"], capture_output=True, check=False)
        SHOW_DESKTOP_STATE.unlink(missing_ok=True)
        return {"ok": True, "mode": "restored", "count": len(saved_addrs)}

    subprocess.run([str(rest_script)], capture_output=True, check=False)
    return {"ok": True, "mode": "restored_last", "count": 1}


def _find_touchpad_nodes() -> list[str]:
    if libevdev is None:
        return []
    nodes: list[str] = []
    for path in sorted(glob.glob("/dev/input/event*")):
        opened = _open_evdev(path)
        if opened is None:
            continue
        fobj, dev = opened
        try:
            if dev.has(EV_KEY.BTN_TOUCH) and (
                dev.has(EV_KEY.BTN_TOOL_TRIPLETAP) or dev.has(EV_KEY.BTN_TOOL_QUADTAP)
            ):
                nodes.append(path)
        finally:
            with contextlib.suppress(OSError):
                fobj.close()
    return nodes


def run_tap_daemon() -> int:
    """Listen for quick 3-finger and 4-finger touchpad taps via libevdev (zero busy-wait)."""
    if libevdev is None:
        return 1
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    PID_PATH.write_text(str(os.getpid()), encoding="utf-8")

    running = True

    def _stop(_sig: int, _frame: Any) -> None:
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    open_devs: dict[int, tuple[Any, libevdev.Device, dict[str, Any]]] = {}

    def refresh_devices() -> None:
        for fobj, _dev, _st in list(open_devs.values()):
            with contextlib.suppress(OSError):
                fobj.close()
        open_devs.clear()
        for path in _find_touchpad_nodes():
            opened = _open_evdev(path)
            if opened is None:
                continue
            fobj, dev = opened
            open_devs[fobj.fileno()] = (
                fobj,
                dev,
                {
                    "max_fingers": 0,
                    "down_ts": 0.0,
                    "start_xy": None,
                    "cur_xy": None,
                    "moved": False,
                },
            )

    refresh_devices()
    last_cfg_check = 0.0
    cfg = load_config()

    try:
        while running:
            now = time.monotonic()
            if now - last_cfg_check > 2.0:
                cfg = load_config()
                last_cfg_check = now
                if not cfg["enabled"]:
                    time.sleep(1.0)
                    continue

            if not open_devs:
                time.sleep(2.0)
                refresh_devices()
                continue

            try:
                readable, _, _ = select.select(list(open_devs.keys()), [], [], 1.0)
            except (InterruptedError, OSError):
                continue

            for fd in readable:
                _fobj, dev, st = open_devs[fd]
                try:
                    for ev in dev.events():
                        if ev.type == EV_ABS:
                            if ev.code in (EV_ABS.ABS_X, EV_ABS.ABS_MT_POSITION_X):
                                x = ev.value
                                y = st["cur_xy"][1] if st["cur_xy"] else 0
                                st["cur_xy"] = (x, y)
                                if st["start_xy"] is None:
                                    st["start_xy"] = (x, y)
                            elif ev.code in (EV_ABS.ABS_Y, EV_ABS.ABS_MT_POSITION_Y):
                                x = st["cur_xy"][0] if st["cur_xy"] else 0
                                y = ev.value
                                st["cur_xy"] = (x, y)
                                if st["start_xy"] is None:
                                    st["start_xy"] = (x, y)
                            if st["start_xy"] and st["cur_xy"]:
                                dx = abs(st["cur_xy"][0] - st["start_xy"][0])
                                dy = abs(st["cur_xy"][1] - st["start_xy"][1])
                                if dx > 140 or dy > 140:
                                    st["moved"] = True
                        elif ev.type == EV_KEY:
                            if ev.code == EV_KEY.BTN_TOOL_TRIPLETAP and ev.value == 1:
                                st["max_fingers"] = max(st["max_fingers"], 3)
                                if st["down_ts"] == 0.0:
                                    st["down_ts"] = time.monotonic()
                            elif ev.code == EV_KEY.BTN_TOOL_QUADTAP and ev.value == 1:
                                st["max_fingers"] = max(st["max_fingers"], 4)
                                if st["down_ts"] == 0.0:
                                    st["down_ts"] = time.monotonic()
                            elif ev.code == EV_KEY.BTN_TOUCH and ev.value == 0:
                                fingers = st["max_fingers"]
                                elapsed = (
                                    (time.monotonic() - st["down_ts"]) if st["down_ts"] > 0 else 9.0
                                )
                                moved = st["moved"]
                                st["max_fingers"] = 0
                                st["down_ts"] = 0.0
                                st["start_xy"] = None
                                st["cur_xy"] = None
                                st["moved"] = False
                                if not moved and elapsed <= 0.28 and fingers in (3, 4):
                                    slot = "tap_3" if fingers == 3 else "tap_4"
                                    act = cfg["actions"].get(slot, "none")
                                    if act not in ("none", "middle_click"):
                                        _run_action_id(act, cfg["custom_commands"].get(slot, ""))
                except OSError as exc:
                    if exc.errno in (errno.ENODEV, errno.EBADF):
                        refresh_devices()
                        break
    finally:
        for fobj, _dev, _st in list(open_devs.values()):
            with contextlib.suppress(OSError):
                fobj.close()
        PID_PATH.unlink(missing_ok=True)
    return 0


def _daemon_pid() -> int:
    if not PID_PATH.is_file():
        return 0
    try:
        pid = int(PID_PATH.read_text(encoding="utf-8").strip())
        os.kill(pid, 0)
        return pid
    except (ValueError, ProcessLookupError, PermissionError, OSError):
        PID_PATH.unlink(missing_ok=True)
        return 0


def stop_tap_daemon() -> bool:
    pid = _daemon_pid()
    if pid <= 0:
        return False
    try:
        os.kill(pid, signal.SIGTERM)
        for _ in range(10):
            time.sleep(0.05)
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
    except OSError:
        pass
    PID_PATH.unlink(missing_ok=True)
    return True


def start_tap_daemon() -> int:
    existing = _daemon_pid()
    if existing > 0:
        return existing
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    with LOG_PATH.open("ab") as logf:
        proc = subprocess.Popen(
            [sys.executable, str(Path(__file__).resolve()), "--tap-daemon"],
            stdout=logf,
            stderr=logf,
            start_new_session=True,
        )
    return proc.pid


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sidr Windows-style Touchpad Gestures")
    parser.add_argument(
        "--tap-daemon", action="store_true", help="Run background 3/4-finger tap daemon"
    )
    sub = parser.add_subparsers(dest="cmd")
    sub.add_parser("status")
    sub.add_parser("get-config")
    p_save = sub.add_parser("save-config")
    p_save.add_argument("--json", required=True)
    p_pre = sub.add_parser("apply-preset")
    p_pre.add_argument("preset_id")
    sub.add_parser("apply")
    sub.add_parser("ensure-tap-daemon")
    sub.add_parser("show-desktop")
    sub.add_parser("reset-defaults")

    args = parser.parse_args(argv)
    if args.tap_daemon:
        return run_tap_daemon()

    if args.cmd == "status":
        cfg = load_config()
        pads = detect_touchpads()
        print(
            json.dumps(
                {
                    "ok": True,
                    "config": cfg,
                    "touchpads": pads,
                    "presets": [
                        {"id": pid, "name": p["name"], "description": p["description"]}
                        for pid, p in PRESETS.items()
                    ],
                    "actions": ACTION_CATALOG,
                    "tapDaemonPid": _daemon_pid(),
                    "luaPath": str(DEFAULT_HYPR_LUA),
                }
            )
        )
        return 0

    if args.cmd == "get-config":
        print(json.dumps({"ok": True, "config": load_config()}))
        return 0

    if args.cmd == "save-config":
        try:
            raw = json.loads(args.json)
        except json.JSONDecodeError as exc:
            print(json.dumps({"ok": False, "error": f"Invalid JSON: {exc}"}))
            return 1
        cfg = apply_gestures(raw)
        print(json.dumps({"ok": True, "config": cfg}))
        return 0

    if args.cmd == "apply-preset":
        pid = args.preset_id.strip()
        if pid not in PRESETS:
            print(json.dumps({"ok": False, "error": f"Unknown preset: {pid}"}))
            return 1
        cfg = load_config()
        cfg["active_preset"] = pid
        cfg["actions"] = copy.deepcopy(PRESETS[pid]["actions"])
        cfg = apply_gestures(cfg)
        print(json.dumps({"ok": True, "config": cfg}))
        return 0

    if args.cmd == "apply":
        cfg = apply_gestures(load_config())
        print(json.dumps({"ok": True, "config": cfg}))
        return 0

    if args.cmd == "ensure-tap-daemon":
        cfg = load_config()
        needs = cfg["enabled"] and (
            cfg["actions"].get("tap_3") not in ("none", "middle_click")
            or cfg["actions"].get("tap_4") not in ("none", "middle_click")
        )
        pid = start_tap_daemon() if (needs and detect_touchpads()) else 0
        print(json.dumps({"ok": True, "tapDaemonPid": pid}))
        return 0

    if args.cmd == "show-desktop":
        print(json.dumps(show_desktop_toggle()))
        return 0

    if args.cmd == "reset-defaults":
        cfg = apply_gestures(default_config())
        print(json.dumps({"ok": True, "config": cfg}))
        return 0

    parser.print_help()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
