"""Smoke and JSON bridge tests for ai-native-shell config schema validation."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from ai_shell.config import (
    ActionTier,
    ConfigValidationError,
    ShellConfig,
    load_config,
    save_config,
    save_default_config,
)


def test_default_config_validates(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HOME", str(tmp_path))
    cfg = load_config()
    assert cfg.schema_version == 1
    assert cfg.ai_enabled is False
    assert cfg.theme.preset == "mokka"
    assert cfg.theme.accent_color == "#cba6f7"
    assert cfg.panel.height == 38
    assert cfg.panel.bar_style == "minimal-pills"
    assert cfg.panel.workspace_count == 10
    assert cfg.panel.show_desktop_widgets is True
    assert cfg.panel.dock_auto_hide is True
    assert cfg.panel.pinned_apps == ["kitty", "zen", "org.kde.dolphin", "btop"]
    assert cfg.safety.local_only is True
    assert cfg.safety.max_autonomous_tier == ActionTier.REVERSIBLE
    assert cfg.safety.require_confirmation_from_tier == ActionTier.IMPACTFUL


def test_save_and_load_json_config(tmp_path: Path) -> None:
    cfg_file = tmp_path / "ai-native-shell" / "config.json"
    written = save_default_config(cfg_file)
    assert written == cfg_file
    assert cfg_file.exists()

    parsed = json.loads(cfg_file.read_text(encoding="utf-8"))
    assert parsed["schema_version"] == 1
    assert parsed["ai_enabled"] is False
    assert parsed["theme"]["reduced_motion"] is False

    loaded = load_config(cfg_file)
    assert loaded.to_dict() == parsed


def test_save_default_config_preserves_existing_when_no_overwrite(tmp_path: Path) -> None:
    cfg_file = tmp_path / "config.json"
    cfg_file.write_text('{"schema_version": 1, "ai_enabled": true}\n', encoding="utf-8")

    save_default_config(cfg_file, overwrite=False)
    loaded = load_config(cfg_file)
    assert loaded.ai_enabled is True


def test_malformed_json_raises_strict_and_falls_back_when_enabled(tmp_path: Path) -> None:
    cfg_file = tmp_path / "broken.json"
    cfg_file.write_text("{not valid json", encoding="utf-8")

    with pytest.raises(ConfigValidationError, match="Failed to parse config"):
        load_config(cfg_file)

    fallback = load_config(cfg_file, fallback_on_error=True)
    assert fallback == ShellConfig()


def test_invalid_schema_falls_back_safely(tmp_path: Path) -> None:
    cfg_file = tmp_path / "bad_schema.json"
    cfg_file.write_text('{"schema_version": 99}', encoding="utf-8")

    with pytest.raises(ConfigValidationError, match="Unsupported schema_version"):
        load_config(cfg_file)

    fallback = load_config(cfg_file, fallback_on_error=True)
    assert fallback.schema_version == 1


def test_load_valid_toml(tmp_path: Path) -> None:
    cfg_file = tmp_path / "shell.toml"
    cfg_file.write_text(
        """
schema_version = 1
ai_enabled = false

[theme]
reduced_motion = true
accent_color = "#b4befe"

[panel]
height = 40
workspace_count = 8

