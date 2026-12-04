#!/usr/bin/env python3
"""Universal Controller Auto-Sync Engine & Virtual XInput / KB-Mouse Remapper for Sidr.

Automatically detects Xbox, PlayStation (PS4/PS5 DualSense), Nintendo Switch, and
generic/cheap USB or Bluetooth controllers, normalizes buttons/sticks/triggers into a
standardized virtual Microsoft Xbox 360 controller (or Keyboard+Mouse for vanilla games
like Minecraft Java), and hot-reloads live whenever settings change.
"""

from __future__ import annotations

import argparse
import errno
import glob
import json
import math
import os
import select
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

try:
    import libevdev
    from libevdev import EV_ABS, EV_KEY, EV_REL, EV_SYN, InputAbsInfo, InputEvent
except ImportError:
    libevdev = None  # type: ignore[assignment]
    EV_ABS = EV_KEY = EV_REL = EV_SYN = InputAbsInfo = InputEvent = None  # type: ignore[assignment]

try:
    import pyudev
except ImportError:
    pyudev = None  # type: ignore[assignment]

CONFIG_DIR = Path.home() / ".config" / "ai-native-shell"
CONFIG_PATH = CONFIG_DIR / "gamepad.json"
CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")) / "ai-native-shell"
STATUS_PATH = CACHE_DIR / "gamepad-status.json"
LIVE_PATH = CACHE_DIR / "gamepad-live.json"
LIVE_WATCH_PATH = CACHE_DIR / "gamepad-live.watch"
PID_PATH = CACHE_DIR / "sidr-gamepad.pid"
LOG_PATH = CACHE_DIR / "sidr-gamepad.log"

VIRTUAL_PAD_NAME = "Microsoft X-Box 360 pad"
VIRTUAL_KB_NAME = "Sidr Virtual Gamepad KB/Mouse"

LOGICAL_INPUTS = [
    "A", "B", "X", "Y",
    "LB", "RB", "LT", "RT",
    "Back", "Start", "Guide",
    "L3", "R3",
    "DPadUp", "DPadDown", "DPadLeft", "DPadRight",
]

DEFAULT_BUTTON_MAP: dict[str, str] = {k: k for k in LOGICAL_INPUTS}

# Presets tailored for out-of-the-box competitive esports, GTA V/VI, and Minecraft
PRESETS: dict[str, dict[str, Any]] = {
    "auto": {
        "label": "Auto Sync (Universal)",
        "description": "Balanced out-of-the-box Xbox 360 sync for all games (Steam, Wine, GTA, Emulators)",
        "stick_mode": "gamepad",
        "left_deadzone": 0.08,
        "right_deadzone": 0.08,
        "trigger_threshold": 0.05,
        "response_curve": "linear",
        "hair_triggers": False,
        "swap_ab_xy": "auto",
        "swap_bumpers_triggers": False,
        "invert_left_y": False,
        "invert_right_y": False,
        "mouse_sensitivity": 1.0,
        "per_button_map": dict(DEFAULT_BUTTON_MAP),
    },
    "standard_xinput": {
        "label": "Standard XInput",
        "description": "Pure positional Xbox 360 layout with smooth radial deadzones",
        "stick_mode": "gamepad",
        "left_deadzone": 0.08,
        "right_deadzone": 0.08,
        "trigger_threshold": 0.05,
        "response_curve": "linear",
        "hair_triggers": False,
        "swap_ab_xy": "off",
        "swap_bumpers_triggers": False,
        "invert_left_y": False,
        "invert_right_y": False,
        "mouse_sensitivity": 1.0,
        "per_button_map": dict(DEFAULT_BUTTON_MAP),
    },
    "competitive_fps": {
        "label": "Esports / Competitive",
        "description": "Tight 4% deadzone, aggressive flick curve & instant hair-triggers",
        "stick_mode": "gamepad",
        "left_deadzone": 0.04,
        "right_deadzone": 0.04,
        "trigger_threshold": 0.02,
        "response_curve": "aggressive",
        "hair_triggers": True,
        "swap_ab_xy": "auto",
        "swap_bumpers_triggers": False,
        "invert_left_y": False,
        "invert_right_y": False,
        "mouse_sensitivity": 1.25,
        "per_button_map": dict(DEFAULT_BUTTON_MAP),
    },
    "gta_action": {
        "label": "GTA V / VI & Open World",
        "description": "Precise aim curve, full analog driving triggers & crisp 7% deadzones",
        "stick_mode": "gamepad",
        "left_deadzone": 0.07,
        "right_deadzone": 0.07,
        "trigger_threshold": 0.04,
        "response_curve": "precise",
        "hair_triggers": False,
        "swap_ab_xy": "auto",
        "swap_bumpers_triggers": False,
        "invert_left_y": False,
        "invert_right_y": False,
        "mouse_sensitivity": 1.0,
        "per_button_map": dict(DEFAULT_BUTTON_MAP),
    },
    "minecraft_java": {
        "label": "Minecraft Java (KB+Mouse)",
        "description": "WASD sticks, smooth mouse look, trigger attack/use & hotbar/jump out of the box",
        "stick_mode": "kb_mouse",
        "left_deadzone": 0.10,
        "right_deadzone": 0.08,
        "trigger_threshold": 0.15,
        "response_curve": "precise",
        "hair_triggers": False,
        "swap_ab_xy": "auto",
        "swap_bumpers_triggers": False,
        "invert_left_y": False,
        "invert_right_y": False,
        "mouse_sensitivity": 1.15,
        "per_button_map": {
            "A": "KEY_SPACE",
            "B": "KEY_Q",
            "X": "KEY_E",
            "Y": "KEY_F",
            "LB": "SCROLL_UP",
            "RB": "SCROLL_DOWN",
            "LT": "MOUSE_RIGHT",
            "RT": "MOUSE_LEFT",
            "Back": "KEY_TAB",
            "Start": "KEY_ESC",
            "Guide": "KEY_F3",
            "L3": "KEY_LEFTCTRL",
            "R3": "KEY_LEFTSHIFT",
            "DPadUp": "KEY_F5",
            "DPadDown": "KEY_T",
            "DPadLeft": "KEY_1",
            "DPadRight": "KEY_2",
        },
    },
}

