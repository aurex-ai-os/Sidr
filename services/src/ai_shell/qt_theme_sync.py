"""Opt-in Qt6ct palette integration that preserves the user's existing config."""

from __future__ import annotations

import argparse
import json
import os
import re
import stat
import subprocess
import sys
from pathlib import Path
from typing import Any

_HEX = re.compile(r"^#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?$")
_TOKENS = (
    "background",
    "surface",
    "surfaceElevated",
    "textPrimary",
    "textSecondary",
    "accent",
    "accentHover",
    "accentForeground",
    "border",
    "selection",
    "hover",
)


def _argb(value: str) -> str:
    if not isinstance(value, str) or not _HEX.fullmatch(value):
        raise ValueError(f"Invalid Qt palette color: {value!r}")
    value = value[1:]
    if len(value) == 6:
        return "#ff" + value.lower()
    red, green, blue, alpha = value[:2], value[2:4], value[4:6], value[6:8]
    return f"#{alpha}{red}{green}{blue}".lower()


def _write_atomic(path: Path, contents: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(contents, encoding="utf-8")
    try:
        mode = stat.S_IMODE(path.stat().st_mode)
    except FileNotFoundError:
        mode = 0o600
    os.chmod(temporary, mode)
    temporary.replace(path)


def _replace_appearance_keys(text: str, values: dict[str, str | None]) -> str:
    """Update selected Appearance keys while preserving unrelated INI text."""
    lines = text.splitlines()
    section_start = next(
        (index for index, line in enumerate(lines) if line.strip().lower() == "[appearance]"),
        None,
    )
    if section_start is None:
        if lines and lines[-1].strip():
            lines.append("")
        lines.append("[Appearance]")
        section_start = len(lines) - 1

    section_end = next(
        (
            index
            for index in range(section_start + 1, len(lines))
            if lines[index].lstrip().startswith("[")
        ),
        len(lines),
    )
    for key, value in values.items():
        matching = [
            index
            for index in range(section_start + 1, section_end)
            if lines[index].split("=", 1)[0].strip().lower() == key.lower()
        ]
        if value is None:
            for index in reversed(matching):
                del lines[index]
            section_end -= len(matching)
        elif matching:
            lines[matching[0]] = f"{key}={value}"
            for index in reversed(matching[1:]):
                del lines[index]
                section_end -= 1
        else:
            lines.insert(section_end, f"{key}={value}")
            section_end += 1
    return "\n".join(lines) + "\n"


def _read_appearance_value(text: str, key: str) -> str | None:
    active = False
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            active = stripped[1:-1].strip().lower() == "appearance"
        elif active and "=" in line:
            current, value = line.split("=", 1)
            if current.strip().lower() == key.lower():
                return value.strip()
    return None


def _qt6ct_palette(palette: dict[str, Any]) -> str:
    colors = {key: _argb(palette[key]) for key in _TOKENS}
    values = [
        colors["textPrimary"],       # WindowText
        colors["surfaceElevated"],   # Button
        colors["surfaceElevated"],   # Light
        colors["hover"],             # Midlight
        colors["border"],            # Dark
        colors["border"],            # Mid
        colors["textPrimary"],       # Text
        colors["textPrimary"],       # BrightText
        colors["textPrimary"],       # ButtonText
        colors["background"],        # Base
        colors["surface"],           # Window
        colors["border"],            # Shadow
        colors["accent"],            # Highlight
        colors["accentForeground"],  # HighlightedText
        colors["accent"],            # Link
        colors["accentHover"],       # LinkVisited
        colors["surface"],           # AlternateBase
        colors["surfaceElevated"],   # ToolTipBase
        colors["textPrimary"],       # ToolTipText
        colors["textSecondary"],     # PlaceholderText
        colors["accent"],            # Accent
    ]
    disabled = values.copy()
    for index in (0, 6, 7, 8, 13, 18, 19):
        disabled[index] = colors["textSecondary"]
    joined = ", ".join(values)
    return (
        "[ColorScheme]\n"
        + f"active_colors={joined}\n"
        + f"inactive_colors={joined}\n"
        + f"disabled_colors={', '.join(disabled)}\n"
    )


def sync_qt6ct(
    enable: bool,
    palette: dict[str, Any] | None = None,
    *,
    config_path: Path | None = None,
    data_dir: Path | None = None,
) -> str:
    """Apply a generated Qt6ct palette or safely restore the previous selection.

    The function only manages the color scheme path and custom_palette keys. It
    keeps all other qt6ct settings intact and restores the original keys only
    while qt6ct still points at Sidr's generated scheme.
    """
    home = Path.home()
    config_path = config_path or home / ".config/qt6ct/qt6ct.conf"
    data_dir = data_dir or home / ".config/ai-native-shell/qt6ct"
    scheme_path = data_dir / "sidr.conf"
    backup_path = data_dir / "original.json"
    if enable:
        if not isinstance(palette, dict):
            raise ValueError("A semantic palette is required to enable Qt sync")
        missing = [key for key in _TOKENS if key not in palette]
        if missing:
            raise ValueError("Missing semantic palette values: " + ", ".join(missing))
        if not config_path.is_file():
            return "qt6ct config not found; GTK scheme synced, Qt6ct was left unchanged"
        text = config_path.read_text(encoding="utf-8")
        current_path = _read_appearance_value(text, "color_scheme_path")
        if backup_path.is_file() and current_path != str(scheme_path):
            return "qt6ct was changed separately; left the user's current scheme intact"
        if not backup_path.is_file():
            custom_palette = _read_appearance_value(text, "custom_palette")
            original = {"color_scheme_path": current_path, "custom_palette": custom_palette}
            _write_atomic(backup_path, json.dumps(original, indent=2) + "\n")
        _write_atomic(scheme_path, _qt6ct_palette(palette))
        updated = _replace_appearance_keys(
            text,
            {"color_scheme_path": str(scheme_path), "custom_palette": "true"},
        )
        _write_atomic(config_path, updated)
        return "Qt6ct palette synced; new Qt applications will use it"

    if not backup_path.is_file():
        return "Qt6ct sync is already inactive"
    original = json.loads(backup_path.read_text(encoding="utf-8"))
    if not config_path.is_file():
        backup_path.unlink(missing_ok=True)
        scheme_path.unlink(missing_ok=True)
        return "qt6ct config is absent; removed Sidr's saved integration state"
    text = config_path.read_text(encoding="utf-8")
    if _read_appearance_value(text, "color_scheme_path") != str(scheme_path):
        backup_path.unlink(missing_ok=True)
        scheme_path.unlink(missing_ok=True)
        return "qt6ct was changed separately; left the user's current scheme intact"
    updated = _replace_appearance_keys(
        text,
        {
            "color_scheme_path": original.get("color_scheme_path"),
            "custom_palette": original.get("custom_palette"),
        },
    )
    _write_atomic(config_path, updated)
    backup_path.unlink(missing_ok=True)
    scheme_path.unlink(missing_ok=True)
    return "Restored the previous qt6ct color scheme"


def sync_gtk_scheme(mode: str, *, state_path: Path | None = None) -> str:
    """Opt into GNOME's GTK color-scheme key and restore it safely on opt-out."""
    if mode not in {"dark", "light", "disable"}:
        raise ValueError("GTK scheme mode must be dark, light, or disable")
    state_path = state_path or Path.home() / ".config/ai-native-shell/gtk-theme/original.json"
    schema = "org.gnome.desktop.interface"
    key = "color-scheme"
    try:
        schemas = subprocess.run(
            ["gsettings", "list-schemas"], capture_output=True, text=True, check=True
        ).stdout.splitlines()
    except (FileNotFoundError, subprocess.CalledProcessError):
        return "gsettings unavailable; GTK scheme was left unchanged"
    if schema not in schemas:
        if mode == "disable":
            state_path.unlink(missing_ok=True)
        return "GNOME GTK color-scheme schema unavailable"

    def get_value() -> str:
        return subprocess.run(
            ["gsettings", "get", schema, key], capture_output=True, text=True, check=True
        ).stdout.strip().strip("'\"")

    def set_value(value: str) -> None:
        subprocess.run(
            ["gsettings", "set", schema, key, value],
            capture_output=True,
            text=True,
            check=True,
        )

    try:
        current = get_value()
    except (FileNotFoundError, subprocess.CalledProcessError) as exc:
        return f"Could not read GTK color scheme: {exc}"

    if mode == "disable":
        if not state_path.is_file():
            return "GTK scheme sync is already inactive"
        saved = json.loads(state_path.read_text(encoding="utf-8"))
        if current == saved.get("sidr_value"):
            set_value(str(saved["original_value"]))
            state_path.unlink(missing_ok=True)
            return "Restored the previous GTK color scheme"
        state_path.unlink(missing_ok=True)
        return "GTK scheme changed separately; left the user's current setting intact"

    sidr_value = "prefer-dark" if mode == "dark" else "prefer-light"
    if state_path.is_file():
        saved = json.loads(state_path.read_text(encoding="utf-8"))
        if current != saved.get("sidr_value"):
            return "GTK scheme changed separately; left the user's current setting intact"
        original_value = str(saved["original_value"])
    else:
        original_value = current
        state_path.parent.mkdir(parents=True, exist_ok=True)
        _write_atomic(
            state_path,
            json.dumps(
                {"original_value": original_value, "sidr_value": sidr_value}, indent=2
            )
            + "\n",
        )
    try:
        set_value(sidr_value)
    except (FileNotFoundError, subprocess.CalledProcessError) as exc:
        return f"Could not update GTK color scheme: {exc}"
    # Keep the latest value so opt-out only restores if Sidr still owns the setting.
    _write_atomic(
        state_path,
        json.dumps(
            {"original_value": original_value, "sidr_value": sidr_value}, indent=2
        )
        + "\n",
    )
    return "GTK color scheme synced"


def _upsert_ini_key(ini_path: Path, section: str, key: str, value: str) -> None:
    """Safely update a single INI key while keeping surrounding sections intact."""
    ini_path.parent.mkdir(parents=True, exist_ok=True)
    existing = ini_path.read_text(encoding="utf-8") if ini_path.is_file() else ""
    lines = existing.splitlines()
    target_hdr = f"[{section}]"
    in_section = False
    section_found = False
    key_written = False
    out: list[str] = []
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if in_section and not key_written:
                out.append(f"{key}={value}")
                key_written = True
            in_section = stripped == target_hdr
            if in_section:
                section_found = True
            out.append(line)
            continue
        if in_section and "=" in line and line.split("=", 1)[0].strip() == key:
            if not key_written:
                out.append(f"{key}={value}")
                key_written = True
            continue
        out.append(line)
    if not section_found:
        if out and out[-1].strip():
            out.append("")
        out.append(target_hdr)
        out.append(f"{key}={value}")
    elif in_section and not key_written:
        out.append(f"{key}={value}")
    _write_atomic(ini_path, "\n".join(out).rstrip() + "\n")


def sync_icon_theme(
    icon_theme: str,
    *,
    gtk3_ini: Path | None = None,
    gtk4_ini: Path | None = None,
    qt6ct_conf: Path | None = None,
) -> str:
    """Apply a desktop icon theme to GTK 3/4, gsettings, and existing qt6ct config."""
    cleaned = icon_theme.strip()
    if not cleaned:
        return "Icon theme left at desktop default"
    if "\n" in cleaned or "\x00" in cleaned:
        raise ValueError("Invalid icon theme name")
    cfg_root = Path.home() / ".config"
    _upsert_ini_key(
        gtk3_ini or (cfg_root / "gtk-3.0" / "settings.ini"),
        "Settings",
        "gtk-icon-theme-name",
        cleaned,
    )
    _upsert_ini_key(
        gtk4_ini or (cfg_root / "gtk-4.0" / "settings.ini"),
        "Settings",
        "gtk-icon-theme-name",
        cleaned,
    )
    qt_path = qt6ct_conf or (cfg_root / "qt6ct" / "qt6ct.conf")
    if qt_path.is_file():
        _upsert_ini_key(qt_path, "Appearance", "icon_theme", cleaned)
    try:
        schemas = subprocess.run(
            ["gsettings", "list-schemas"], capture_output=True, text=True, check=False
        ).stdout.splitlines()
        if "org.gnome.desktop.interface" in schemas:
            subprocess.run(
                ["gsettings", "set", "org.gnome.desktop.interface", "icon-theme", cleaned],
                capture_output=True,
                text=True,
                check=False,
            )
    except OSError:
        pass
    return f"Desktop icon theme set to {cleaned}"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--enable", action="store_true")
    mode.add_argument("--disable", action="store_true")
    parser.add_argument("--palette-json")
    parser.add_argument("--gtk-scheme", choices=("dark", "light", "disable"))
    parser.add_argument("--icon-theme")
    args = parser.parse_args(argv)
    try:
        if args.icon_theme is not None:
            print(sync_icon_theme(args.icon_theme))
        elif args.gtk_scheme:
            print(sync_gtk_scheme(args.gtk_scheme))
        elif args.enable or args.disable:
            palette = json.loads(args.palette_json) if args.palette_json else None
            print(sync_qt6ct(args.enable, palette))
        else:
            parser.error("choose --enable, --disable, --gtk-scheme, or --icon-theme")
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"Qt6ct theme sync failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
