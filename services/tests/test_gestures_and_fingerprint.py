"""Tests for Sidr Windows-style touchpad gestures and fingerprint PAM/config helpers."""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path
from types import ModuleType

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPTS_DIR = REPO_ROOT / "scripts"


def _load_script_module(name: str, filename: str) -> ModuleType:
    spec = importlib.util.spec_from_file_location(name, SCRIPTS_DIR / filename)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


gestures_mod = _load_script_module("sidr_gestures", "sidr-gestures.py")
fp_mod = _load_script_module("sidr_fingerprint", "sidr-fingerprint.py")


def test_gestures_defaults_and_sanitization(tmp_path: Path) -> None:
    cfg = gestures_mod.sanitize_config(
        {
            "scroll_factor": 99.0,
            "sensitivity": -5.0,
            "swipe_distance": 10,
            "active_preset": "invalid_preset",
            "actions": {"swipe_3_up": "overview", "swipe_3_down": "nonexistent_action"},
        }
    )
    assert cfg["scroll_factor"] == 3.0
    assert cfg["sensitivity"] == -1.0
    assert cfg["swipe_distance"] == 120
    assert cfg["active_preset"] == "windows_11"
    assert cfg["actions"]["swipe_3_up"] == "overview"
    assert cfg["actions"]["swipe_3_down"] == "show_desktop"

    cfg_path = tmp_path / "gestures.json"
    gestures_mod.save_config(cfg, cfg_path)
    loaded = gestures_mod.load_config(cfg_path)
    assert loaded == cfg


def test_gestures_render_hyprland_lua_windows_11() -> None:
    cfg = gestures_mod.default_config()
    lua = gestures_mod.render_hyprland_lua(cfg)
    assert "natural_scroll = true" in lua
    assert "tap_to_click = true" in lua
    assert 'hl.gesture({ fingers = 3, direction = "up"' in lua
    assert 'hl.gesture({ fingers = 3, direction = "down"' in lua
    assert 'hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace" })' in lua
    assert 'hl.gesture({ fingers = 2, direction = "pinchin"' in lua
    assert 'hl.gesture({ fingers = 2, direction = "pinchout"' in lua

    cfg["enabled"] = False
    disabled_lua = gestures_mod.render_hyprland_lua(cfg)
    assert "hl.gesture(" not in disabled_lua


def test_fingerprint_config_and_pam_policy(tmp_path: Path) -> None:
    cfg = fp_mod.sanitize_config(
        {
            "enabled": False,
            "preferred_finger": "invalid-finger",
            "enable_sudo": True,
        }
    )
    assert cfg["enabled"] is False
    assert cfg["preferred_finger"] == "right-index-finger"
    assert cfg["enable_sudo"] is True

    login_pam = tmp_path / "system-local-login"
    sddm_pam = tmp_path / "sddm"
    sudo_pam = tmp_path / "sudo"
    orig_login = "#%PAM-1.0\nauth      include   system-login\naccount   include   system-login\n"
    orig_sddm = "#%PAM-1.0\nauth        include     system-login\n"
    orig_sudo = "#%PAM-1.0\nauth\t\tinclude\t\tsystem-auth\n"
    login_pam.write_text(orig_login, encoding="utf-8")
    sddm_pam.write_text(orig_sddm, encoding="utf-8")
    sudo_pam.write_text(orig_sudo, encoding="utf-8")

    pam_map = {"login": login_pam, "sddm": sddm_pam, "sudo": sudo_pam}
    res = fp_mod.apply_pam_policy(
        login_enabled=True,
        sddm_enabled=False,
        sudo_enabled=True,
        pam_files=pam_map,
    )
    assert res["ok"] is True
    assert res["pam"]["login"]["enabled"] is True
    assert res["pam"]["sddm"]["enabled"] is False
    assert res["pam"]["sudo"]["enabled"] is True
    assert (tmp_path / "system-local-login.sidr-backup").read_text(encoding="utf-8") == orig_login

    # Verify idempotent removal
    res2 = fp_mod.apply_pam_policy(
        login_enabled=False,
        sddm_enabled=False,
        sudo_enabled=False,
        pam_files=pam_map,
    )
    assert res2["pam"]["login"]["enabled"] is False
    assert res2["pam"]["sudo"]["enabled"] is False
    assert "pam_fprintd.so" not in login_pam.read_text(encoding="utf-8")


def test_fingerprint_usb_hardware_diagnostic(tmp_path: Path) -> None:
    usb_dev = tmp_path / "usb_devices" / "1-5"
    usb_dev.mkdir(parents=True)
    (usb_dev / "idVendor").write_text("06cb\n", encoding="utf-8")
    (usb_dev / "idProduct").write_text("00be\n", encoding="utf-8")

    found = fp_mod.detect_usb_fingerprint_hardware(tmp_path / "usb_devices")
    assert len(found) == 1
    assert found[0]["id"] == "06cb:00be"
    assert "synaTudor" in found[0]["note"]


def test_fingerprint_pam_edits_preserve_unmanaged_rules() -> None:
    original = (
        "#%PAM-1.0\n"
        "auth sufficient pam_fprintd.so\n"
        "auth include system-auth # distro rule\n"
    )
    enabled = fp_mod.update_pam_file_content(original, True)
    assert enabled.count("pam_fprintd.so") == 1
    assert "auth sufficient pam_fprintd.so\n" in enabled
    assert "auth include system-auth # distro rule" in enabled

    disabled = fp_mod.update_pam_file_content(
        enabled + "auth sufficient pam_fprintd.so # sidr-managed\n", False
    )
    assert "auth sufficient pam_fprintd.so\n" in disabled
    assert "# sidr-managed" not in disabled


def test_gestures_hyprland_loader_uses_dofile_when_present(tmp_path: Path) -> None:
    lua_entry = tmp_path / "hyprland.lua"
    lua_entry.write_text('dofile(luaDir .. "/input.lua")\n', encoding="utf-8")
    gestures_mod._ensure_hyprland_lua_requires_gestures(lua_entry)
    assert 'dofile(luaDir .. "/gestures.lua")' in lua_entry.read_text(encoding="utf-8")
    assert 'require("gestures")' not in lua_entry.read_text(encoding="utf-8")

    req_entry = tmp_path / "hyprland_req.lua"
    req_entry.write_text('require("input")\n', encoding="utf-8")
    gestures_mod._ensure_hyprland_lua_requires_gestures(req_entry)
    assert 'require("gestures")' in req_entry.read_text(encoding="utf-8")