ACTION_CHOICES = [
    {"id": "A", "label": "A / Cross"},
    {"id": "B", "label": "B / Circle"},
    {"id": "X", "label": "X / Square"},
    {"id": "Y", "label": "Y / Triangle"},
    {"id": "LB", "label": "LB / L1"},
    {"id": "RB", "label": "RB / R1"},
    {"id": "LT", "label": "LT / L2"},
    {"id": "RT", "label": "RT / R2"},
    {"id": "L3", "label": "L3 (Left Stick)"},
    {"id": "R3", "label": "R3 (Right Stick)"},
    {"id": "Back", "label": "Back / Share"},
    {"id": "Start", "label": "Start / Menu"},
    {"id": "Guide", "label": "Guide / PS"},
    {"id": "DPadUp", "label": "D-Pad Up"},
    {"id": "DPadDown", "label": "D-Pad Down"},
    {"id": "DPadLeft", "label": "D-Pad Left"},
    {"id": "DPadRight", "label": "D-Pad Right"},
    {"id": "KEY_SPACE", "label": "Key: Space (Jump)"},
    {"id": "KEY_LEFTSHIFT", "label": "Key: Shift (Sneak/Sprint)"},
    {"id": "KEY_LEFTCTRL", "label": "Key: Ctrl (Sprint/Crouch)"},
    {"id": "KEY_E", "label": "Key: E (Interact/Inv)"},
    {"id": "KEY_Q", "label": "Key: Q (Drop/Ability)"},
    {"id": "KEY_R", "label": "Key: R (Reload)"},
    {"id": "KEY_F", "label": "Key: F (Offhand/Use)"},
    {"id": "KEY_TAB", "label": "Key: Tab"},
    {"id": "KEY_ESC", "label": "Key: Esc"},
    {"id": "KEY_T", "label": "Key: T (Chat)"},
    {"id": "KEY_F3", "label": "Key: F3"},
    {"id": "KEY_F5", "label": "Key: F5"},
    {"id": "KEY_1", "label": "Key: 1"},
    {"id": "KEY_2", "label": "Key: 2"},
    {"id": "KEY_3", "label": "Key: 3"},
    {"id": "KEY_4", "label": "Key: 4"},
    {"id": "MOUSE_LEFT", "label": "Mouse: Left Click"},
    {"id": "MOUSE_RIGHT", "label": "Mouse: Right Click"},
    {"id": "MOUSE_MIDDLE", "label": "Mouse: Middle Click"},
    {"id": "SCROLL_UP", "label": "Mouse: Scroll Up"},
    {"id": "SCROLL_DOWN", "label": "Mouse: Scroll Down"},
    {"id": "DISABLED", "label": "Disabled"},
]

KNOWN_VENDOR_FAMILIES: dict[int, str] = {
    0x045E: "xbox",        # Microsoft
    0x0E6F: "xbox",        # PDP
    0x24C6: "xbox",        # PowerA
    0x0F0D: "xbox",        # HORI
    0x1532: "xbox",        # Razer
    0x054C: "playstation", # Sony
    0x057E: "nintendo",    # Nintendo
    0x2DC8: "xbox",        # 8BitDo (default XInput; name overrides if Switch/DInput)
    0x0079: "generic",     # DragonRise / Generic USB
    0x0810: "generic",     # Personal Communication Systems / Twin USB
    0x2563: "generic",     # ShanWan
    0x11FF: "generic",     # Generic Gamepad
    0x046D: "generic",     # Logitech (F310/F710 D-mode; X-mode handled by name/xpad)
}


def default_config() -> dict[str, Any]:
    base = dict(PRESETS["auto"])
    return {
        "schema_version": 1,
        "enabled": True,
        "exclusive_grab": True,
        "rumble_passthrough": True,
        "active_preset": "auto",
        "stick_mode": base["stick_mode"],
        "left_deadzone": base["left_deadzone"],
        "right_deadzone": base["right_deadzone"],
        "trigger_threshold": base["trigger_threshold"],
        "response_curve": base["response_curve"],
        "hair_triggers": base["hair_triggers"],
        "swap_ab_xy": base["swap_ab_xy"],
        "swap_bumpers_triggers": base["swap_bumpers_triggers"],
        "invert_left_y": base["invert_left_y"],
        "invert_right_y": base["invert_right_y"],
        "mouse_sensitivity": base["mouse_sensitivity"],
        "per_button_map": dict(base["per_button_map"]),
    }


def sanitize_config(raw: dict[str, Any] | None) -> dict[str, Any]:
    cfg = default_config()
    if not isinstance(raw, dict):
        return cfg
    cfg["enabled"] = bool(raw.get("enabled", cfg["enabled"]))
    cfg["exclusive_grab"] = bool(raw.get("exclusive_grab", cfg["exclusive_grab"]))
    cfg["rumble_passthrough"] = bool(raw.get("rumble_passthrough", cfg["rumble_passthrough"]))
    preset = str(raw.get("active_preset", cfg["active_preset"]))
    if preset in PRESETS or preset == "custom":
        cfg["active_preset"] = preset
    stick_mode = str(raw.get("stick_mode", cfg["stick_mode"]))
    if stick_mode in ("gamepad", "kb_mouse"):
        cfg["stick_mode"] = stick_mode
    cfg["left_deadzone"] = max(0.0, min(0.35, float(raw.get("left_deadzone", cfg["left_deadzone"]))))
    cfg["right_deadzone"] = max(0.0, min(0.35, float(raw.get("right_deadzone", cfg["right_deadzone"]))))
    cfg["trigger_threshold"] = max(0.01, min(0.40, float(raw.get("trigger_threshold", cfg["trigger_threshold"]))))
    curve = str(raw.get("response_curve", cfg["response_curve"]))
    if curve in ("linear", "precise", "aggressive"):
        cfg["response_curve"] = curve
    cfg["hair_triggers"] = bool(raw.get("hair_triggers", cfg["hair_triggers"]))
    swap_ab = str(raw.get("swap_ab_xy", cfg["swap_ab_xy"]))
    if swap_ab in ("auto", "off", "on"):
        cfg["swap_ab_xy"] = swap_ab
    cfg["swap_bumpers_triggers"] = bool(raw.get("swap_bumpers_triggers", cfg["swap_bumpers_triggers"]))
    cfg["invert_left_y"] = bool(raw.get("invert_left_y", cfg["invert_left_y"]))
    cfg["invert_right_y"] = bool(raw.get("invert_right_y", cfg["invert_right_y"]))
    cfg["mouse_sensitivity"] = max(0.2, min(3.0, float(raw.get("mouse_sensitivity", cfg["mouse_sensitivity"]))))

    valid_targets = {a["id"] for a in ACTION_CHOICES}
    pbm = raw.get("per_button_map")
    if isinstance(pbm, dict):
        merged = dict(DEFAULT_BUTTON_MAP)
        for k in LOGICAL_INPUTS:
            v = pbm.get(k)
            if isinstance(v, str) and v in valid_targets:
                merged[k] = v
        cfg["per_button_map"] = merged
    return cfg


def load_config() -> dict[str, Any]:
    if not CONFIG_PATH.is_file():
        return default_config()
    try:
        return sanitize_config(json.loads(CONFIG_PATH.read_text(encoding="utf-8")))
    except Exception:
        return default_config()


