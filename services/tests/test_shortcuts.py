"""Tests for scripts/sidr-shortcuts.py Hyprland keybinds manager."""

# The embedded sample is Lua; preserve its realistic single-line statements.
# ruff: noqa: E501

from __future__ import annotations

import importlib.util
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parents[2] / "scripts" / "sidr-shortcuts.py"


def _load_module():
    spec = importlib.util.spec_from_file_location("sidr_shortcuts", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


SAMPLE_KEYBINDS = """-- Hyprland Keybinds
local home = os.getenv("HOME") or ""
local mainMod = "SUPER"
local qsIpc = "quickshell ipc call shell "

-- Quickshell Shell Surfaces
hl.bind(mainMod .. " + Space", hl.dsp.exec_cmd(qsIpc .. "toggleLauncher"), { desc = "Toggle application launcher" })
hl.bind(mainMod .. " + Q", hl.dsp.window.close(), { desc = "Close active window" })

hl.bind("ALT + Tab", function()
    enterAltTab(false)
end, { desc = "Open visual window switcher forward (hold Alt)" })

if hl.define_submap then
    hl.define_submap("alttab", function()
        hl.bind("Escape", hl.dsp.submap("reset"))
    end)
end

for i = 1, 10 do
    local key = i % 10
    hl.bind(mainMod .. " + " .. key, hl.dsp.focus({ workspace = i }), { desc = "Switch to workspace " .. i })
end

-- Media, Volume & Brightness Keys
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"), { desc = "Color picker (copy hex)" })
"""


def test_list_skips_submaps_and_parses_all_top_level_binds(tmp_path: Path) -> None:
    mod = _load_module()
    kb = tmp_path / "keybinds.lua"
    kb.write_text(SAMPLE_KEYBINDS, encoding="utf-8")

    res = mod.cmd_list(kb)
    assert res["ok"] is True
    shortcuts = res["shortcuts"]
    # 6 top-level binds (Escape inside alttab submap must NOT be exposed)
    assert len(shortcuts) == 6
    combos = [s["displayCombo"] for s in shortcuts]
    assert "Super + Space" in combos
    assert "Super + Q" in combos
    assert "Alt + Tab" in combos
    assert "Super + 1-0" in combos
    assert "Vol +" in combos
    assert "Super + Shift + C" in combos
    assert all(s["key"] != "Escape" for s in shortcuts)

    ws_group = next(s for s in shortcuts if s["isGroup"])
    assert ws_group["description"] == "Switch to workspace 1–10"
    assert ws_group["keyEditable"] is False

    picker = next(s for s in shortcuts if s["key"] == "C")
    assert picker["commandEditable"] is True
    assert picker["command"] == "hyprpicker -a"


def test_edit_shortcut_preserves_multiline_and_updates_desc_and_command(tmp_path: Path) -> None:
    mod = _load_module()
    kb = tmp_path / "keybinds.lua"
    kb.write_text(SAMPLE_KEYBINDS, encoding="utf-8")

    listed = mod.cmd_list(kb)["shortcuts"]
    alt_tab = next(s for s in listed if s["key"] == "Tab")
    res = mod.cmd_edit(
        kb,
        alt_tab["lineStart"],
        alt_tab["lineEnd"],
        "SUPER,ALT",
        "Tab",
        "Cycle windows with Super+Alt+Tab",
        None,
        reload_hypr=False,
    )
    assert res["ok"] is True

    listed2 = mod.cmd_list(kb)["shortcuts"]
    updated = next(s for s in listed2 if s["key"] == "Tab")
    assert updated["mods"] == ["SUPER", "ALT"]
    assert updated["description"] == "Cycle windows with Super+Alt+Tab"

    # Also test editing a command-editable exec_cmd shortcut
    picker = next(s for s in listed2 if s["key"] == "C")
    res2 = mod.cmd_edit(
        kb,
        picker["lineStart"],
        picker["lineEnd"],
        "SUPER,CTRL",
        "P",
        "Pick hex color",
        "hyprpicker -a -n",
        reload_hypr=False,
    )
    assert res2["ok"] is True

    listed3 = mod.cmd_list(kb)["shortcuts"]
    picker2 = next(s for s in listed3 if s["key"] == "P")
    assert picker2["mods"] == ["SUPER", "CTRL"]
    assert picker2["description"] == "Pick hex color"
    assert picker2["command"] == "hyprpicker -a -n"


def test_add_delete_undo_and_restore_defaults(tmp_path: Path) -> None:
    mod = _load_module()
    kb = tmp_path / "keybinds.lua"
    kb.write_text(SAMPLE_KEYBINDS, encoding="utf-8")

    # Add custom shortcut
    add_res = mod.cmd_add(
        kb,
        "SUPER,ALT",
        "K",
        "Open Calculator",
        "kcalc",
        reload_hypr=False,
    )
    assert add_res["ok"] is True

    listed = mod.cmd_list(kb)["shortcuts"]
    assert len(listed) == 7
    added = next(s for s in listed if s["description"] == "Open Calculator")
    assert added["isCustom"] is True
    assert added["mods"] == ["SUPER", "ALT"]
    assert added["key"] == "K"
    assert added["command"] == "kcalc"

    # Delete it
    del_res = mod.cmd_delete(kb, added["lineStart"], added["lineEnd"], reload_hypr=False)
    assert del_res["ok"] is True
    listed_after_del = mod.cmd_list(kb)["shortcuts"]
    assert len(listed_after_del) == 6
    assert all(s["description"] != "Open Calculator" for s in listed_after_del)

    # Undo should bring it back
    undo_res = mod.cmd_undo(kb, reload_hypr=False)
    assert undo_res["ok"] is True
    listed_after_undo = mod.cmd_list(kb)["shortcuts"]
    assert len(listed_after_undo) == 7

    # Restore defaults should revert back to original 6
    rst_res = mod.cmd_restore_defaults(kb, reload_hypr=False)
    assert rst_res["ok"] is True
    listed_after_rst = mod.cmd_list(kb)["shortcuts"]
    assert len(listed_after_rst) == 6


def test_lua_syntax_guard_rejects_invalid_lua(tmp_path: Path) -> None:
    mod = _load_module()
    kb = tmp_path / "keybinds.lua"
    kb.write_text(SAMPLE_KEYBINDS, encoding="utf-8")

    bad_res = mod.write_validated_keybinds(kb, "hl.bind(((", reload_hypr=False)
    assert bad_res["ok"] is False
    assert "syntax" in bad_res["error"].lower()
    # Original file must remain untouched
    assert kb.read_text(encoding="utf-8") == SAMPLE_KEYBINDS
