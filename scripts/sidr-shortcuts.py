#!/usr/bin/env python3
"""Beginner-friendly Hyprland Lua keybinds manager for Sidr Settings.

Reads, lists, validates, edits, adds, deletes, and restores shortcuts in
~/.config/hypr/lua/keybinds.lua while validating Lua syntax with `luac -p`
and safely reloading Hyprland via `hyprctl reload`.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any


DEFAULT_KEYBINDS_PATH = Path.home() / ".config" / "hypr" / "lua" / "keybinds.lua"
REPO_KEYBINDS_FALLBACK = (
    Path(__file__).resolve().parent.parent / "integrations" / "hyprland" / "keybinds.lua"
)

MOD_ORDER = ["SUPER", "CTRL", "ALT", "SHIFT"]
MOD_ALIASES = {
    "SUPER": "SUPER",
    "META": "SUPER",
    "MOD4": "SUPER",
    "WIN": "SUPER",
    "CTRL": "CTRL",
    "CONTROL": "CTRL",
    "ALT": "ALT",
    "MOD1": "ALT",
    "SHIFT": "SHIFT",
}

MOD_DISPLAY = {
    "SUPER": "Super",
    "CTRL": "Ctrl",
    "ALT": "Alt",
    "SHIFT": "Shift",
}

KEY_FRIENDLY_MAP = {
    "Super_L": "Super Tap",
    "Super_R": "Super (Right)",
    "Return": "Enter",
    "Space": "Space",
    "Tab": "Tab",
    "ISO_Left_Tab": "Shift+Tab",
    "Escape": "Esc",
    "BackSpace": "Backspace",
    "Delete": "Delete",
    "Print": "Print Screen",
    "slash": "/",
    "backslash": "\\",
    "comma": ",",
    "period": ".",
    "minus": "-",
    "equal": "=",
    "left": "←",
    "right": "→",
    "up": "↑",
    "down": "↓",
    "mouse:272": "Left Click",
    "mouse:273": "Right Click",
    "mouse:274": "Middle Click",
    "mouse_down": "Scroll Down",
    "mouse_up": "Scroll Up",
    "XF86AudioRaiseVolume": "Vol +",
    "XF86AudioLowerVolume": "Vol -",
    "XF86AudioMute": "Mute",
    "XF86AudioMicMute": "Mic Mute",
    "XF86MonBrightnessUp": "Bright +",
    "XF86MonBrightnessDown": "Bright -",
    "XF86AudioNext": "Next Track",
    "XF86AudioPrev": "Prev Track",
    "XF86AudioPlay": "Play / Pause",
    "XF86AudioPause": "Pause",
}

FALLBACK_DESCRIPTIONS = {
    "XF86AudioRaiseVolume": "Increase volume (+5%)",
    "XF86AudioLowerVolume": "Decrease volume (-5%)",
    "XF86AudioMute": "Mute or unmute speaker audio",
    "XF86AudioMicMute": "Mute or unmute microphone",
    "XF86MonBrightnessUp": "Increase screen brightness (+5%)",
    "XF86MonBrightnessDown": "Decrease screen brightness (-5%)",
    "XF86AudioNext": "Next media track",
    "XF86AudioPrev": "Previous media track",
    "XF86AudioPlay": "Play or pause media",
    "XF86AudioPause": "Pause media playback",
    "mouse_down": "Switch to next workspace (scroll down)",
    "mouse_up": "Switch to previous workspace (scroll up)",
    "mouse:272": "Drag active window",
    "mouse:273": "Resize active window",
}


def lua_escape(value: str) -> str:
    """Escape a Python string for safe inclusion inside a Lua double-quoted literal."""
    out = []
    for ch in value:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        else:
            out.append(ch)
    return "".join(out)


def lua_unescape(value: str) -> str:
    """Unescape common Lua string escape sequences."""
    replacements = {
        r"\\": "\\",
        r"\"": '"',
        r"\'": "'",
        r"\n": "\n",
        r"\r": "\r",
        r"\t": "\t",
    }
    res = []
    i = 0
    while i < len(value):
        if value[i] == "\\" and i + 1 < len(value):
            pair = value[i : i + 2]
            if pair in replacements:
                res.append(replacements[pair])
                i += 2
                continue
        res.append(value[i])
        i += 1
    return "".join(res)


def _skip_lua_string(text: str, pos: int) -> int:
    """Return index right after Lua quoted string starting at pos."""
    quote = text[pos]
    i = pos + 1
    n = len(text)
    while i < n:
        if text[i] == "\\":
            i += 2
            continue
        if text[i] == quote:
            return i + 1
        i += 1
    return n


def _skip_lua_comment(text: str, pos: int) -> int:
    """Return index right after Lua comment starting at '--' at pos."""
    n = len(text)
    if text.startswith("--[[", pos):
        end = text.find("]]", pos + 4)
        return end + 2 if end != -1 else n
    end = text.find("\n", pos + 2)
    return end if end != -1 else n


def _split_top_level_args(inner: str) -> list[tuple[int, int, str]]:
    """Split comma-separated Lua arguments with relative (start, end, text) offsets."""
    args: list[tuple[int, int, str]] = []
    n = len(inner)
    i = 0
    arg_start = 0
    paren = 0
    brace = 0
    bracket = 0
    func_depth = 0

    while i < n:
        ch = inner[i]
        if ch in ('"', "'"):
            i = _skip_lua_string(inner, i)
            continue
        if inner.startswith("--", i):
            i = _skip_lua_comment(inner, i)
            continue
        if ch == "(":
            paren += 1
        elif ch == ")":
            paren = max(0, paren - 1)
        elif ch == "{":
            brace += 1
        elif ch == "}":
            brace = max(0, brace - 1)
        elif ch == "[":
            bracket += 1
        elif ch == "]":
            bracket = max(0, bracket - 1)
        elif (ch.isalpha() or ch == "_") and (i == 0 or not (inner[i - 1].isalnum() or inner[i - 1] == "_")):
            m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", inner[i:])
            if m:
                word = m.group(0)
                if word == "function":
                    func_depth += 1
                elif word == "end" and func_depth > 0:
                    func_depth -= 1
                i += len(word)
                continue
        elif ch == "," and paren == 0 and brace == 0 and bracket == 0 and func_depth == 0:
            args.append((arg_start, i, inner[arg_start:i]))
            arg_start = i + 1
        i += 1

    if arg_start <= n:
        tail = inner[arg_start:n]
        if tail.strip() != "" or args:
            args.append((arg_start, n, tail))
    return args


def _find_line_number(text: str, offset: int) -> int:
    """1-based line number for character offset."""
    return text.count("\n", 0, offset) + 1


def _extract_main_mod(text: str) -> str:
    m = re.search(r'^\s*(?:local\s+)?mainMod\s*=\s*"([^"]+)"', text, re.MULTILINE)
    return m.group(1).strip() if m else "SUPER"


def _eval_key_expr(expr: str, main_mod: str) -> tuple[list[str], str, bool]:
    """Parse Lua key expression (e.g. mainMod .. ' + SHIFT + S') into (mods, key, is_group)."""
    raw = expr.strip()
    is_group = bool(re.search(r"\bkey\b", raw))
    # Replace Lua concatenation pieces with literal text
    pieces: list[str] = []
    i = 0
    n = len(raw)
    while i < n:
        ch = raw[i]
        if ch in ('"', "'"):
            end = _skip_lua_string(raw, i)
            pieces.append(lua_unescape(raw[i + 1 : end - 1]))
            i = end
            continue
        if raw.startswith("..", i):
            i += 2
            continue
        if ch.isspace():
            i += 1
            continue
        m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", raw[i:])
        if m:
            ident = m.group(0)
            if ident == "mainMod":
                pieces.append(main_mod)
            elif ident == "key":
                pieces.append("1-0")
            else:
                pieces.append(ident)
            i += len(ident)
            continue
        i += 1

    combo = "".join(pieces).strip()
    tokens = [t.strip() for t in combo.split("+") if t.strip()]
    if not tokens:
        return [], combo, is_group

    mods: list[str] = []
    key_token = tokens[-1]
    for tok in tokens[:-1]:
        norm = MOD_ALIASES.get(tok.upper())
        if norm and norm not in mods:
            mods.append(norm)
        elif tok.upper() not in MOD_ALIASES:
            # Unusual multi-token edge: keep last as key
            pass
    # Sort modifiers consistently
    mods = [m for m in MOD_ORDER if m in mods]
    return mods, key_token, is_group


def _friendly_key_label(key_token: str) -> str:
    if key_token in KEY_FRIENDLY_MAP:
        return KEY_FRIENDLY_MAP[key_token]
    if len(key_token) == 1 and key_token.isalpha():
        return key_token.upper()
    return key_token


def _format_display_combo(mods: list[str], key_token: str) -> tuple[str, list[str]]:
    tokens = [MOD_DISPLAY.get(m, m.title()) for m in mods]
    tokens.append(_friendly_key_label(key_token))
    return " + ".join(tokens), tokens


def _parse_options_table(arg3: str) -> dict[str, Any]:
    opts: dict[str, Any] = {
        "desc": "",
        "locked": False,
        "repeating": False,
        "release": False,
        "mouse": False,
    }
    # Handle concatenated desc like "Switch to workspace " .. i first
    m_desc_concat = re.search(r'\bdesc\s*=\s*"((?:[^"\\]|\\.)*)"\s*\.\.\s*([A-Za-z_0-9]+)', arg3)
    if m_desc_concat:
        opts["desc"] = lua_unescape(m_desc_concat.group(1)).strip() + " 1–10"
    else:
        m_desc = re.search(r'\bdesc\s*=\s*"((?:[^"\\]|\\.)*)"', arg3)
        if m_desc:
            opts["desc"] = lua_unescape(m_desc.group(1))
        else:
            m_desc_sq = re.search(r"\bdesc\s*=\s*'((?:[^'\\]|\\.)*)'", arg3)
            if m_desc_sq:
                opts["desc"] = lua_unescape(m_desc_sq.group(1))

    for flag in ("locked", "repeating", "release", "mouse"):
        if re.search(rf"\b{flag}\s*=\s*true\b", arg3):
            opts[flag] = True
    return opts


def _parse_action(arg2: str, key_token: str) -> tuple[str, str, bool]:
    """Return (action_type, command_str, command_editable)."""
    raw = arg2.strip()
    if key_token.startswith("mouse"):
        return "mouse", raw, False

    # Pure literal hl.dsp.exec_cmd("...")
    m_exec = re.fullmatch(r'hl\.dsp\.exec_cmd\(\s*"((?:[^"\\]|\\.)*)"\s*\)', raw)
    if m_exec:
        return "exec", lua_unescape(m_exec.group(1)), True

    m_exec_sq = re.fullmatch(r"hl\.dsp\.exec_cmd\(\s*'((?:[^'\\]|\\.)*)'\s*\)", raw)
    if m_exec_sq:
        return "exec", lua_unescape(m_exec_sq.group(1)), True

    # Built-in friendly variable commands (read-only command string, editable keys/desc)
    if "hl.dsp.exec_cmd" in raw:
        if "terminal" in raw and "btop" in raw:
            return "exec", "kitty -e btop", False
        if raw == "hl.dsp.exec_cmd(terminal)":
            return "exec", "kitty (Default Terminal)", False
        if raw == "hl.dsp.exec_cmd(fileManager)":
            return "exec", "dolphin (File Manager)", False
        if raw == "hl.dsp.exec_cmd(browser)":
            return "exec", "zen-browser (Default Browser)", False
        return "exec", raw, False

    if raw.startswith("hl.dsp.window."):
        return "window", raw, False
    if raw.startswith("hl.dsp.focus"):
        return "focus", raw, False
    if raw.startswith("hl.dsp.workspace"):
        return "workspace", raw, False
    if raw.startswith("hl.dsp.layout"):
        return "layout", raw, False
    if raw.startswith("hl.dsp.exit"):
        return "session", raw, False
    return "lua", raw, False


def _infer_category(section_comment: str, key_token: str, action_type: str, raw_action: str, desc: str) -> str:
    sec = section_comment.lower()
    d = desc.lower()
    if "custom shortcuts" in sec:
        return "Custom"
    if key_token.startswith("mouse") or "mouse" in sec:
        return "Mouse"
    if "lock screen" in d or "power menu" in d or "reload hyprland" in d or "exit hyprland" in d or action_type == "session":
        return "System"
    if "media" in sec or "volume" in sec or "brightness" in sec or key_token.startswith("XF86"):
        return "Capture & Media"
    if "screenshot" in sec or "recording" in sec or "ocr" in d or "lens" in d or "color picker" in d or "print" in key_token.lower():
        return "Capture & Media"
    if "workspace" in sec or "workspace" in d or "scratchpad" in d:
        return "Workspaces"
    if "quickshell shell" in sec or "launcher" in d or "quick settings" in d or "sidr settings" in d or "notification" in d or "ai command" in d or "clipboard" in d or "cheat sheet" in d or "mission control" in d:
        return "Shell & AI"
    if "core applications" in sec or "terminal" in d or "file manager" in d or "browser" in d or "system monitor" in d or "widget edit" in d:
        return "Apps"
    if "window" in sec or "focus" in sec or "swap" in sec or "resize" in sec or "snap" in d or "minimize" in d or "switcher" in d:
        return "Windows"
    if action_type == "exec":
        return "Apps"
    return "Windows"


def _compute_submap_ranges(text: str) -> list[tuple[int, int]]:
    """Find character ranges of hl.define_submap(...) blocks so internal submap binds are ignored."""
    ranges: list[tuple[int, int]] = []
    n = len(text)
    i = 0
    while i < n:
        if text[i] in ('"', "'"):
            i = _skip_lua_string(text, i)
            continue
        if text.startswith("--", i):
            i = _skip_lua_comment(text, i)
            continue
        if text.startswith("hl.define_submap", i) and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_")):
            paren_pos = text.find("(", i)
            if paren_pos == -1:
                break
            depth = 1
            j = paren_pos + 1
            while j < n and depth > 0:
                if text[j] in ('"', "'"):
                    j = _skip_lua_string(text, j)
                    continue
                if text.startswith("--", j):
                    j = _skip_lua_comment(text, j)
                    continue
                if text[j] == "(":
                    depth += 1
                elif text[j] == ")":
                    depth -= 1
                j += 1
            ranges.append((i, j))
            i = j
            continue
        i += 1
    return ranges


def _inside_ranges(pos: int, ranges: list[tuple[int, int]]) -> bool:
    return any(start <= pos < end for start, end in ranges)


def parse_keybinds(text: str) -> list[dict[str, Any]]:
    """Parse all top-level hl.bind(...) statements in keybinds.lua."""
    main_mod = _eval_main_mod = _extract_main_mod(text)
    submap_ranges = _compute_submap_ranges(text)

    # Map line numbers to nearest preceding `-- Section` header comment
    lines = text.splitlines()
    line_sections: list[str] = []
    current_section = ""
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("--") and not stripped.startswith("---"):
            comment_txt = stripped.lstrip("-").strip()
            if comment_txt and not comment_txt.startswith("Synced reference"):
                current_section = comment_txt
        line_sections.append(current_section)

    results: list[dict[str, Any]] = []
    n = len(text)
    i = 0
    in_for_loop = False
    for_block_depth = 0

    while i < n:
        if text[i] in ('"', "'"):
            i = _skip_lua_string(text, i)
            continue
        if text.startswith("--", i):
            i = _skip_lua_comment(text, i)
            continue

        # Track simple `for ... do ... end` blocks so workspace loops are tagged cleanly
        if (text[i].isalpha() or text[i] == "_") and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_")):
            if text.startswith("for", i) and not text[i + 3 : i + 4].isalnum():
                if re.match(r"for\s+[^=\n]+=\s*1\s*,\s*10\s+do\b", text[i:]):
                    in_for_loop = True
                    for_block_depth = 1
            elif in_for_loop:
                m_word = re.match(r"[A-Za-z_][A-Za-z0-9_]*", text[i:])
                if m_word:
                    w = m_word.group(0)
                    if w in ("do", "then", "function") and w != "do":
                        for_block_depth += 1
                    elif w == "end":
                        for_block_depth -= 1
                        if for_block_depth <= 0:
                            in_for_loop = False
                            for_block_depth = 0

        if (
            text.startswith("hl.bind", i)
            and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_"))
            and not _inside_ranges(i, submap_ranges)
        ):
            # Ensure next non-space char is '('
            k = i + len("hl.bind")
            while k < n and text[k].isspace():
                k += 1
            if k < n and text[k] == "(":
                depth = 1
                j = k + 1
                while j < n and depth > 0:
                    if text[j] in ('"', "'"):
                        j = _skip_lua_string(text, j)
                        continue
                    if text.startswith("--", j):
                        j = _skip_lua_comment(text, j)
                        continue
                    if text[j] == "(":
                        depth += 1
                    elif text[j] == ")":
                        depth -= 1
                    j += 1

                if depth == 0:
                    inner = text[k + 1 : j - 1]
                    args = _split_top_level_args(inner)
                    if len(args) >= 2:
                        arg1_s, arg1_e, arg1 = args[0]
                        arg2_s, arg2_e, arg2 = args[1]
                        arg3_s, arg3_e, arg3 = args[2] if len(args) >= 3 else (len(inner), len(inner), "")

                        line_start = _find_line_number(text, i)
                        line_end = _find_line_number(text, j - 1)
                        section = line_sections[min(line_start - 1, len(line_sections) - 1)] if line_sections else ""

                        mods, key_token, expr_is_group = _eval_key_expr(arg1, _eval_main_mod)
                        is_group = in_for_loop or expr_is_group
                        opts = _parse_options_table(arg3)
                        action_type, command_str, command_editable = _parse_action(arg2, key_token)

                        desc = opts["desc"]
                        if not desc:
                            desc = FALLBACK_DESCRIPTIONS.get(key_token, "")
                        if not desc:
                            desc = command_str if command_str else "Custom shortcut"

                        display_combo, key_tokens = _format_display_combo(mods, key_token)
                        is_mouse = key_token.startswith("mouse") or opts["mouse"]
                        category = _infer_category(section, key_token, action_type, arg2, desc)
                        is_custom = "custom shortcuts" in section.lower()

                        search_blob = f"{display_combo} {' '.join(mods)} {key_token} {desc} {command_str} {category}"
                        if is_group:
                            search_blob += " " + " ".join(f"workspace {n}" for n in range(1, 11))

                        results.append(
                            {
                                "id": f"bind_{line_start}_{line_end}_{len(results)}",
                                "lineStart": line_start,
                                "lineEnd": line_end,
                                "spanStart": i,
                                "spanEnd": j,
                                "innerStart": k + 1,
                                "arg1Span": [k + 1 + arg1_s, k + 1 + arg1_e],
                                "arg2Span": [k + 1 + arg2_s, k + 1 + arg2_e],
                                "arg3Span": [k + 1 + arg3_s, k + 1 + arg3_e] if len(args) >= 3 else None,
                                "rawKeyExpr": arg1.strip(),
                                "mods": mods,
                                "key": key_token,
                                "displayCombo": display_combo,
                                "keyTokens": key_tokens,
                                "description": desc,
                                "actionType": action_type,
                                "command": command_str,
                                "commandEditable": command_editable,
                                "category": category,
                                "isMouse": is_mouse,
                                "isGroup": is_group,
                                "isCustom": is_custom,
                                "keyEditable": not is_group and not is_mouse,
                                "options": {
                                    "locked": opts["locked"],
                                    "repeating": opts["repeating"],
                                    "release": opts["release"],
                                    "mouse": opts["mouse"],
                                },
                                "searchText": search_blob.lower(),
                            }
                        )
                    i = j
                    continue

        i += 1

    return results


def build_lua_key_expr(mods: list[str], key: str, uses_main_mod: bool = True) -> str:
    """Build a Lua key expression like `mainMod .. " + SHIFT + K"` or `"ALT + Tab"`."""
    clean_mods = []
    for m in mods:
        norm = MOD_ALIASES.get(m.strip().upper())
        if norm and norm not in clean_mods:
            clean_mods.append(norm)
    clean_mods = [m for m in MOD_ORDER if m in clean_mods]

    clean_key = key.strip()
    if not clean_key:
        raise ValueError("Shortcut key cannot be empty")

    has_super = "SUPER" in clean_mods
    other_mods = [m for m in clean_mods if m != "SUPER"]

    if has_super and uses_main_mod:
        suffix_parts = other_mods + [clean_key]
        return 'mainMod .. " + ' + lua_escape(" + ".join(suffix_parts)) + '"'

    all_parts = clean_mods + [clean_key]
    return '"' + lua_escape(" + ".join(all_parts)) + '"'


def validate_lua_syntax(content: str) -> tuple[bool, str]:
    """Validate Lua syntax using `luac -p` if available."""
    luac = shutil.which("luac")
    if not luac:
        return True, ""
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8") as tmp:
        tmp.write(content)
        tmp_path = tmp.name
    try:
        proc = subprocess.run([luac, "-p", tmp_path], capture_output=True, text=True, timeout=5)
        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout or "Lua syntax error").strip()
            return False, err
        return True, ""
    finally:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass


def write_validated_keybinds(path: Path, new_content: str, reload_hypr: bool = True) -> dict[str, Any]:
    """Validate Lua syntax, create backup, write atomically, and optionally reload Hyprland."""
    ok, err = validate_lua_syntax(new_content)
    if not ok:
        return {"ok": False, "error": f"Lua syntax check failed: {err}"}

    path.parent.mkdir(parents=True, exist_ok=True)
    orig_bak = path.with_name(path.name + ".orig-bak")
    last_bak = path.with_name(path.name + ".bak")

    if path.is_file():
        if not orig_bak.is_file():
            shutil.copy2(path, orig_bak)
        shutil.copy2(path, last_bak)

    with tempfile.NamedTemporaryFile("w", dir=str(path.parent), prefix=".keybinds-", suffix=".tmp", delete=False, encoding="utf-8") as tmp:
        tmp.write(new_content)
        tmp_path = Path(tmp.name)

    try:
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, path)
    except Exception as exc:
        if tmp_path.exists():
            tmp_path.unlink(missing_ok=True)
        return {"ok": False, "error": str(exc)}

    reloaded = False
    reload_msg = ""
    if reload_hypr and shutil.which("hyprctl"):
        try:
            proc = subprocess.run(["hyprctl", "reload"], capture_output=True, text=True, timeout=5)
            reloaded = proc.returncode == 0
            if not reloaded:
                reload_msg = (proc.stderr or proc.stdout or "").strip()
        except Exception as exc:
            reload_msg = str(exc)

    return {
        "ok": True,
        "reloaded": reloaded,
        "reloadMessage": reload_msg,
    }


def _find_bind_by_lines(bindings: list[dict[str, Any]], line_start: int, line_end: int) -> dict[str, Any] | None:
    for b in bindings:
        if b["lineStart"] == line_start and b["lineEnd"] == line_end:
            return b
    return None


def cmd_list(path: Path) -> dict[str, Any]:
    if not path.is_file():
        return {
            "ok": False,
            "error": f"Keybinds file not found: {path}",
            "path": str(path),
            "shortcuts": [],
            "categories": [],
        }

    text = path.read_text(encoding="utf-8", errors="replace")
    bindings = parse_keybinds(text)
    public = []
    cat_counts: dict[str, int] = {}
    for b in bindings:
        cat_counts[b["category"]] = cat_counts.get(b["category"], 0) + 1
        public.append(
            {
                "id": b["id"],
                "lineStart": b["lineStart"],
                "lineEnd": b["lineEnd"],
                "mods": b["mods"],
                "key": b["key"],
                "displayCombo": b["displayCombo"],
                "keyTokens": b["keyTokens"],
                "description": b["description"],
                "actionType": b["actionType"],
                "command": b["command"],
                "commandEditable": b["commandEditable"],
                "category": b["category"],
                "isMouse": b["isMouse"],
                "isGroup": b["isGroup"],
                "isCustom": b["isCustom"],
                "keyEditable": b["keyEditable"],
                "options": b["options"],
                "searchText": b["searchText"],
            }
        )

    ordered_cats = ["Shell & AI", "Apps", "Windows", "Workspaces", "Capture & Media", "System", "Mouse", "Custom"]
    categories = [{"id": "All", "label": "All", "count": len(public)}]
    for c in ordered_cats:
        if cat_counts.get(c, 0) > 0:
            categories.append({"id": c, "label": c, "count": cat_counts[c]})

    return {
        "ok": True,
        "path": str(path),
        "hasBackup": path.with_name(path.name + ".bak").is_file(),
        "hasOriginal": path.with_name(path.name + ".orig-bak").is_file() or REPO_KEYBINDS_FALLBACK.is_file(),
        "shortcuts": public,
        "categories": categories,
    }


def _update_arg3_desc(arg3_text: str, new_desc: str) -> str:
    escaped = lua_escape(new_desc)
    if re.search(r'\bdesc\s*=\s*"(?:[^"\\]|\\.)*"', arg3_text):
        return re.sub(r'(\bdesc\s*=\s*)"(?:[^"\\]|\\.)*"', lambda m: f'{m.group(1)}"{escaped}"', arg3_text, count=1)
    if re.search(r"\bdesc\s*=\s*'(?:[^'\\]|\\.)*'", arg3_text):
        return re.sub(r"(\bdesc\s*=\s*)'(?:[^'\\]|\\.)*'", lambda m: f'{m.group(1)}"{escaped}"', arg3_text, count=1)

    m_brace = re.search(r"\{(.*)\}", arg3_text, re.DOTALL)
    if m_brace:
        inside = m_brace.group(1).strip()
        if inside:
            new_inside = f'{inside}, desc = "{escaped}"'
        else:
            new_inside = f'desc = "{escaped}"'
        return arg3_text[: m_brace.start()] + "{ " + new_inside + " }" + arg3_text[m_brace.end() :]

    return f' {{ desc = "{escaped}" }}'


def cmd_edit(
    path: Path,
    line_start: int,
    line_end: int,
    mods_csv: str,
    key: str,
    desc: str | None,
    command: str | None,
    reload_hypr: bool,
) -> dict[str, Any]:
    if not path.is_file():
        return {"ok": False, "error": f"Keybinds file not found: {path}"}

    text = path.read_text(encoding="utf-8", errors="replace")
    bindings = parse_keybinds(text)
    target = _find_bind_by_lines(bindings, line_start, line_end)
    if not target:
        return {"ok": False, "error": f"Could not locate shortcut at lines {line_start}-{line_end}. Please refresh."}

    mods = [m.strip() for m in mods_csv.split(",") if m.strip()]
    replacements: list[tuple[int, int, str]] = []

    if target["keyEditable"]:
        uses_main_mod = "mainMod" in target["rawKeyExpr"] or "SUPER" in [m.upper() for m in mods]
        new_key_expr = build_lua_key_expr(mods, key, uses_main_mod=uses_main_mod)
        a1_s, a1_e = target["arg1Span"]
        orig_a1 = text[a1_s:a1_e]
        lead_ws = orig_a1[: len(orig_a1) - len(orig_a1.lstrip())]
        trail_ws = orig_a1[len(orig_a1.rstrip()) :]
        replacements.append((a1_s, a1_e, lead_ws + new_key_expr + trail_ws))

    if command is not None and target["commandEditable"] and command.strip() != "":
        a2_s, a2_e = target["arg2Span"]
        orig_a2 = text[a2_s:a2_e]
        lead_ws = orig_a2[: len(orig_a2) - len(orig_a2.lstrip())]
        trail_ws = orig_a2[len(orig_a2.rstrip()) :]
        new_cmd_expr = f'hl.dsp.exec_cmd("{lua_escape(command.strip())}")'
        replacements.append((a2_s, a2_e, lead_ws + new_cmd_expr + trail_ws))

    if desc is not None and desc.strip() != "" and not target["isGroup"]:
        if target["arg3Span"] is not None:
            a3_s, a3_e = target["arg3Span"]
            orig_a3 = text[a3_s:a3_e]
            replacements.append((a3_s, a3_e, _update_arg3_desc(orig_a3, desc.strip())))
        else:
            # Insert 3rd argument before closing parenthesis
            close_pos = target["spanEnd"] - 1
            replacements.append((close_pos, close_pos, f', {{ desc = "{lua_escape(desc.strip())}" }}'))

    # Apply replacements in reverse offset order
    new_text = text
    for s, e, rep in sorted(replacements, key=lambda x: x[0], reverse=True):
        new_text = new_text[:s] + rep + new_text[e:]

    res = write_validated_keybinds(path, new_text, reload_hypr=reload_hypr)
    if not res["ok"]:
        return res
    res["message"] = "Shortcut updated"
    return res


def cmd_add(
    path: Path,
    mods_csv: str,
    key: str,
    desc: str,
    command: str,
    reload_hypr: bool,
) -> dict[str, Any]:
    if not path.is_file():
        return {"ok": False, "error": f"Keybinds file not found: {path}"}
    if not key.strip():
        return {"ok": False, "error": "Please choose a shortcut key."}
    if not command.strip():
        return {"ok": False, "error": "Please enter a command or action to run."}

    text = path.read_text(encoding="utf-8", errors="replace")
    mods = [m.strip() for m in mods_csv.split(",") if m.strip()]
    key_expr = build_lua_key_expr(mods, key, uses_main_mod=True)
    clean_desc = desc.strip() or command.strip()
    new_line = (
        f'hl.bind({key_expr}, hl.dsp.exec_cmd("{lua_escape(command.strip())}"), '
        f'{{ desc = "{lua_escape(clean_desc)}" }})'
    )

    header = "-- Custom Shortcuts (Managed by Sidr Settings)"
    if header in text:
        new_text = text.rstrip("\n") + "\n" + new_line + "\n"
    else:
        new_text = text.rstrip("\n") + "\n\n" + header + "\n" + new_line + "\n"

    res = write_validated_keybinds(path, new_text, reload_hypr=reload_hypr)
    if not res["ok"]:
        return res
    res["message"] = "Shortcut added"
    return res


def cmd_delete(path: Path, line_start: int, line_end: int, reload_hypr: bool) -> dict[str, Any]:
    if not path.is_file():
        return {"ok": False, "error": f"Keybinds file not found: {path}"}

    text = path.read_text(encoding="utf-8", errors="replace")
    bindings = parse_keybinds(text)
    target = _find_bind_by_lines(bindings, line_start, line_end)
    if not target:
        return {"ok": False, "error": f"Could not locate shortcut at lines {line_start}-{line_end}. Please refresh."}

    lines = text.splitlines(keepends=True)
    del lines[line_start - 1 : line_end]
    new_text = "".join(lines)
    # Collapse accidental triple blank lines left behind
    new_text = re.sub(r"\n{3,}", "\n\n", new_text)

    res = write_validated_keybinds(path, new_text, reload_hypr=reload_hypr)
    if not res["ok"]:
        return res
    res["message"] = "Shortcut deleted"
    return res


def cmd_undo(path: Path, reload_hypr: bool) -> dict[str, Any]:
    bak = path.with_name(path.name + ".bak")
    if not bak.is_file():
        return {"ok": False, "error": "No previous backup available to undo."}
    content = bak.read_text(encoding="utf-8", errors="replace")
    res = write_validated_keybinds(path, content, reload_hypr=reload_hypr)
    if not res["ok"]:
        return res
    res["message"] = "Reverted to previous shortcut configuration"
    return res


def cmd_restore_defaults(path: Path, reload_hypr: bool) -> dict[str, Any]:
    orig_bak = path.with_name(path.name + ".orig-bak")
    source = orig_bak if orig_bak.is_file() else REPO_KEYBINDS_FALLBACK
    if not source.is_file():
        return {"ok": False, "error": "No default shortcut backup found."}
    content = source.read_text(encoding="utf-8", errors="replace")
    res = write_validated_keybinds(path, content, reload_hypr=reload_hypr)
    if not res["ok"]:
        return res
    res["message"] = "Restored default shortcuts"
    return res


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sidr Hyprland Shortcuts Manager")
    parser.add_argument("--file", type=Path, default=DEFAULT_KEYBINDS_PATH, help="Path to keybinds.lua")
    parser.add_argument("--no-reload", action="store_true", help="Skip calling hyprctl reload")

    sub = parser.add_subparsers(dest="action", required=True)

    sub.add_parser("list", help="List all parsed shortcuts as JSON")

    p_edit = sub.add_parser("edit", help="Edit an existing shortcut")
    p_edit.add_argument("--line-start", type=int, required=True)
    p_edit.add_argument("--line-end", type=int, required=True)
    p_edit.add_argument("--mods", default="", help="Comma-separated modifiers, e.g. SUPER,SHIFT")
    p_edit.add_argument("--key", required=True, help="Key symbol, e.g. Space, Q, Print")
    p_edit.add_argument("--desc", default=None, help="Updated description")
    p_edit.add_argument("--cmd", default=None, help="Updated shell command (if editable)")

    p_add = sub.add_parser("add", help="Add a new custom shortcut")
    p_add.add_argument("--mods", default="", help="Comma-separated modifiers")
    p_add.add_argument("--key", required=True, help="Key symbol")
    p_add.add_argument("--desc", default="", help="Friendly shortcut description")
    p_add.add_argument("--cmd", required=True, help="Shell command to run")

    p_del = sub.add_parser("delete", help="Delete an existing shortcut")
    p_del.add_argument("--line-start", type=int, required=True)
    p_del.add_argument("--line-end", type=int, required=True)

    sub.add_parser("undo", help="Undo last shortcut change from .bak")
    sub.add_parser("restore-defaults", help="Restore original default shortcuts")

    args = parser.parse_args(argv)
    reload_hypr = not args.no_reload

    try:
        if args.action == "list":
            out = cmd_list(args.file)
        elif args.action == "edit":
            out = cmd_edit(
                args.file,
                args.line_start,
                args.line_end,
                args.mods,
                args.key,
                args.desc,
                args.cmd,
                reload_hypr,
            )
        elif args.action == "add":
            out = cmd_add(
                args.file,
                args.mods,
                args.key,
                args.desc,
                args.cmd,
                reload_hypr,
            )
        elif args.action == "delete":
            out = cmd_delete(args.file, args.line_start, args.line_end, reload_hypr)
        elif args.action == "undo":
            out = cmd_undo(args.file, reload_hypr)
        elif args.action == "restore-defaults":
            out = cmd_restore_defaults(args.file, reload_hypr)
        else:
            out = {"ok": False, "error": f"Unknown action: {args.action}"}
    except Exception as exc:
        out = {"ok": False, "error": str(exc)}

    print(json.dumps(out))
    return 0 if out.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