def save_config(raw: dict[str, Any]) -> dict[str, Any]:
    cfg = sanitize_config(raw)
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    tmp = CONFIG_PATH.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, CONFIG_PATH)
    return cfg


def apply_preset(preset_id: str) -> dict[str, Any]:
    cur = load_config()
    if preset_id not in PRESETS:
        return cur
    p = PRESETS[preset_id]
    cur["active_preset"] = preset_id
    for key in (
        "stick_mode", "left_deadzone", "right_deadzone", "trigger_threshold",
        "response_curve", "hair_triggers", "swap_ab_xy", "swap_bumpers_triggers",
        "invert_left_y", "invert_right_y", "mouse_sensitivity",
    ):
        cur[key] = p[key]
    cur["per_button_map"] = dict(p["per_button_map"])
    return save_config(cur)


def classify_controller_info(
    name: str,
    vendor_id: int,
    product_id: int,
    key_codes: set[int],
    abs_codes: set[int],
    uniq: str = "",
) -> dict[str, Any]:
    """Classify any controller (Xbox / PS5 / Switch / Generic DirectInput) & choose axis/button layout."""
    low = (name or "").lower()

    # Ignore motion sensors, touchpads, and our own virtual uinput devices
    if uniq == "sidr-virtual-xinput" or name == VIRTUAL_KB_NAME:
        return {"is_gamepad": False, "reason": "virtual_output"}
    if "motion sensors" in low or "touchpad" in low or "accelerometer" in low or "gyro" in low:
        return {"is_gamepad": False, "reason": "auxiliary_sensor"}

    if libevdev is None:
        return {"is_gamepad": False, "reason": "no_libevdev"}

    has_stick = EV_ABS.ABS_X.value in abs_codes and EV_ABS.ABS_Y.value in abs_codes
    has_gamepad_btn = any(
        c in key_codes
        for c in (
            EV_KEY.BTN_SOUTH.value, EV_KEY.BTN_EAST.value,
            EV_KEY.BTN_TRIGGER.value, EV_KEY.BTN_THUMB.value,
            EV_KEY.BTN_TOP.value,
        )
    )
    # Reject keyboards/mice that expose incidental consumer keys
    has_kbd_keys = EV_KEY.KEY_A.value in key_codes and EV_KEY.KEY_Z.value in key_codes
    if not (has_stick and has_gamepad_btn) or has_kbd_keys:
        return {"is_gamepad": False, "reason": "not_gamepad"}

    family = KNOWN_VENDOR_FAMILIES.get(vendor_id, "generic")
    if any(tok in low for tok in ("dualsense", "dualshock", "playstation", "wireless controller", "sony")):
        family = "playstation"
    elif any(tok in low for tok in ("nintendo", "pro controller", "joy-con", "switch")):
        family = "nintendo"
    elif any(tok in low for tok in ("x-box", "xbox", "xinput", "360", "one s", "series x")):
        family = "xbox"
    elif "logitech" in low and ("f310" in low or "f710" in low or "rumblepad" in low):
        family = "xbox" if EV_KEY.BTN_SOUTH.value in key_codes and EV_ABS.ABS_RX.value in abs_codes else "generic"

    uses_legacy_dinput_buttons = (
        EV_KEY.BTN_SOUTH.value not in key_codes
        and (EV_KEY.BTN_TRIGGER.value in key_codes or EV_KEY.BTN_THUMB.value in key_codes)
    )
    if uses_legacy_dinput_buttons and family == "xbox":
        family = "generic"

    # Many cheap USB DirectInput controllers (incl. DragonRise 0079:0006) omit ABS_RY
    # and put Right Stick on ABS_Z / ABS_RZ (even when an unused ABS_RX exists)
    right_stick_on_z_rz = (
        EV_ABS.ABS_RY.value not in abs_codes
        and EV_ABS.ABS_Z.value in abs_codes
        and EV_ABS.ABS_RZ.value in abs_codes
    )

    family_label = {
        "xbox": "Xbox / XInput",
        "playstation": "PlayStation (PS4/PS5)",
        "nintendo": "Nintendo Switch",
        "generic": "Generic / DirectInput",
    }.get(family, "Generic")

    return {
        "is_gamepad": True,
        "family": family,
        "family_label": family_label,
        "uses_legacy_dinput_buttons": uses_legacy_dinput_buttons,
        "right_stick_on_z_rz": right_stick_on_z_rz,
        "has_analog_triggers": (not right_stick_on_z_rz) and (EV_ABS.ABS_Z.value in abs_codes or EV_ABS.ABS_RZ.value in abs_codes),
    }


def apply_curve_and_deadzone(x: float, y: float, deadzone: float, curve: str) -> tuple[float, float]:
    """Apply radial deadzone + precision/competitive response curve to normalized [-1, 1] stick vector."""
    mag = math.hypot(x, y)
    if mag <= deadzone or mag < 1e-6:
        return 0.0, 0.0
    norm_mag = min(1.0, (mag - deadzone) / max(1e-5, 1.0 - deadzone))
    if curve == "precise":
        # Smooth precision ramp for GTA / aiming
        shaped = 0.45 * norm_mag + 0.55 * (norm_mag ** 3)
    elif curve == "aggressive":
        # Fast initial response for competitive shooters
        shaped = math.pow(norm_mag, 0.72)
    else:
        shaped = norm_mag
    scale = shaped / mag
    return max(-1.0, min(1.0, x * scale)), max(-1.0, min(1.0, y * scale))


def normalize_axis_signed(val: int, min_v: int, max_v: int) -> float:
    if max_v <= min_v:
        return 0.0
    center = (min_v + max_v) / 2.0
    half = (max_v - min_v) / 2.0
    if half <= 0:
        return 0.0
    return max(-1.0, min(1.0, (val - center) / half))


def normalize_trigger(val: int, min_v: int, max_v: int, threshold: float, hair: bool) -> int:
    if max_v <= min_v:
        return 0
    frac = max(0.0, min(1.0, (val - min_v) / float(max_v - min_v)))
    if frac < threshold:
        return 0
    if hair:
        return 255
    scaled = (frac - threshold) / max(1e-5, 1.0 - threshold)
    return max(0, min(255, int(round(scaled * 255))))


