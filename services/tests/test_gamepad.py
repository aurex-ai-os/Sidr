"""Tests for scripts/sidr-gamepad.py Universal Controller Auto-Sync & Remapper."""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

from libevdev import EV_ABS, EV_KEY

SCRIPT_PATH = Path(__file__).resolve().parents[2] / "scripts" / "sidr-gamepad.py"


def _load_mod():
    spec = importlib.util.spec_from_file_location("sidr_gamepad", SCRIPT_PATH)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    sys.modules["sidr_gamepad"] = mod
    spec.loader.exec_module(mod)
    return mod


def test_classify_xbox_ps5_switch_and_cheap_generic():
    mod = _load_mod()

    std_keys = {
        EV_KEY.BTN_SOUTH.value,
        EV_KEY.BTN_EAST.value,
        EV_KEY.BTN_WEST.value,
        EV_KEY.BTN_NORTH.value,
    }
    std_abs = {
        EV_ABS.ABS_X.value,
        EV_ABS.ABS_Y.value,
        EV_ABS.ABS_RX.value,
        EV_ABS.ABS_RY.value,
        EV_ABS.ABS_Z.value,
        EV_ABS.ABS_RZ.value,
    }

    xbox = mod.classify_controller_info(
        "Microsoft X-Box 360 pad", 0x045E, 0x028E, std_keys, std_abs
    )
    assert xbox["is_gamepad"] and xbox["family"] == "xbox"
    assert not xbox["uses_legacy_dinput_buttons"]

    ps5 = mod.classify_controller_info(
        "Sony Interactive Entertainment DualSense Wireless Controller",
        0x054C,
        0x0CE6,
        std_keys,
        std_abs,
    )
    assert ps5["is_gamepad"] and ps5["family"] == "playstation"
    assert ps5["has_analog_triggers"]

    switch_abs = {EV_ABS.ABS_X.value, EV_ABS.ABS_Y.value, EV_ABS.ABS_RX.value, EV_ABS.ABS_RY.value}
    switch = mod.classify_controller_info(
        "Nintendo Switch Pro Controller",
        0x057E,
        0x2009,
        std_keys | {EV_KEY.BTN_TL2.value, EV_KEY.BTN_TR2.value},
        switch_abs,
    )
    assert switch["is_gamepad"] and switch["family"] == "nintendo"
    assert not switch["has_analog_triggers"]

    cheap_keys = {
        EV_KEY.BTN_TRIGGER.value,
        EV_KEY.BTN_THUMB.value,
        EV_KEY.BTN_THUMB2.value,
        EV_KEY.BTN_TOP.value,
    }
    # DragonRise 0079:0006 exposes ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RZ (without ABS_RY)
    cheap_abs = {
        EV_ABS.ABS_X.value,
        EV_ABS.ABS_Y.value,
        EV_ABS.ABS_Z.value,
        EV_ABS.ABS_RX.value,
        EV_ABS.ABS_RZ.value,
        EV_ABS.ABS_HAT0X.value,
        EV_ABS.ABS_HAT0Y.value,
    }
    cheap = mod.classify_controller_info(
        "DragonRise Inc.   Generic   USB  Joystick  ", 0x0079, 0x0006, cheap_keys, cheap_abs
    )
    assert cheap["is_gamepad"] and cheap["family"] == "generic"
    assert cheap["uses_legacy_dinput_buttons"]
    assert cheap["right_stick_on_z_rz"]
    assert not cheap["has_analog_triggers"]


def test_reject_non_gamepad_and_virtual_devices():
    mod = _load_mod()

    kbd_keys = {EV_KEY.KEY_A.value, EV_KEY.KEY_Z.value, EV_KEY.BTN_SOUTH.value}
    std_abs = {EV_ABS.ABS_X.value, EV_ABS.ABS_Y.value}
    assert not mod.classify_controller_info("USB Keyboard", 0x1A2C, 0x2124, kbd_keys, std_abs)[
        "is_gamepad"
    ]
    assert not mod.classify_controller_info(
        "DualSense Wireless Controller Motion Sensors",
        0x054C,
        0x0CE6,
        {EV_KEY.BTN_SOUTH.value},
        std_abs,
    )["is_gamepad"]
    assert not mod.classify_controller_info(
        mod.VIRTUAL_PAD_NAME,
        0x045E,
        0x028E,
        {EV_KEY.BTN_SOUTH.value},
        std_abs,
        "sidr-virtual-xinput",
    )["is_gamepad"]


def test_deadzone_curves_and_triggers():
    mod = _load_mod()

    assert mod.apply_curve_and_deadzone(0.05, 0.04, 0.08, "linear") == (0.0, 0.0)
    lx, ly = mod.apply_curve_and_deadzone(0.5, 0.0, 0.08, "linear")
    px, _ = mod.apply_curve_and_deadzone(0.5, 0.0, 0.08, "precise")
    ax, _ = mod.apply_curve_and_deadzone(0.5, 0.0, 0.08, "aggressive")
    assert 0.0 < px < lx < ax <= 1.0
    assert abs(ly) < 1e-9

    assert mod.normalize_trigger(10, 0, 255, 0.05, False) == 0
    assert mod.normalize_trigger(30, 0, 255, 0.05, True) == 255
    assert 0 < mod.normalize_trigger(128, 0, 255, 0.05, False) < 255


def test_config_presets_and_persistence(tmp_path, monkeypatch):
    mod = _load_mod()
    monkeypatch.setattr(mod, "CONFIG_DIR", tmp_path)
    monkeypatch.setattr(mod, "CONFIG_PATH", tmp_path / "gamepad.json")

    cfg = mod.apply_preset("competitive_fps")
    assert cfg["active_preset"] == "competitive_fps"
    assert cfg["hair_triggers"] is True
    assert cfg["left_deadzone"] == 0.04

    mc = mod.apply_preset("minecraft_java")
    assert mc["stick_mode"] == "kb_mouse"
    assert mc["per_button_map"]["A"] == "KEY_SPACE"
    assert mc["per_button_map"]["RT"] == "MOUSE_LEFT"

    gta = mod.apply_preset("gta_action")
    assert gta["stick_mode"] == "gamepad"
    assert gta["response_curve"] == "precise"
    assert gta["per_button_map"]["A"] == "A"