[safety]
local_only = true
max_autonomous_tier = 1
require_confirmation_from_tier = 2
audit_log_enabled = true
""".strip(),
        encoding="utf-8",
    )

    cfg = load_config(cfg_file)
    assert cfg.theme.reduced_motion is True
    assert cfg.theme.accent_color == "#b4befe"
    assert cfg.panel.height == 40
    assert cfg.panel.workspace_count == 8


def test_rejects_unknown_keys() -> None:
    with pytest.raises(ConfigValidationError, match="Unknown top-level"):
        ShellConfig.from_dict({"unexpected": {}})


def test_rejects_invalid_hex_color() -> None:
    with pytest.raises(ConfigValidationError, match="accent_color"):
        ShellConfig.from_dict({"theme": {"accent_color": "mauve"}})


def test_theme_appearance_preferences_round_trip() -> None:
    cfg = ShellConfig.from_dict(
        {
            "theme": {
                "preset": "ocean-blue",
                "appearance_mode": "light",
                "accent_color": "#3478F6",
                "palette_overrides": {"surface": "#FFFFFF", "textPrimary": "#16263A"},
                "wallpaper_sync": True,
                "sync_gtk_qt": True,
                "sync_hyprland_border": False,
                "user_presets": [
                    {
                        "name": "My Ocean",
                        "preset": "ocean-blue",
                        "appearance_mode": "dark",
                        "accent_color": "#12ABEF",
                        "palette_overrides": {"accent": "#12ABEF"},
                    }
                ],
            }
        }
    )

    theme = ShellConfig.from_dict(cfg.to_dict()).theme
    assert theme.preset == "ocean-blue"
    assert theme.appearance_mode == "light"
    assert theme.palette_overrides["surface"] == "#FFFFFF"
    assert theme.wallpaper_sync is True
    assert theme.sync_gtk_qt is True
    assert theme.user_presets[0]["name"] == "My Ocean"


def test_theme_appearance_preferences_survive_file_persistence(tmp_path: Path) -> None:
    path = tmp_path / "config.json"
    cfg = ShellConfig.from_dict(
        {
            "theme": {
                "preset": "lavender-light",
                "appearance_mode": "dark",
                "accent_color": "#BE78E8",
                "palette_overrides": {"surface": "#171321"},
                "wallpaper_sync": True,
                "sync_gtk_qt": True,
                "sync_hyprland_border": True,
                "user_presets": [
                    {
                        "name": "My Lavender",
                        "preset": "lavender-light",
                        "appearance_mode": "light",
                        "accent_color": "#BE78E8",
                        "palette_overrides": {"accent": "#BE78E8"},
                    }
                ],
            }
        }
    )

    save_config(cfg, path)
    restored = load_config(path)

    assert restored.theme.preset == "lavender-light"
    assert restored.theme.appearance_mode == "dark"
    assert restored.theme.accent_color == "#BE78E8"
    assert restored.theme.palette_overrides == {"surface": "#171321"}
    assert restored.theme.wallpaper_sync is True
    assert restored.theme.sync_gtk_qt is True
    assert restored.theme.sync_hyprland_border is True
    assert restored.theme.user_presets[0]["name"] == "My Lavender"


@pytest.mark.parametrize(
    ("field", "value", "message"),
    [
        ("appearance_mode", "sepia", "appearance_mode"),
        ("palette_overrides", {"unknown": "#FFFFFF"}, "Unknown theme palette token"),
        ("palette_overrides", {"accent": "blue"}, "palette_overrides.accent"),
        ("wallpaper_sync", "yes", "sync preferences"),
        ("user_presets", [{"name": "", "preset": "midnight", "accent_color": "#123456"}], "name"),
    ],
)
def test_rejects_invalid_theme_appearance_fields(
    field: str, value: object, message: str
) -> None:
    with pytest.raises(ConfigValidationError, match=message):
        ShellConfig.from_dict({"theme": {field: value}})


def test_rejects_tier3_autonomous_execution() -> None:
    with pytest.raises(ConfigValidationError, match="Tier 3"):
        ShellConfig.from_dict(
            {
                "safety": {
                    "max_autonomous_tier": 3,
                    "require_confirmation_from_tier": 3,
                }
            }
        )


def test_rejects_invalid_panel_height() -> None:
    with pytest.raises(ConfigValidationError, match="panel.height"):
        ShellConfig.from_dict({"panel": {"height": 10}})


def test_rejects_invalid_theme_preset() -> None:
    with pytest.raises(ConfigValidationError, match="theme.preset"):
        ShellConfig.from_dict({"theme": {"preset": "unknown-theme"}})


def test_accepts_all_bar_styles_and_rejects_invalid() -> None:
    for style in ("minimal-pills", "liquid", "ricelin"):
        cfg = ShellConfig.from_dict({"panel": {"bar_style": style}})
        assert cfg.panel.bar_style == style

    with pytest.raises(ConfigValidationError, match="panel.bar_style"):
        ShellConfig.from_dict({"panel": {"bar_style": "floating-giant"}})


def test_normalizes_and_rejects_invalid_pinned_apps() -> None:
    cfg = ShellConfig.from_dict({"panel": {"pinned_apps": ["Kitty.desktop", "ZEN"]}})
    assert cfg.panel.pinned_apps == ["kitty", "zen"]

    with pytest.raises(ConfigValidationError, match="pinned_apps"):
        ShellConfig.from_dict({"panel": {"pinned_apps": [""]}})


def test_rejects_invalid_dock_auto_hide() -> None:
    cfg = ShellConfig.from_dict({"panel": {"dock_auto_hide": False}})
    assert cfg.panel.dock_auto_hide is False

    with pytest.raises(ConfigValidationError, match="dock_auto_hide"):
        ShellConfig.from_dict({"panel": {"dock_auto_hide": "yes"}})


def test_extended_settings_schema_validation() -> None:
    cfg = ShellConfig.from_dict(
        {
            "theme": {"glass_opacity": 0.72, "window_rounding": 16, "blur_size": 10},
            "panel": {
                "bar_position": "bottom",
                "show_empty_workspaces": True,
                "desktop_clock_position": "top-center",
                "dock_icon_size": 36,
                "notification_timeout_ms": 4000,
                "traffic_lights_overlay_enabled": False,
            },
        }
    )
    assert cfg.theme.glass_opacity == 0.72
    assert cfg.theme.window_rounding == 16
    assert cfg.panel.bar_position == "bottom"
    assert cfg.panel.show_empty_workspaces is True
    assert cfg.panel.desktop_clock_position == "top-center"
    assert cfg.panel.dock_icon_size == 36
    assert cfg.panel.notification_timeout_ms == 4000
    assert cfg.panel.traffic_lights_overlay_enabled is False

    with pytest.raises(ConfigValidationError, match="glass_opacity"):
        ShellConfig.from_dict({"theme": {"glass_opacity": 0.1}})

    with pytest.raises(ConfigValidationError, match="desktop_clock_position"):
        ShellConfig.from_dict({"panel": {"desktop_clock_position": "bottom-right"}})


def test_phase35_wallpaper_mode_and_widget_toggles() -> None:
    cfg = ShellConfig.from_dict({})
    assert cfg.theme.wallpaper_mode == "static"
    assert cfg.theme.live_wallpaper_path == ""
    assert cfg.panel.widget_clock_enabled is True
    assert cfg.panel.widget_media_enabled is True
    assert cfg.panel.widget_weather_enabled is True
    assert cfg.panel.widget_scratchpad_enabled is True
    assert cfg.panel.widget_rings_enabled is True

    live_cfg = ShellConfig.from_dict(
        {
            "theme": {
                "wallpaper_mode": "live",
                "live_wallpaper_path": "/home/hell/Videos/loop.mp4",
            },
            "panel": {
                "widget_clock_enabled": True,
                "widget_media_enabled": False,
                "widget_weather_enabled": True,
                "widget_scratchpad_enabled": False,
                "widget_rings_enabled": True,
            },
        }
    )
    assert live_cfg.theme.wallpaper_mode == "live"
    assert live_cfg.theme.live_wallpaper_path == "/home/hell/Videos/loop.mp4"
    assert live_cfg.panel.widget_media_enabled is False
    assert live_cfg.panel.widget_scratchpad_enabled is False

    with pytest.raises(ConfigValidationError, match="wallpaper_mode"):
        ShellConfig.from_dict({"theme": {"wallpaper_mode": "shader"}})


def test_weather_location_and_wallpaper_dirs() -> None:
    cfg = ShellConfig.from_dict({})
    assert cfg.panel.weather_location == "Udaipur"
    assert abs(cfg.panel.weather_lat - 24.5854) < 1e-4
    assert abs(cfg.panel.weather_lon - 73.7125) < 1e-4
    assert cfg.theme.wallpaper_dir == ""
    assert cfg.theme.live_wallpaper_dir == ""

    custom = ShellConfig.from_dict(
        {
            "theme": {
                "wallpaper_dir": "/home/hell/Pictures/Custom",
                "live_wallpaper_dir": "/home/hell/Videos/wallpaper",
            },
            "panel": {
                "weather_location": "Tokyo",
                "weather_lat": 35.6762,
                "weather_lon": 139.6503,
            },
        }
    )
    assert custom.theme.wallpaper_dir == "/home/hell/Pictures/Custom"
    assert custom.theme.live_wallpaper_dir == "/home/hell/Videos/wallpaper"
    assert custom.panel.weather_location == "Tokyo"
    assert custom.panel.weather_lat == 35.6762

    with pytest.raises(ConfigValidationError, match="weather_lat"):
        ShellConfig.from_dict({"panel": {"weather_lat": 120.0}})


def test_spotlight_and_potato_config() -> None:
    defaults = ShellConfig.from_dict({})
    assert defaults.theme.potato_mode is False
    assert defaults.spotlight.enabled_apps is True
    assert defaults.spotlight.clipboard_history_enabled is True
    assert ".git" in defaults.spotlight.excluded_dirs
    assert "node_modules" in defaults.spotlight.excluded_dirs

    custom = ShellConfig.from_dict(
        {
            "theme": {"potato_mode": True},
            "spotlight": {
                "enabled_files": False,
                "enabled_web": False,
                "clipboard_history_enabled": False,
                "excluded_dirs": [".git", "target", "build"],
            },
        }
    )
    assert custom.theme.potato_mode is True
    assert custom.spotlight.enabled_files is False
    assert custom.spotlight.enabled_web is False
    assert custom.spotlight.clipboard_history_enabled is False
    assert custom.spotlight.excluded_dirs == [".git", "target", "build"]


def test_panel_desktop_widget_validation_and_dedup_parity() -> None:
    cfg = ShellConfig.from_dict(
        {
            "panel": {
                "widget_clock_size": "expanded",
                "desktop_icon_size": 72,
                "desktop_grid_spacing": 32,
                "desktop_sort_by": "modified",
                "pinned_apps": ["Kitty.desktop", "kitty", "zen"],
            },
            "spotlight": {
                "excluded_dirs": [".git", "build", ".git"],
            },
        }
    )
    assert cfg.panel.widget_clock_size == "expanded"
    assert cfg.panel.desktop_icon_size == 72
    assert cfg.panel.desktop_sort_by == "modified"
    assert cfg.panel.pinned_apps == ["kitty", "zen"]
    assert cfg.spotlight.excluded_dirs == [".git", "build"]
    assert cfg.ai.keep_replies is True
    assert cfg.ai.game_mode_sidebar is False

    with pytest.raises(ConfigValidationError, match="widget_clock_size"):
        ShellConfig.from_dict({"panel": {"widget_clock_size": "giant"}})
    with pytest.raises(ConfigValidationError, match="desktop_icon_size"):
        ShellConfig.from_dict({"panel": {"desktop_icon_size": 200}})
    with pytest.raises(ConfigValidationError, match="desktop_sort_by"):
        ShellConfig.from_dict({"panel": {"desktop_sort_by": "random"}})


def test_theme_icon_theming_validation() -> None:
    cfg = ShellConfig.from_dict(
        {
            "theme": {
                "icon_preset": "cyber-cyan",
                "icon_tint_mode": "preset",
                "icon_tint_color": "#22D3EE",
                "system_icon_theme": "Tela-circle-dracula",
            }
        }
    )
    assert cfg.theme.icon_preset == "cyber-cyan"
    assert cfg.theme.icon_tint_mode == "preset"
    assert cfg.theme.icon_tint_color == "#22D3EE"
    assert cfg.theme.system_icon_theme == "Tela-circle-dracula"

    with pytest.raises(ConfigValidationError, match="icon_preset"):
        ShellConfig.from_dict({"theme": {"icon_preset": "invalid-icon-pack"}})
    with pytest.raises(ConfigValidationError, match="icon_tint_mode"):
        ShellConfig.from_dict({"theme": {"icon_tint_mode": "neon"}})
    with pytest.raises(ConfigValidationError, match="icon_tint_color"):
        ShellConfig.from_dict({"theme": {"icon_tint_color": "blue"}})


def test_mond_desktop_widgets_validation_and_round_trip() -> None:
    defaults = ShellConfig.from_dict({})
    assert defaults.panel.widget_mond_clock_enabled is False
    assert defaults.panel.widget_mond_media_enabled is False
    assert defaults.panel.widget_mond_weather_enabled is False
    assert defaults.panel.widget_mond_trash_enabled is False
    assert defaults.panel.widget_mond_clock_size == "medium"
    assert defaults.panel.mond_frameless is True
    assert defaults.panel.mond_accent_color == "#e87d1e"
    assert defaults.panel.mond_text_color == ""
    assert defaults.panel.mond_clock_stencil is True
    assert defaults.panel.mond_clock_12h is True
    assert defaults.panel.mond_clock_dashes is True
    assert defaults.panel.mond_weather_unit == "F"
    assert defaults.panel.mond_weather_city == ""
    assert defaults.panel.mond_media_show_times is True
    assert defaults.panel.mond_media_show_controls is True
    assert defaults.panel.mond_trash_label == "RECYCLE BIN"
    assert defaults.panel.mond_trash_align == "right"

    cfg = ShellConfig.from_dict(
        {
            "panel": {
                "widget_mond_clock_enabled": True,
                "widget_mond_media_enabled": True,
                "widget_mond_weather_enabled": True,
                "widget_mond_trash_enabled": True,
                "widget_mond_clock_size": "expanded",
                "widget_mond_media_size": "compact",
                "widget_mond_weather_size": "medium",
                "widget_mond_trash_size": "compact",
                "mond_frameless": False,
                "mond_accent_color": "#FFD21E",
                "mond_text_color": "#F5F5F5",
                "mond_clock_stencil": False,
                "mond_clock_12h": False,
                "mond_clock_dashes": False,
                "mond_weather_unit": "C",
                "mond_weather_city": "Madrid",
                "mond_media_show_times": False,
                "mond_media_show_controls": False,
                "mond_trash_label": "TRASH",
                "mond_trash_align": "left",
            }
        }
    )
    restored = ShellConfig.from_dict(cfg.to_dict())
    assert restored.panel.widget_mond_clock_enabled is True
    assert restored.panel.widget_mond_clock_size == "expanded"
    assert restored.panel.widget_mond_media_size == "compact"
    assert restored.panel.mond_frameless is False
    assert restored.panel.mond_accent_color == "#FFD21E"
    assert restored.panel.mond_text_color == "#F5F5F5"
    assert restored.panel.mond_clock_stencil is False
    assert restored.panel.mond_clock_12h is False
    assert restored.panel.mond_clock_dashes is False
    assert restored.panel.mond_weather_unit == "C"
    assert restored.panel.mond_weather_city == "Madrid"
    assert restored.panel.mond_media_show_times is False
    assert restored.panel.mond_media_show_controls is False
    assert restored.panel.mond_trash_label == "TRASH"
    assert restored.panel.mond_trash_align == "left"

    with pytest.raises(ConfigValidationError, match="mond_accent_color"):
        ShellConfig.from_dict({"panel": {"mond_accent_color": "orange"}})
    with pytest.raises(ConfigValidationError, match="mond_text_color"):
        ShellConfig.from_dict({"panel": {"mond_text_color": "white"}})
    with pytest.raises(ConfigValidationError, match="mond_weather_unit"):
        ShellConfig.from_dict({"panel": {"mond_weather_unit": "K"}})
    with pytest.raises(ConfigValidationError, match="mond_trash_label"):
        ShellConfig.from_dict({"panel": {"mond_trash_label": "   "}})
    with pytest.raises(ConfigValidationError, match="mond_trash_align"):
        ShellConfig.from_dict({"panel": {"mond_trash_align": "center"}})
    with pytest.raises(ConfigValidationError, match="widget_mond_clock_size"):
        ShellConfig.from_dict({"panel": {"widget_mond_clock_size": "huge"}})