def scan_physical_controllers() -> list[dict[str, Any]]:
    if libevdev is None:
        return []
    found: list[dict[str, Any]] = []
    for node in sorted(glob.glob("/dev/input/event*")):
        ev_name = Path(node).name
        try:
            sys_dev = Path(f"/sys/class/input/{ev_name}/device").resolve()
            if "/devices/virtual/input/" in str(sys_dev):
                continue
        except OSError:
            pass
        fobj = None
        try:
            fobj = open(node, "rb", buffering=0)
            os.set_blocking(fobj.fileno(), False)
            dev = libevdev.Device(fobj)
            key_codes = {c.value for c in (dev.evbits.get(EV_KEY) or [])}
            abs_codes = {c.value for c in (dev.evbits.get(EV_ABS) or [])}
            vid = int(dev.id.get("vendor", 0))
            pid = int(dev.id.get("product", 0))
            bustype = int(dev.id.get("bustype", 0))
            info = classify_controller_info(dev.name or "", vid, pid, key_codes, abs_codes, dev.uniq or "")
            if not info.get("is_gamepad"):
                continue
            bus_name = "Bluetooth" if bustype == 0x05 else ("USB" if bustype == 0x03 else "Input")
            found.append({
                "node": node,
                "name": (dev.name or "Unknown Controller").strip(),
                "vendor_id": f"{vid:04x}",
                "product_id": f"{pid:04x}",
                "vid_int": vid,
                "pid_int": pid,
                "bus": bus_name,
                "family": info["family"],
                "family_label": info["family_label"],
                "uses_legacy_dinput_buttons": info["uses_legacy_dinput_buttons"],
                "right_stick_on_z_rz": info["right_stick_on_z_rz"],
                "has_analog_triggers": info["has_analog_triggers"],
            })
        except OSError:
            continue
        except Exception:
            continue
        finally:
            if fobj is not None:
                try:
                    fobj.close()
                except OSError:
                    pass
    return found


def is_daemon_running() -> tuple[bool, int]:
    if not PID_PATH.is_file():
        return False, 0
    try:
        pid = int(PID_PATH.read_text(encoding="utf-8").strip())
        os.kill(pid, 0)
        cmdline = Path(f"/proc/{pid}/cmdline").read_bytes().decode("utf-8", errors="ignore")
        if "sidr-gamepad.py" in cmdline:
            return True, pid
    except Exception:
        pass
    return False, 0


def build_status_payload() -> dict[str, Any]:
    cfg = load_config()
    running, pid = is_daemon_running()
    devices = scan_physical_controllers()
    return {
        "ok": True,
        "libevdev_available": libevdev is not None,
        "uinput_writable": os.access("/dev/uinput", os.W_OK),
        "daemon_running": running,
        "daemon_pid": pid,
        "config": cfg,
        "presets": [
            {"id": k, "label": v["label"], "description": v["description"]}
            for k, v in PRESETS.items()
        ],
        "actions": ACTION_CHOICES,
        "logical_inputs": LOGICAL_INPUTS,
        "devices": devices,
    }


def start_daemon_bg() -> dict[str, Any]:
    running, pid = is_daemon_running()
    if running:
        return {"ok": True, "already_running": True, "pid": pid}
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    log_f = open(LOG_PATH, "a", encoding="utf-8")
    proc = subprocess.Popen(
        [sys.executable, str(Path(__file__).resolve()), "--daemon"],
        stdout=log_f,
        stderr=log_f,
        stdin=subprocess.DEVNULL,
        start_new_session=True,
    )
    time.sleep(0.25)
    running_now, pid_now = is_daemon_running()
    return {"ok": True, "pid": pid_now or proc.pid, "running": running_now}


def stop_daemon_bg() -> dict[str, Any]:
    running, pid = is_daemon_running()
    if not running:
        PID_PATH.unlink(missing_ok=True)
        return {"ok": True, "stopped": False}
    try:
        os.kill(pid, signal.SIGTERM)
        for _ in range(20):
            time.sleep(0.05)
            still, _ = is_daemon_running()
            if not still:
                break
    except ProcessLookupError:
        pass
    PID_PATH.unlink(missing_ok=True)
    return {"ok": True, "stopped": True}


# ---------------------------------------------------------------------------
# Virtual Output + Live Auto-Sync Mapping Engine
# ---------------------------------------------------------------------------

def _ev_key_by_name(name: str):
    if libevdev is None:
        return None
    return getattr(EV_KEY, name, None)


class ControllerBridge:
    """Bridges one physical evdev controller to a normalized Virtual Xbox 360 pad + KB/Mouse."""

    def __init__(self, dev_info: dict[str, Any], cfg: dict[str, Any]) -> None:
        self.node = dev_info["node"]
        self.info = dev_info
        self.cfg = cfg
        self.fobj = open(self.node, "rb", buffering=0)
        os.set_blocking(self.fobj.fileno(), False)
        self.fd = self.fobj.fileno()
        self.dev = libevdev.Device(self.fobj)
        self.grabbed = False
        if cfg.get("exclusive_grab", True):
            try:
                self.dev.grab()
                self.grabbed = True
            except OSError:
                self.grabbed = False

        # Raw axis bounds
        self.abs_bounds: dict[int, tuple[int, int]] = {}
        for code in self.dev.evbits.get(EV_ABS) or []:
            ai = self.dev.absinfo[code]
            if ai is not None:
                self.abs_bounds[code.value] = (ai.minimum, ai.maximum)

        # Raw state tracking
        self.raw_axes: dict[int, int] = {}
        for code_val, (mn, mx) in self.abs_bounds.items():
            ai = self.dev.absinfo[libevdev.evbit(EV_ABS.value, code_val)]
            self.raw_axes[code_val] = ai.value if ai is not None else ((mn + mx) // 2)

        self.rx_axis_code = EV_ABS.ABS_Z.value if self.info.get("right_stick_on_z_rz") else EV_ABS.ABS_RX.value
        self.ry_axis_code = EV_ABS.ABS_RZ.value if self.info.get("right_stick_on_z_rz") else EV_ABS.ABS_RY.value

        self.held_targets: dict[str, int] = {}
        self.mouse_dx = 0.0
        self.mouse_dy = 0.0
        self.wasd_state = {"W": False, "A": False, "S": False, "D": False}
        self._last_lt_val = 0
        self._last_rt_val = 0

        # Live telemetry state for visual controller diagram
        self.live_logical: dict[str, bool] = {k: False for k in LOGICAL_INPUTS}
        self.live_lx = 0.0
        self.live_ly = 0.0
        self.live_rx = 0.0
        self.live_ry = 0.0
        self.live_lt = 0.0
        self.live_rt = 0.0
        self.last_event_text = ""
        self.dirty_live = True

        self.vpad = self._create_virtual_xbox360()
        self.vkb = self._create_virtual_kb_mouse()

    def _create_virtual_xbox360(self):
        d = libevdev.Device()
        d.name = VIRTUAL_PAD_NAME
        d.uniq = "sidr-virtual-xinput"
        d.id = {"bustype": 0x03, "vendor": 0x045E, "product": 0x028E, "version": 0x0110}
        for btn in (
            EV_KEY.BTN_SOUTH, EV_KEY.BTN_EAST, EV_KEY.BTN_NORTH, EV_KEY.BTN_WEST,
            EV_KEY.BTN_TL, EV_KEY.BTN_TR, EV_KEY.BTN_SELECT, EV_KEY.BTN_START,
            EV_KEY.BTN_MODE, EV_KEY.BTN_THUMBL, EV_KEY.BTN_THUMBR,
        ):
            d.enable(btn)
        stick_info = InputAbsInfo(minimum=-32768, maximum=32767, fuzz=16, flat=128)
        trig_info = InputAbsInfo(minimum=0, maximum=255)
        hat_info = InputAbsInfo(minimum=-1, maximum=1)
        for axis in (EV_ABS.ABS_X, EV_ABS.ABS_Y, EV_ABS.ABS_RX, EV_ABS.ABS_RY):
            d.enable(axis, stick_info)
        for trig in (EV_ABS.ABS_Z, EV_ABS.ABS_RZ):
            d.enable(trig, trig_info)
        for hat in (EV_ABS.ABS_HAT0X, EV_ABS.ABS_HAT0Y):
            d.enable(hat, hat_info)
        return d.create_uinput_device()

    def _create_virtual_kb_mouse(self):
        d = libevdev.Device()
        d.name = VIRTUAL_KB_NAME
        d.uniq = "sidr-virtual-xinput"
        d.id = {"bustype": 0x03, "vendor": 0x1D6B, "product": 0x0104, "version": 0x0001}
        for kname in (
            "KEY_W", "KEY_A", "KEY_S", "KEY_D", "KEY_SPACE", "KEY_LEFTSHIFT",
            "KEY_LEFTCTRL", "KEY_E", "KEY_Q", "KEY_R", "KEY_F", "KEY_TAB",
            "KEY_ESC", "KEY_T", "KEY_F3", "KEY_F5", "KEY_1", "KEY_2", "KEY_3", "KEY_4",
            "BTN_LEFT", "BTN_RIGHT", "BTN_MIDDLE",
        ):
            k = _ev_key_by_name(kname)
            if k is not None:
                d.enable(k)
        d.enable(EV_REL.REL_X)
        d.enable(EV_REL.REL_Y)
        d.enable(EV_REL.REL_WHEEL)
        return d.create_uinput_device()

    def update_config(self, cfg: dict[str, Any]) -> None:
        prev_mode = self.cfg.get("stick_mode")
        self.cfg = cfg
        if prev_mode == "kb_mouse" and cfg.get("stick_mode") != "kb_mouse":
            self.mouse_dx = 0.0
            self.mouse_dy = 0.0
            kb_events = []
            for key_ch, active in list(self.wasd_state.items()):
                if active:
                    self.wasd_state[key_ch] = False
                    kb_events.append(InputEvent(_ev_key_by_name(f"KEY_{key_ch}"), 0))
            if kb_events:
                kb_events.append(InputEvent(EV_SYN.SYN_REPORT, 0))
                self.vkb.send_events(kb_events)
        want_grab = bool(cfg.get("exclusive_grab", True))
        if want_grab and not self.grabbed:
            try:
                self.dev.grab()
                self.grabbed = True
            except OSError:
                pass
        elif not want_grab and self.grabbed:
            try:
                self.dev.ungrab()
                self.grabbed = False
            except OSError:
                pass

    def close(self) -> None:
        if self.grabbed:
            try:
                self.dev.ungrab()
            except OSError:
                pass
            self.grabbed = False
        self.vpad = None
        self.vkb = None
        if self.fobj is not None:
            try:
                self.fobj.close()
            except OSError:
                pass
            self.fobj = None
            self.fd = -1

    def _physical_label_for_ev_key(self, code_val: int) -> str:
        if self.info.get("uses_legacy_dinput_buttons"):
            labels = {
                EV_KEY.BTN_TRIGGER.value: "Button 1 (Top)",
                EV_KEY.BTN_THUMB.value: "Button 2 (Right)",
                EV_KEY.BTN_THUMB2.value: "Button 3 (Bottom)",
                EV_KEY.BTN_TOP.value: "Button 4 (Left)",
                EV_KEY.BTN_TOP2.value: "L1",
                EV_KEY.BTN_PINKIE.value: "R1",
                EV_KEY.BTN_BASE.value: "L2",
                EV_KEY.BTN_BASE2.value: "R2",
                EV_KEY.BTN_BASE3.value: "Select",
                EV_KEY.BTN_BASE4.value: "Start",
                EV_KEY.BTN_BASE5.value: "L3",
                EV_KEY.BTN_BASE6.value: "R3",
            }
            return labels.get(code_val, f"Key {code_val}")
        return {
            EV_KEY.BTN_SOUTH.value: "A / Cross",
            EV_KEY.BTN_EAST.value: "B / Circle",
            EV_KEY.BTN_WEST.value: "X / Square",
            EV_KEY.BTN_NORTH.value: "Y / Triangle",
            EV_KEY.BTN_TL.value: "L1 / LB",
            EV_KEY.BTN_TR.value: "R1 / RB",
            EV_KEY.BTN_TL2.value: "L2 / LT",
            EV_KEY.BTN_TR2.value: "R2 / RT",
            EV_KEY.BTN_SELECT.value: "Select / Share",
            EV_KEY.BTN_START.value: "Start / Menu",
            EV_KEY.BTN_MODE.value: "Guide / Home",
            EV_KEY.BTN_THUMBL.value: "L3",
            EV_KEY.BTN_THUMBR.value: "R3",
        }.get(code_val, f"Key {code_val}")

    def _logical_button_for_ev_key(self, code_val: int) -> str | None:
        family = self.info["family"]
        legacy = self.info["uses_legacy_dinput_buttons"]

        if legacy:
            # Standard cheap USB / DragonRise / ShanWan 0x120..0x12f layout
            dinput_map = {
                EV_KEY.BTN_TRIGGER.value: "Y",
                EV_KEY.BTN_THUMB.value: "B",
                EV_KEY.BTN_THUMB2.value: "A",
                EV_KEY.BTN_TOP.value: "X",
                EV_KEY.BTN_TOP2.value: "LB",
                EV_KEY.BTN_PINKIE.value: "RB",
                EV_KEY.BTN_BASE.value: "LT",
                EV_KEY.BTN_BASE2.value: "RT",
                EV_KEY.BTN_BASE3.value: "Back",
                EV_KEY.BTN_BASE4.value: "Start",
                EV_KEY.BTN_BASE5.value: "L3",
                EV_KEY.BTN_BASE6.value: "R3",
            }
            logical = dinput_map.get(code_val)
        else:
            std_map = {
                EV_KEY.BTN_SOUTH.value: "A",
                EV_KEY.BTN_EAST.value: "B",
                EV_KEY.BTN_WEST.value: "X",
                EV_KEY.BTN_NORTH.value: "Y",
                EV_KEY.BTN_TL.value: "LB",
                EV_KEY.BTN_TR.value: "RB",
                EV_KEY.BTN_TL2.value: "LT",
                EV_KEY.BTN_TR2.value: "RT",
                EV_KEY.BTN_SELECT.value: "Back",
                EV_KEY.BTN_START.value: "Start",
                EV_KEY.BTN_MODE.value: "Guide",
                EV_KEY.BTN_THUMBL.value: "L3",
                EV_KEY.BTN_THUMBR.value: "R3",
                EV_KEY.BTN_DPAD_UP.value: "DPadUp",
                EV_KEY.BTN_DPAD_DOWN.value: "DPadDown",
                EV_KEY.BTN_DPAD_LEFT.value: "DPadLeft",
                EV_KEY.BTN_DPAD_RIGHT.value: "DPadRight",
            }
            logical = std_map.get(code_val)

        if not logical:
            return None

        swap_mode = self.cfg.get("swap_ab_xy", "auto")
        do_nintendo_swap = (swap_mode == "on") or (swap_mode == "auto" and family == "nintendo")
        if do_nintendo_swap:
            logical = {"A": "B", "B": "A", "X": "Y", "Y": "X"}.get(logical, logical)

        if self.cfg.get("swap_bumpers_triggers", False):
            logical = {"LB": "LT", "LT": "LB", "RB": "RT", "RT": "RB"}.get(logical, logical)

        return logical

    def _emit_target(self, target: str, pressed: int) -> None:
        if target == "DISABLED":
            return
        pad_events: list[InputEvent] = []
        kb_events: list[InputEvent] = []

        xbox_btn_map = {
            "A": EV_KEY.BTN_SOUTH,
            "B": EV_KEY.BTN_EAST,
            "X": EV_KEY.BTN_WEST,
            "Y": EV_KEY.BTN_NORTH,
            "LB": EV_KEY.BTN_TL,
            "RB": EV_KEY.BTN_TR,
            "Back": EV_KEY.BTN_SELECT,
            "Start": EV_KEY.BTN_START,
            "Guide": EV_KEY.BTN_MODE,
            "L3": EV_KEY.BTN_THUMBL,
            "R3": EV_KEY.BTN_THUMBR,
        }
        if target in xbox_btn_map:
            pad_events.append(InputEvent(xbox_btn_map[target], 1 if pressed else 0))
        elif target == "LT":
            pad_events.append(InputEvent(EV_ABS.ABS_Z, 255 if pressed else 0))
        elif target == "RT":
            pad_events.append(InputEvent(EV_ABS.ABS_RZ, 255 if pressed else 0))
        elif target in ("DPadUp", "DPadDown", "DPadLeft", "DPadRight"):
            axis = EV_ABS.ABS_HAT0Y if target in ("DPadUp", "DPadDown") else EV_ABS.ABS_HAT0X
            val = (-1 if target in ("DPadUp", "DPadLeft") else 1) if pressed else 0
            pad_events.append(InputEvent(axis, val))
        elif target == "SCROLL_UP":
            if pressed:
                kb_events.append(InputEvent(EV_REL.REL_WHEEL, 1))
        elif target == "SCROLL_DOWN":
            if pressed:
                kb_events.append(InputEvent(EV_REL.REL_WHEEL, -1))
        elif target in ("MOUSE_LEFT", "MOUSE_RIGHT", "MOUSE_MIDDLE"):
            mcode = {"MOUSE_LEFT": EV_KEY.BTN_LEFT, "MOUSE_RIGHT": EV_KEY.BTN_RIGHT, "MOUSE_MIDDLE": EV_KEY.BTN_MIDDLE}[target]
            kb_events.append(InputEvent(mcode, 1 if pressed else 0))
        elif target.startswith("KEY_"):
            kcode = _ev_key_by_name(target)
            if kcode is not None:
                kb_events.append(InputEvent(kcode, 1 if pressed else 0))

        if pad_events:
            pad_events.append(InputEvent(EV_SYN.SYN_REPORT, 0))
            self.vpad.send_events(pad_events)
        if kb_events:
            kb_events.append(InputEvent(EV_SYN.SYN_REPORT, 0))
            self.vkb.send_events(kb_events)

    def _sync_sticks_and_triggers(self) -> None:
        lx_raw = self.raw_axes.get(EV_ABS.ABS_X.value, 0)
        ly_raw = self.raw_axes.get(EV_ABS.ABS_Y.value, 0)
        lx_mn, lx_mx = self.abs_bounds.get(EV_ABS.ABS_X.value, (-32768, 32767))
        ly_mn, ly_mx = self.abs_bounds.get(EV_ABS.ABS_Y.value, (-32768, 32767))
        lx = normalize_axis_signed(lx_raw, lx_mn, lx_mx)
        ly = normalize_axis_signed(ly_raw, ly_mn, ly_mx)
        if self.cfg.get("invert_left_y", False):
            ly = -ly
        lx, ly = apply_curve_and_deadzone(lx, ly, float(self.cfg.get("left_deadzone", 0.08)), str(self.cfg.get("response_curve", "linear")))

        if self.info["right_stick_on_z_rz"]:
            rx_code, ry_code = self.rx_axis_code, self.ry_axis_code
        else:
            rx_code, ry_code = EV_ABS.ABS_RX.value, EV_ABS.ABS_RY.value

        rx_raw = self.raw_axes.get(rx_code, 0)
        ry_raw = self.raw_axes.get(ry_code, 0)
        rx_mn, rx_mx = self.abs_bounds.get(rx_code, (-32768, 32767))
        ry_mn, ry_mx = self.abs_bounds.get(ry_code, (-32768, 32767))
        rx = normalize_axis_signed(rx_raw, rx_mn, rx_mx)
        ry = normalize_axis_signed(ry_raw, ry_mn, ry_mx)
        if self.cfg.get("invert_right_y", False):
            ry = -ry
        rx, ry = apply_curve_and_deadzone(rx, ry, float(self.cfg.get("right_deadzone", 0.08)), str(self.cfg.get("response_curve", "linear")))

        self.live_lx = lx
        self.live_ly = ly
        self.live_rx = rx
        self.live_ry = ry
        self.dirty_live = True

        if self.cfg.get("stick_mode") == "kb_mouse":
            self.mouse_dx = rx * 16.0 * float(self.cfg.get("mouse_sensitivity", 1.0))
            self.mouse_dy = ry * 16.0 * float(self.cfg.get("mouse_sensitivity", 1.0))
            next_wasd = {
                "W": ly < -0.30,
                "S": ly > 0.30,
                "A": lx < -0.30,
                "D": lx > 0.30,
            }
            kb_events = []
            for key_ch, active in next_wasd.items():
                if self.wasd_state[key_ch] != active:
                    self.wasd_state[key_ch] = active
                    kb_events.append(InputEvent(_ev_key_by_name(f"KEY_{key_ch}"), 1 if active else 0))
            if kb_events:
                kb_events.append(InputEvent(EV_SYN.SYN_REPORT, 0))
                self.vkb.send_events(kb_events)
        else:
            pad_events = [
                InputEvent(EV_ABS.ABS_X, int(round(lx * 32767))),
                InputEvent(EV_ABS.ABS_Y, int(round(ly * 32767))),
                InputEvent(EV_ABS.ABS_RX, int(round(rx * 32767))),
                InputEvent(EV_ABS.ABS_RY, int(round(ry * 32767))),
                InputEvent(EV_SYN.SYN_REPORT, 0),
            ]
            self.vpad.send_events(pad_events)

        if self.info["has_analog_triggers"]:
            lt_code, rt_code = EV_ABS.ABS_Z.value, EV_ABS.ABS_RZ.value
            lt_mn, lt_mx = self.abs_bounds.get(lt_code, (0, 255))
            rt_mn, rt_mx = self.abs_bounds.get(rt_code, (0, 255))
            thresh = float(self.cfg.get("trigger_threshold", 0.05))
            hair = bool(self.cfg.get("hair_triggers", False))
            lt_val = normalize_trigger(self.raw_axes.get(lt_code, lt_mn), lt_mn, lt_mx, thresh, hair)
            rt_val = normalize_trigger(self.raw_axes.get(rt_code, rt_mn), rt_mn, rt_mx, thresh, hair)

            lt_logical, rt_logical = ("LB", "RB") if self.cfg.get("swap_bumpers_triggers") else ("LT", "RT")
            lt_target = self.cfg["per_button_map"].get(lt_logical, lt_logical)
            rt_target = self.cfg["per_button_map"].get(rt_logical, rt_logical)

            if lt_target in ("LT", "RT") and self.cfg.get("stick_mode") == "gamepad":
                axis = EV_ABS.ABS_Z if lt_target == "LT" else EV_ABS.ABS_RZ
                self.vpad.send_events([InputEvent(axis, lt_val), InputEvent(EV_SYN.SYN_REPORT, 0)])
            elif (lt_val > 0) != (self._last_lt_val > 0):
                self._emit_target(lt_target, 1 if lt_val > 0 else 0)

            if rt_target in ("LT", "RT") and self.cfg.get("stick_mode") == "gamepad":
                axis = EV_ABS.ABS_Z if rt_target == "LT" else EV_ABS.ABS_RZ
                self.vpad.send_events([InputEvent(axis, rt_val), InputEvent(EV_SYN.SYN_REPORT, 0)])
            elif (rt_val > 0) != (self._last_rt_val > 0):
                self._emit_target(rt_target, 1 if rt_val > 0 else 0)

            self._last_lt_val = lt_val
            self._last_rt_val = rt_val
            self.live_lt = lt_val / 255.0
            self.live_rt = rt_val / 255.0
            self.dirty_live = True

    def live_snapshot(self) -> dict[str, Any]:
        return {
            "connected": True,
            "name": self.info.get("name", ""),
            "family": self.info.get("family", "generic"),
            "family_label": self.info.get("family_label", ""),
            "pressed": dict(self.live_logical),
            "lx": round(self.live_lx, 3),
            "ly": round(self.live_ly, 3),
            "rx": round(self.live_rx, 3),
            "ry": round(self.live_ry, 3),
            "lt": round(self.live_lt, 3),
            "rt": round(self.live_rt, 3),
            "last_event": self.last_event_text,
            "ts": time.time(),
        }

    def process_pending(self) -> bool:
        """Read and translate all pending evdev events. Returns False if device disconnected."""
        try:
            events = list(self.dev.events())
        except OSError as exc:
            if exc.errno in (errno.ENODEV, errno.EBADF):
                return False
            return True

        need_stick_sync = False
        for ev in events:
            if ev.type == EV_ABS:
                cval = ev.code.value
                if cval in (EV_ABS.ABS_HAT0X.value, EV_ABS.ABS_HAT0Y.value):
                    if cval == EV_ABS.ABS_HAT0X.value:
                        l_down = ev.value < 0
                        r_down = ev.value > 0
                        self.live_logical["DPadLeft"] = l_down
                        self.live_logical["DPadRight"] = r_down
                        self._emit_target(self.cfg["per_button_map"].get("DPadLeft", "DPadLeft"), 1 if l_down else 0)
                        self._emit_target(self.cfg["per_button_map"].get("DPadRight", "DPadRight"), 1 if r_down else 0)
                        if l_down:
                            self.last_event_text = "D-Pad Left → " + self.cfg["per_button_map"].get("DPadLeft", "DPadLeft")
                        elif r_down:
                            self.last_event_text = "D-Pad Right → " + self.cfg["per_button_map"].get("DPadRight", "DPadRight")
                    else:
                        u_down = ev.value < 0
                        d_down = ev.value > 0
                        self.live_logical["DPadUp"] = u_down
                        self.live_logical["DPadDown"] = d_down
                        self._emit_target(self.cfg["per_button_map"].get("DPadUp", "DPadUp"), 1 if u_down else 0)
                        self._emit_target(self.cfg["per_button_map"].get("DPadDown", "DPadDown"), 1 if d_down else 0)
                        if u_down:
                            self.last_event_text = "D-Pad Up → " + self.cfg["per_button_map"].get("DPadUp", "DPadUp")
                        elif d_down:
                            self.last_event_text = "D-Pad Down → " + self.cfg["per_button_map"].get("DPadDown", "DPadDown")
                    self.dirty_live = True
                else:
                    # Auto-pick active right-stick X axis on DragonRise variants (ABS_Z vs ABS_RX)
                    if self.info.get("right_stick_on_z_rz") and cval in (EV_ABS.ABS_Z.value, EV_ABS.ABS_RX.value):
                        mn, mx = self.abs_bounds.get(cval, (0, 255))
                        center = (mn + mx) / 2.0
                        if abs(ev.value - center) > 18:
                            self.rx_axis_code = cval
                    self.raw_axes[cval] = ev.value
                    need_stick_sync = True
            elif ev.type == EV_KEY:
                logical = self._logical_button_for_ev_key(ev.code.value)
                if logical:
                    pressed = bool(ev.value)
                    self.live_logical[logical] = pressed
                    target = self.cfg["per_button_map"].get(logical, logical)
                    if not self.info.get("has_analog_triggers"):
                        if logical == "LT":
                            self.live_lt = 1.0 if pressed else 0.0
                        elif logical == "RT":
                            self.live_rt = 1.0 if pressed else 0.0
                    if pressed:
                        phys = self._physical_label_for_ev_key(ev.code.value)
                        self.last_event_text = f"{phys} → {target}"
                    self.dirty_live = True
                    self._emit_target(target, ev.value)
        if need_stick_sync:
            self._sync_sticks_and_triggers()
        return True

    def tick_kb_mouse(self) -> None:
        if self.cfg.get("stick_mode") != "kb_mouse":
            return
        dx = int(round(self.mouse_dx))
        dy = int(round(self.mouse_dy))
        if dx != 0 or dy != 0:
            evs = []
            if dx != 0:
                evs.append(InputEvent(EV_REL.REL_X, dx))
            if dy != 0:
                evs.append(InputEvent(EV_REL.REL_Y, dy))
            evs.append(InputEvent(EV_SYN.SYN_REPORT, 0))
            self.vkb.send_events(evs)


def run_daemon() -> int:
    if libevdev is None:
        print("python-libevdev is not installed.", file=sys.stderr)
        return 1

    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    PID_PATH.write_text(str(os.getpid()), encoding="utf-8")

    stop_flag = False

    def _on_sig(_sig, _frame):
        nonlocal stop_flag
        stop_flag = True

    signal.signal(signal.SIGTERM, _on_sig)
    signal.signal(signal.SIGINT, _on_sig)

    bridges: dict[str, ControllerBridge] = {}
    cfg = load_config()
    last_cfg_mtime = CONFIG_PATH.stat().st_mtime if CONFIG_PATH.is_file() else 0.0

    def sync_devices() -> None:
        if not cfg.get("enabled", True):
            for node in list(bridges.keys()):
                bridges.pop(node).close()
            return
        detected = {d["node"]: d for d in scan_physical_controllers()}
        for node in list(bridges.keys()):
            if node not in detected:
                bridges.pop(node).close()
        for node, info in detected.items():
            if node not in bridges:
                try:
                    bridges[node] = ControllerBridge(info, cfg)
                except OSError:
                    pass

    udev_mon = None
    if pyudev is not None:
        try:
            ctx = pyudev.Context()
            udev_mon = pyudev.Monitor.from_netlink(ctx)
            udev_mon.filter_by(subsystem="input")
            udev_mon.start()
        except Exception:
            udev_mon = None

    sync_devices()
    last_rescan = time.monotonic()
    last_live_write = 0.0

    def maybe_publish_live(force: bool = False) -> None:
        nonlocal last_live_write
        if not LIVE_WATCH_PATH.is_file():
            return
        try:
            watch_age = time.time() - LIVE_WATCH_PATH.stat().st_mtime
        except OSError:
            return
        if watch_age > 5.0:
            return
        now_m = time.monotonic()
        any_dirty = force or any(br.dirty_live for br in bridges.values())
        if not any_dirty or (not force and (now_m - last_live_write) < 0.025):
            return
        first_br = next(iter(bridges.values()), None)
        payload = first_br.live_snapshot() if first_br is not None else {
            "connected": False,
            "name": "",
            "family": "",
            "family_label": "",
            "pressed": {},
            "lx": 0.0,
            "ly": 0.0,
            "rx": 0.0,
            "ry": 0.0,
            "lt": 0.0,
            "rt": 0.0,
            "last_event": "",
            "ts": time.time(),
        }
        for br in bridges.values():
            br.dirty_live = False
        tmp = LIVE_PATH.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload), encoding="utf-8")
        os.replace(tmp, LIVE_PATH)
        last_live_write = now_m

    try:
        while not stop_flag:
            now = time.monotonic()
            # Hot-reload config on the go
            cur_mtime = CONFIG_PATH.stat().st_mtime if CONFIG_PATH.is_file() else 0.0
            if cur_mtime != last_cfg_mtime:
                last_cfg_mtime = cur_mtime
                cfg = load_config()
                for br in bridges.values():
                    br.update_config(cfg)
                sync_devices()

            rlist: list[Any] = [br.fd for br in bridges.values() if br.fd >= 0]
            if udev_mon is not None:
                rlist.append(udev_mon.fileno())

            timeout = 0.012 if (bridges and cfg.get("stick_mode") == "kb_mouse") else 0.25
            if rlist:
                ready, _, _ = select.select(rlist, [], [], timeout)
            else:
                time.sleep(timeout)
                ready = []

            if udev_mon is not None and udev_mon.fileno() in ready:
                while True:
                    dev = udev_mon.poll(0)
                    if dev is None:
                        break
                time.sleep(0.08)
                sync_devices()
                last_rescan = now

            for node, br in list(bridges.items()):
                if br.fd in ready:
                    if not br.process_pending():
                        bridges.pop(node).close()
                br.tick_kb_mouse()

            maybe_publish_live(False)

            if now - last_rescan >= 2.0:
                sync_devices()
                maybe_publish_live(False)
                last_rescan = now
    finally:
        for br in list(bridges.values()):
            br.close()
        bridges.clear()
        PID_PATH.unlink(missing_ok=True)
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Sidr Universal Controller Auto-Sync & Remapper")
    sub = parser.add_subparsers(dest="cmd")
    sub.add_parser("status")
    sub.add_parser("get-config")
    p_save = sub.add_parser("save-config")
    p_save.add_argument("--json", required=True)
    p_preset = sub.add_parser("apply-preset")
    p_preset.add_argument("preset_id")
    sub.add_parser("reset-keys")
    sub.add_parser("start-daemon")
    sub.add_parser("stop-daemon")
    sub.add_parser("restart-daemon")
    parser.add_argument("--daemon", action="store_true")
    args = parser.parse_args()

    if args.daemon:
        return run_daemon()

    if args.cmd == "status":
        print(json.dumps(build_status_payload()))
        return 0
    if args.cmd == "get-config":
        print(json.dumps({"ok": True, "config": load_config()}))
        return 0
    if args.cmd == "save-config":
        cfg = save_config(json.loads(args.json))
        if cfg.get("enabled", True):
            start_daemon_bg()
        else:
            stop_daemon_bg()
        print(json.dumps({"ok": True, "config": cfg}))
        return 0
    if args.cmd == "apply-preset":
        cfg = apply_preset(args.preset_id)
        if cfg.get("enabled", True):
            start_daemon_bg()
        print(json.dumps({"ok": True, "config": cfg}))
        return 0
    if args.cmd == "reset-keys":
        cur = load_config()
        cur["per_button_map"] = dict(DEFAULT_BUTTON_MAP)
        cur["active_preset"] = "auto"
        cfg = save_config(cur)
        print(json.dumps({"ok": True, "config": cfg}))
        return 0
    if args.cmd == "start-daemon":
        print(json.dumps(start_daemon_bg()))
        return 0
    if args.cmd == "stop-daemon":
        print(json.dumps(stop_daemon_bg()))
        return 0
    if args.cmd == "restart-daemon":
        stop_daemon_bg()
        print(json.dumps(start_daemon_bg()))
        return 0

    print(json.dumps(build_status_payload()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
