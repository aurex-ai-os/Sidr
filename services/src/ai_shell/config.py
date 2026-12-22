"""Configuration schema, JSON/TOML bridge, and validation for ai-native-shell."""

from __future__ import annotations

import json
import logging
import re
import tomllib
from dataclasses import asdict, dataclass, field
from enum import IntEnum
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

logger = logging.getLogger(__name__)

_HEX_COLOR_RE = re.compile(r"^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")
_VALID_THEME_PRESETS = frozenset(
    {
        "ocean-blue",
        "royal-purple",
        "emerald",
        "rose",
        "amber",
        "graphite",
        "arctic-white",
        "midnight",
        "sunset",
        "lavender-light",
        # Kept for configs written by older Sidr versions.
        "mokka",
        "ryoku-noir",
        "nord-slate",
    }
)
_VALID_APPEARANCE_MODES = frozenset({"auto", "light", "dark"})
_VALID_ICON_TINT_MODES = frozenset({"theme", "accent", "preset", "custom"})
_VALID_ICON_PRESETS = frozenset(
    {
        "adaptive-mono",
        "accent-glow",
        "cyber-cyan",
        "royal-violet",
        "emerald-mint",
        "sunset-coral",
        "warm-amber",
        "nordic-slate",
    }
)
_THEME_PALETTE_KEYS = frozenset(
    {
        "background",
        "surface",
        "surfaceElevated",
        "textPrimary",
        "textSecondary",
        "accent",
        "accentHover",
        "accentForeground",
        "border",
        "success",
        "warning",
        "danger",
        "selection",
        "hover",
    }
)
_VALID_BAR_STYLES = frozenset({"minimal-pills", "liquid", "ricelin"})
_VALID_BAR_POSITIONS = frozenset({"top", "bottom"})
_VALID_CLOCK_POSITIONS = frozenset({"top-left", "top-center", "top-right"})
_VALID_WALLPAPER_MODES = frozenset({"static", "live"})
_VALID_WIDGET_SIZES = frozenset({"compact", "medium", "expanded"})
_VALID_MOND_WEATHER_UNITS = frozenset({"F", "C"})
_VALID_MOND_TRASH_ALIGNS = frozenset({"left", "right"})
_VALID_DESKTOP_SORT_MODES = frozenset({"none", "name", "kind", "modified", "size"})
_DEFAULT_WALLPAPER = "/usr/share/wallpapers/Mokka-tree/contents/images/3840x2160.jpg"


def default_config_path() -> Path:
    """Return the user JSON config path (~/.config/ai-native-shell/config.json)."""
    return Path.home() / ".config" / "ai-native-shell" / "config.json"


class ConfigValidationError(ValueError):
    """Raised when shell configuration fails schema or policy validation."""


class ActionTier(IntEnum):
    """Four-tier action risk classification."""

    READ_ONLY = 0
    REVERSIBLE = 1
    IMPACTFUL = 2
    DESTRUCTIVE_PRIVILEGED = 3


@dataclass(slots=True)
class ThemeConfig:
    """Visual theme configuration matching shell/themes/Tokens.qml."""

    name: str = "catppuccin-mocha-mokka"
    preset: str = "mokka"
    accent_color: str = "#cba6f7"
    appearance_mode: str = "auto"
    palette_overrides: dict[str, str] = field(default_factory=dict)
    wallpaper_sync: bool = False
    sync_gtk_qt: bool = False
    sync_hyprland_border: bool = False
    icon_preset: str = "adaptive-mono"
    icon_tint_mode: str = "theme"
    icon_tint_color: str = "#7C83FF"
    system_icon_theme: str = ""
    user_presets: list[dict[str, Any]] = field(default_factory=list)
    font_sans: str = "Inter"
    font_mono: str = "JetBrainsMono Nerd Font"
    reduced_motion: bool = False
    potato_mode: bool = False
    glass_opacity: float = 0.62
    window_rounding: int = 13
    blur_size: int = 9
    wallpaper_path: str = _DEFAULT_WALLPAPER
    wallpaper_mode: str = "static"
    live_wallpaper_path: str = ""
    wallpaper_dir: str = ""
    live_wallpaper_dir: str = ""

    def validate(self) -> None:
        if not self.name.strip():
            raise ConfigValidationError("theme.name must not be empty")
        if self.preset not in _VALID_THEME_PRESETS:
            raise ConfigValidationError(
                f"theme.preset must be one of {sorted(_VALID_THEME_PRESETS)}, got {self.preset!r}"
            )
        if not _HEX_COLOR_RE.match(self.accent_color):
            raise ConfigValidationError(
                f"theme.accent_color must be #RRGGBB or #RRGGBBAA, got {self.accent_color!r}"
            )
        if self.appearance_mode not in _VALID_APPEARANCE_MODES:
            raise ConfigValidationError(
                "theme.appearance_mode must be auto, light, or dark"
            )
        if not isinstance(self.palette_overrides, dict):
            raise ConfigValidationError("theme.palette_overrides must be an object")
        for key, value in self.palette_overrides.items():
            if key not in _THEME_PALETTE_KEYS:
                raise ConfigValidationError(f"Unknown theme palette token: {key}")
            if not isinstance(value, str) or not _HEX_COLOR_RE.match(value):
                raise ConfigValidationError(
                    f"theme.palette_overrides.{key} must be a #RRGGBB or #RRGGBBAA color"
                )
        for flag in (self.wallpaper_sync, self.sync_gtk_qt, self.sync_hyprland_border):
            if not isinstance(flag, bool):
                raise ConfigValidationError("theme sync preferences must be booleans")
        if self.icon_preset not in _VALID_ICON_PRESETS:
            raise ConfigValidationError(
                f"theme.icon_preset must be one of {sorted(_VALID_ICON_PRESETS)}, "
                f"got {self.icon_preset!r}"
            )
        if self.icon_tint_mode not in _VALID_ICON_TINT_MODES:
            raise ConfigValidationError(
                "theme.icon_tint_mode must be theme, accent, preset, or custom"
            )
        if (
            not isinstance(self.icon_tint_color, str)
            or not _HEX_COLOR_RE.match(self.icon_tint_color)
        ):
            raise ConfigValidationError(
                f"theme.icon_tint_color must be #RRGGBB or #RRGGBBAA, got {self.icon_tint_color!r}"
            )
        if (
            not isinstance(self.system_icon_theme, str)
            or "\n" in self.system_icon_theme
            or "\x00" in self.system_icon_theme
        ):
            raise ConfigValidationError("theme.system_icon_theme must be a single-line string")
        if not isinstance(self.user_presets, list) or len(self.user_presets) > 24:
            raise ConfigValidationError("theme.user_presets must be a list of at most 24 themes")
        for index, entry in enumerate(self.user_presets):
            if not isinstance(entry, dict):
                raise ConfigValidationError(f"theme.user_presets[{index}] must be an object")
            if not isinstance(entry.get("name"), str) or not entry["name"].strip():
                raise ConfigValidationError(f"theme.user_presets[{index}].name must not be empty")
            if entry.get("preset") not in _VALID_THEME_PRESETS:
                raise ConfigValidationError(f"theme.user_presets[{index}].preset is invalid")
            accent = entry.get("accent_color")
            if not isinstance(accent, str) or not _HEX_COLOR_RE.match(accent):
                raise ConfigValidationError(f"theme.user_presets[{index}].accent_color is invalid")
            mode = entry.get("appearance_mode", "auto")
            if mode not in _VALID_APPEARANCE_MODES:
                raise ConfigValidationError(
                    f"theme.user_presets[{index}].appearance_mode is invalid"
                )
            overrides = entry.get("palette_overrides", {})
            if not isinstance(overrides, dict):
                raise ConfigValidationError(
                    f"theme.user_presets[{index}].palette_overrides must be an object"
                )
            for key, color in overrides.items():
                if key not in _THEME_PALETTE_KEYS:
                    raise ConfigValidationError(f"Unknown saved theme palette token: {key}")
                if not isinstance(color, str) or not _HEX_COLOR_RE.match(color):
                    raise ConfigValidationError(
                        f"theme.user_presets[{index}].palette_overrides.{key} is invalid"
                    )
        if not self.font_sans.strip() or not self.font_mono.strip():
            raise ConfigValidationError("theme fonts must not be empty")
        if not isinstance(self.reduced_motion, bool):
            raise ConfigValidationError("theme.reduced_motion must be a boolean")
        if not isinstance(self.potato_mode, bool):
            raise ConfigValidationError("theme.potato_mode must be a boolean")
        if isinstance(self.glass_opacity, bool) or not 0.30 <= float(self.glass_opacity) <= 0.95:
            raise ConfigValidationError(
                f"theme.glass_opacity must be in 0.30..0.95, got {self.glass_opacity}"
            )
        if isinstance(self.window_rounding, bool) or not 0 <= self.window_rounding <= 24:
            raise ConfigValidationError(
                f"theme.window_rounding must be in 0..24, got {self.window_rounding}"
            )
        if isinstance(self.blur_size, bool) or not 1 <= self.blur_size <= 20:
            raise ConfigValidationError(
                f"theme.blur_size must be in 1..20, got {self.blur_size}"
            )
        if not isinstance(self.wallpaper_path, str) or not self.wallpaper_path.strip():
            raise ConfigValidationError("theme.wallpaper_path must not be empty")
        if self.wallpaper_mode not in _VALID_WALLPAPER_MODES:
            valid_wp_modes = sorted(_VALID_WALLPAPER_MODES)
            raise ConfigValidationError(
                f"theme.wallpaper_mode must be one of {valid_wp_modes}, got {self.wallpaper_mode!r}"
            )
        if not isinstance(self.live_wallpaper_path, str):
            raise ConfigValidationError("theme.live_wallpaper_path must be a string")
        if not isinstance(self.wallpaper_dir, str):
            raise ConfigValidationError("theme.wallpaper_dir must be a string")
        if not isinstance(self.live_wallpaper_dir, str):
            raise ConfigValidationError("theme.live_wallpaper_dir must be a string")


@dataclass(slots=True)
class PanelConfig:
    """Top bar, dock, and ambient widget layout settings."""

    height: int = 38
    workspace_count: int = 10
    show_empty_workspaces: bool = False
    bar_position: str = "top"
    show_active_title: bool = True
    show_dynamic_notch: bool = True
    clock_24h: bool = True
    clock_format: str = "HH:mm"
    bar_style: str = "minimal-pills"
    show_ai_placeholder: bool = True
    show_desktop_widgets: bool = True
    desktop_clock_position: str = "top-left"
    widget_clock_enabled: bool = True
    widget_media_enabled: bool = True
    widget_weather_enabled: bool = True
    widget_scratchpad_enabled: bool = True
    widget_rings_enabled: bool = True
    widget_mond_clock_enabled: bool = False
    widget_mond_media_enabled: bool = False
    widget_mond_weather_enabled: bool = False
    widget_mond_trash_enabled: bool = False
    widget_clock_size: str = "medium"
    widget_media_size: str = "medium"
    widget_weather_size: str = "medium"
    widget_scratchpad_size: str = "medium"
    widget_rings_size: str = "medium"
    widget_mond_clock_size: str = "medium"
    widget_mond_media_size: str = "medium"
    widget_mond_weather_size: str = "medium"
    widget_mond_trash_size: str = "medium"
    mond_frameless: bool = True
    mond_accent_color: str = "#e87d1e"
    mond_text_color: str = ""
    mond_clock_stencil: bool = True
    mond_clock_12h: bool = True
    mond_clock_dashes: bool = True
    mond_weather_unit: str = "F"
    mond_weather_city: str = ""
    mond_media_show_times: bool = True
    mond_media_show_controls: bool = True
    mond_trash_label: str = "RECYCLE BIN"
    mond_trash_align: str = "right"
    show_desktop_icons: bool = True
    desktop_icon_size: int = 56
    desktop_grid_spacing: int = 24
    desktop_use_stacks: bool = False
    desktop_show_item_info: bool = True
    desktop_sort_by: str = "none"
    weather_location: str = "Udaipur"
    weather_lat: float = 24.5854
    weather_lon: float = 73.7125
    dock_enabled: bool = True
    dock_dodge_windows: bool = True
    dock_auto_hide: bool = True
    dock_icon_size: int = 32
    notification_timeout_ms: int = 5500
    notification_sound_enabled: bool = True
    osd_enabled: bool = True
    traffic_lights_overlay_enabled: bool = True
    do_not_disturb: bool = False
    caffeine_enabled: bool = False
    night_light_enabled: bool = False
    audio_max_percent: int = 100
    confirm_session_actions: bool = True
    pinned_apps: list[str] = field(
        default_factory=lambda: ["kitty", "zen", "org.kde.dolphin", "btop"]
    )

    def validate(self) -> None:
        if isinstance(self.height, bool) or not 24 <= self.height <= 96:
            raise ConfigValidationError(f"panel.height must be in 24..96, got {self.height}")
        if isinstance(self.workspace_count, bool) or not 1 <= self.workspace_count <= 10:
            raise ConfigValidationError(
                f"panel.workspace_count must be in 1..10, got {self.workspace_count}"
            )
        if not isinstance(self.show_empty_workspaces, bool):
            raise ConfigValidationError("panel.show_empty_workspaces must be a boolean")
        if self.bar_position not in _VALID_BAR_POSITIONS:
            valid_pos = sorted(_VALID_BAR_POSITIONS)
            raise ConfigValidationError(
                f"panel.bar_position must be one of {valid_pos}, got {self.bar_position!r}"
            )
        if not isinstance(self.show_active_title, bool):
            raise ConfigValidationError("panel.show_active_title must be a boolean")
        if not isinstance(self.show_dynamic_notch, bool):
            raise ConfigValidationError("panel.show_dynamic_notch must be a boolean")
        if not isinstance(self.clock_24h, bool):
            raise ConfigValidationError("panel.clock_24h must be a boolean")
        if not self.clock_format.strip():
            raise ConfigValidationError("panel.clock_format must not be empty")
        if self.bar_style not in _VALID_BAR_STYLES:
            valid = sorted(_VALID_BAR_STYLES)
            raise ConfigValidationError(
                f"panel.bar_style must be one of {valid}, got {self.bar_style!r}"
            )
        if not isinstance(self.show_ai_placeholder, bool):
            raise ConfigValidationError("panel.show_ai_placeholder must be a boolean")
        if not isinstance(self.show_desktop_widgets, bool):
            raise ConfigValidationError("panel.show_desktop_widgets must be a boolean")
        for flag_name in (
            "widget_clock_enabled",
            "widget_media_enabled",
            "widget_weather_enabled",
            "widget_scratchpad_enabled",
            "widget_rings_enabled",
            "widget_mond_clock_enabled",
            "widget_mond_media_enabled",
            "widget_mond_weather_enabled",
            "widget_mond_trash_enabled",
            "mond_frameless",
            "mond_clock_stencil",
            "mond_clock_12h",
            "mond_clock_dashes",
            "mond_media_show_times",
            "mond_media_show_controls",
            "show_desktop_icons",
            "desktop_use_stacks",
            "desktop_show_item_info",
        ):
            if not isinstance(getattr(self, flag_name), bool):
                raise ConfigValidationError(f"panel.{flag_name} must be a boolean")
        for size_name in (
            "widget_clock_size",
            "widget_media_size",
            "widget_weather_size",
            "widget_scratchpad_size",
            "widget_rings_size",
            "widget_mond_clock_size",
            "widget_mond_media_size",
            "widget_mond_weather_size",
            "widget_mond_trash_size",
        ):
            val = getattr(self, size_name)
            if not isinstance(val, str) or val not in _VALID_WIDGET_SIZES:
                raise ConfigValidationError(
                    f"panel.{size_name} must be one of {sorted(_VALID_WIDGET_SIZES)}, got {val!r}"
                )
        if not isinstance(self.mond_accent_color, str) or not _HEX_COLOR_RE.match(
            self.mond_accent_color
        ):
            raise ConfigValidationError(
                f"panel.mond_accent_color must be #RRGGBB or #RRGGBBAA, got {self.mond_accent_color!r}"
            )
        if not isinstance(self.mond_text_color, str) or (
            self.mond_text_color != "" and not _HEX_COLOR_RE.match(self.mond_text_color)
        ):
            raise ConfigValidationError(
                f"panel.mond_text_color must be empty or #RRGGBB/#RRGGBBAA, got {self.mond_text_color!r}"
            )
        if not isinstance(self.mond_weather_unit, str) or (
            self.mond_weather_unit not in _VALID_MOND_WEATHER_UNITS
        ):
            raise ConfigValidationError(
                f"panel.mond_weather_unit must be 'F' or 'C', got {self.mond_weather_unit!r}"
            )
        if (
            not isinstance(self.mond_weather_city, str)
            or "\n" in self.mond_weather_city
            or "\x00" in self.mond_weather_city
        ):
            raise ConfigValidationError("panel.mond_weather_city must be a single-line string")
        self.mond_weather_city = self.mond_weather_city.strip()
        if (
            not isinstance(self.mond_trash_label, str)
            or "\n" in self.mond_trash_label
            or "\x00" in self.mond_trash_label
            or not self.mond_trash_label.strip()
        ):
            raise ConfigValidationError("panel.mond_trash_label must be a non-empty single-line string")
        self.mond_trash_label = self.mond_trash_label.strip()
        if not isinstance(self.mond_trash_align, str) or (
            self.mond_trash_align not in _VALID_MOND_TRASH_ALIGNS
        ):
            raise ConfigValidationError(
                f"panel.mond_trash_align must be 'left' or 'right', got {self.mond_trash_align!r}"
            )
        if isinstance(self.desktop_icon_size, bool) or not 36 <= self.desktop_icon_size <= 96:
            raise ConfigValidationError(
                f"panel.desktop_icon_size must be in 36..96, got {self.desktop_icon_size}"
            )
        if (
            isinstance(self.desktop_grid_spacing, bool)
            or not 12 <= self.desktop_grid_spacing <= 64
        ):
            raise ConfigValidationError(
                f"panel.desktop_grid_spacing must be in 12..64, got {self.desktop_grid_spacing}"
            )
        if not isinstance(self.desktop_sort_by, str) or (
            self.desktop_sort_by not in _VALID_DESKTOP_SORT_MODES
        ):
            raise ConfigValidationError(
                f"panel.desktop_sort_by must be one of {sorted(_VALID_DESKTOP_SORT_MODES)}, "
                f"got {self.desktop_sort_by!r}"
            )
        if not isinstance(self.weather_location, str) or not self.weather_location.strip():
            raise ConfigValidationError("panel.weather_location must not be empty")
        if isinstance(self.weather_lat, bool) or not -90.0 <= float(self.weather_lat) <= 90.0:
            raise ConfigValidationError(
                f"panel.weather_lat must be in -90..90, got {self.weather_lat}"
            )
        if isinstance(self.weather_lon, bool) or not -180.0 <= float(self.weather_lon) <= 180.0:
            raise ConfigValidationError(
                f"panel.weather_lon must be in -180..180, got {self.weather_lon}"
            )
        if self.desktop_clock_position not in _VALID_CLOCK_POSITIONS:
            valid_clk = sorted(_VALID_CLOCK_POSITIONS)
            raise ConfigValidationError(
                f"panel.desktop_clock_position must be one of {valid_clk}, "
                f"got {self.desktop_clock_position!r}"
            )
        if not isinstance(self.dock_enabled, bool):
            raise ConfigValidationError("panel.dock_enabled must be a boolean")
        if not isinstance(self.dock_dodge_windows, bool):
            raise ConfigValidationError("panel.dock_dodge_windows must be a boolean")
        if not isinstance(self.dock_auto_hide, bool):
            raise ConfigValidationError("panel.dock_auto_hide must be a boolean")
        if isinstance(self.dock_icon_size, bool) or not 24 <= self.dock_icon_size <= 48:
            raise ConfigValidationError(
                f"panel.dock_icon_size must be in 24..48, got {self.dock_icon_size}"
            )
        if (
            isinstance(self.notification_timeout_ms, bool)
            or not 1500 <= self.notification_timeout_ms <= 15000
        ):
            raise ConfigValidationError(
                "panel.notification_timeout_ms must be in 1500..15000, "
                f"got {self.notification_timeout_ms}"
            )
        if not isinstance(self.notification_sound_enabled, bool):
            raise ConfigValidationError("panel.notification_sound_enabled must be a boolean")
        if not isinstance(self.osd_enabled, bool):
            raise ConfigValidationError("panel.osd_enabled must be a boolean")
        if not isinstance(self.traffic_lights_overlay_enabled, bool):
            raise ConfigValidationError("panel.traffic_lights_overlay_enabled must be a boolean")
        for toggle_name in ("do_not_disturb", "caffeine_enabled", "night_light_enabled"):
            if not isinstance(getattr(self, toggle_name), bool):
                raise ConfigValidationError(f"panel.{toggle_name} must be a boolean")
        if isinstance(self.audio_max_percent, bool) or not 50 <= self.audio_max_percent <= 150:
            raise ConfigValidationError(
                f"panel.audio_max_percent must be in 50..150, got {self.audio_max_percent}"
            )
        if not isinstance(self.confirm_session_actions, bool):
            raise ConfigValidationError("panel.confirm_session_actions must be a boolean")
        if not isinstance(self.pinned_apps, list) or any(
            not isinstance(app, str) or not app.strip() for app in self.pinned_apps
        ):
            raise ConfigValidationError("panel.pinned_apps must be a list of non-empty strings")
        dedup_apps: list[str] = []
        for app in self.pinned_apps:
            norm = app.strip().lower().removesuffix(".desktop")
            if norm not in dedup_apps:
                dedup_apps.append(norm)
        self.pinned_apps = dedup_apps


DEFAULT_PROTECTED_PATHS: list[str] = [
    "/etc",
    "/usr",
    "/boot",
    "/var",
    "/root",
    "/sys",
    "/proc",
    "/dev",
]


@dataclass(slots=True)
class SafetyPolicyConfig:
    """Local-first and 4-tier execution policy constraints."""

    local_only: bool = True
    max_autonomous_tier: ActionTier = ActionTier.REVERSIBLE
    require_confirmation_from_tier: ActionTier = ActionTier.IMPACTFUL
    audit_log_enabled: bool = True
    protected_paths: list[str] = field(default_factory=lambda: list(DEFAULT_PROTECTED_PATHS))

    def validate(self) -> None:
        if not isinstance(self.local_only, bool):
            raise ConfigValidationError("safety.local_only must be a boolean")
        if not isinstance(self.audit_log_enabled, bool):
            raise ConfigValidationError("safety.audit_log_enabled must be a boolean")
        if not isinstance(self.max_autonomous_tier, ActionTier):
            raise ConfigValidationError("safety.max_autonomous_tier must be an ActionTier")
        if not isinstance(self.require_confirmation_from_tier, ActionTier):
            raise ConfigValidationError(
                "safety.require_confirmation_from_tier must be an ActionTier"
            )
        if self.max_autonomous_tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            raise ConfigValidationError(
                "Tier 3 (DESTRUCTIVE_PRIVILEGED) cannot be permitted autonomously"
            )
        if self.require_confirmation_from_tier <= self.max_autonomous_tier:
            raise ConfigValidationError(
                "require_confirmation_from_tier must exceed max_autonomous_tier"
            )
        if not isinstance(self.protected_paths, list) or any(
            not isinstance(p, str) or not p.strip() for p in self.protected_paths
        ):
            raise ConfigValidationError(
                "safety.protected_paths must be a list of non-empty path strings"
            )
        self.protected_paths = [p.strip() for p in self.protected_paths]


@dataclass(slots=True)
class SpotlightConfig:
    """Spotlight launcher categories, exclusions, and clipboard tracking policy."""

    enabled_apps: bool = True
    enabled_files: bool = True
    enabled_clipboard: bool = True
    enabled_actions: bool = True
    enabled_settings: bool = True
    enabled_bookmarks: bool = True
    enabled_web: bool = True
    clipboard_history_enabled: bool = True
    excluded_dirs: list[str] = field(
        default_factory=lambda: [".git", "node_modules", ".cache", ".ssh"]
    )

    def validate(self) -> None:
        for flag in (
            "enabled_apps",
            "enabled_files",
            "enabled_clipboard",
            "enabled_actions",
            "enabled_settings",
            "enabled_bookmarks",
            "enabled_web",
            "clipboard_history_enabled",
        ):
            if not isinstance(getattr(self, flag), bool):
                raise ConfigValidationError(f"spotlight.{flag} must be a boolean")
        if not isinstance(self.excluded_dirs, list) or any(
            not isinstance(d, str) or not d.strip() for d in self.excluded_dirs
        ):
            raise ConfigValidationError(
                "spotlight.excluded_dirs must be a list of non-empty strings"
            )
        dedup_excl: list[str] = []
        for d in self.excluded_dirs:
            norm = d.strip()
            if norm not in dedup_excl:
                dedup_excl.append(norm)
        self.excluded_dirs = dedup_excl


DEFAULT_PROVIDER_PRIORITY: list[str] = [
    "omniroute",
    "ollama",
    "llamacpp",
    "gemini",
    "anthropic",
    "openai",
    "openrouter",
    "offline",
]

VALID_PROVIDERS: tuple[str, ...] = (
    "auto",
    "omniroute",
    "ollama",
    "llamacpp",
    "gemini",
    "anthropic",
    "openai",
    "openrouter",
    "offline",
)


VALID_HYBRID_SLOTS: tuple[str, ...] = ("computer", "code", "agents", "draw", "web")
VALID_EFFORT_LEVELS: tuple[str, ...] = ("", "off", "low", "medium", "high", "xhigh", "max", "ultra")
VALID_NOTCH_STYLES: tuple[str, ...] = ("dock_pill", "top_drop", "top_spread")
VALID_COMPANION_SIZES: tuple[str, ...] = ("default", "compact", "cursor")


@dataclass(slots=True)
class AiConfig:
    """Right-side dock AI Mochi Pill, provider routing, companion, memory privacy & strictness."""

    dock_pill_enabled: bool = True
    provider: str = "auto"
    model: str = ""
    memory_paused: bool = False
    approval_strictness: str = "balanced"
    provider_priority: list[str] = field(default_factory=lambda: list(DEFAULT_PROVIDER_PRIORITY))
    failover_enabled: bool = True
    max_retries_per_provider: int = 1
    hybrid_slots: dict[str, str] = field(default_factory=dict)
    effort_levels: dict[str, str] = field(default_factory=dict)
    lite_mode: bool = False
    notch_style: str = "dock_pill"
    keep_replies: bool = True
    companion_floating: bool = False
    companion_size: str = "default"
    companion_pin: dict[str, Any] | None = None
    game_mode_sidebar: bool = False
    daemon_idle_ttl_s: float = 300.0
    sync_dir: str = ""
    auto_learn_skills: bool = True

    def validate(self) -> None:
        if not isinstance(self.dock_pill_enabled, bool):
            raise ConfigValidationError("ai.dock_pill_enabled must be a boolean")
        if self.provider not in VALID_PROVIDERS:
            raise ConfigValidationError(f"Unsupported ai.provider: {self.provider}")
        if not isinstance(self.model, str):
            raise ConfigValidationError("ai.model must be a string")
        for flag_name in (
            "memory_paused",
            "failover_enabled",
            "lite_mode",
            "keep_replies",
            "companion_floating",
            "game_mode_sidebar",
            "auto_learn_skills",
        ):
            if not isinstance(getattr(self, flag_name), bool):
                raise ConfigValidationError(f"ai.{flag_name} must be a boolean")
        if self.approval_strictness not in ("balanced", "strict"):
            raise ConfigValidationError(
                f"ai.approval_strictness must be balanced|strict: {self.approval_strictness}"
            )
        if not isinstance(self.provider_priority, list) or not self.provider_priority:
            raise ConfigValidationError("ai.provider_priority must be a non-empty list")
        cleaned_priority: list[str] = []
        allowed_priority = tuple(p for p in VALID_PROVIDERS if p != "auto")
        for item in self.provider_priority:
            if not isinstance(item, str) or not item.strip():
                raise ConfigValidationError(
                    "ai.provider_priority entries must be non-empty strings"
                )
            norm = item.strip().lower()
            if norm not in allowed_priority:
                raise ConfigValidationError(f"Unsupported ai.provider_priority entry: {item}")
            if norm not in cleaned_priority:
                cleaned_priority.append(norm)
        self.provider_priority = cleaned_priority
        if (
            isinstance(self.max_retries_per_provider, bool)
            or not isinstance(self.max_retries_per_provider, int)
            or not (0 <= self.max_retries_per_provider <= 5)
        ):
            raise ConfigValidationError(
                "ai.max_retries_per_provider must be an integer between 0 and 5"
            )
        if not isinstance(self.hybrid_slots, dict):
            raise ConfigValidationError("ai.hybrid_slots must be a dict")
        cleaned_slots: dict[str, str] = {}
        for k, v in self.hybrid_slots.items():
            if k not in VALID_HYBRID_SLOTS or not isinstance(v, str):
                raise ConfigValidationError(
                    f"ai.hybrid_slots keys must be in {VALID_HYBRID_SLOTS} with string values"
                )
            cleaned_slots[k] = v.strip()
        self.hybrid_slots = cleaned_slots
        if not isinstance(self.effort_levels, dict):
            raise ConfigValidationError("ai.effort_levels must be a dict")
        cleaned_efforts: dict[str, str] = {}
        for k, v in self.effort_levels.items():
            if not isinstance(k, str) or not isinstance(v, str):
                raise ConfigValidationError("ai.effort_levels must map strings to effort strings")
            nv = v.strip().lower()
            if nv not in VALID_EFFORT_LEVELS:
                raise ConfigValidationError(
                    f"ai.effort_levels[{k}] must be one of {VALID_EFFORT_LEVELS}, got {v!r}"
                )
            cleaned_efforts[k.strip()] = nv
        self.effort_levels = cleaned_efforts
        if self.notch_style not in VALID_NOTCH_STYLES:
            raise ConfigValidationError(
                f"ai.notch_style must be one of {VALID_NOTCH_STYLES}, got {self.notch_style!r}"
            )
        if self.companion_size not in VALID_COMPANION_SIZES:
            raise ConfigValidationError(
                f"ai.companion_size must be one of {VALID_COMPANION_SIZES}, "
                f"got {self.companion_size!r}"
            )
        if self.companion_pin is not None and not isinstance(self.companion_pin, dict):
            raise ConfigValidationError("ai.companion_pin must be an object or null")
        if (
            isinstance(self.daemon_idle_ttl_s, bool)
            or not isinstance(self.daemon_idle_ttl_s, (int, float))
            or (
                float(self.daemon_idle_ttl_s) != 0.0
                and not (10.0 <= float(self.daemon_idle_ttl_s) <= 3600.0)
            )
        ):
            raise ConfigValidationError(
                "ai.daemon_idle_ttl_s must be 0 or between 10.0 and 3600.0"
            )
        self.daemon_idle_ttl_s = float(self.daemon_idle_ttl_s)
        if not isinstance(self.sync_dir, str):
            raise ConfigValidationError("ai.sync_dir must be a string")
        self.sync_dir = self.sync_dir.strip()


@dataclass(slots=True)
class ExeConfig:
    """Zero-idle-RAM Windows (.exe) Wine/DXVK & Tier-1.5/Tier-2 compatibility settings."""

    dxvk_enabled: bool = True
    isolate_home: bool = True
    auto_heal_enabled: bool = True
    disk_cap_mb: int = 1024
    direct_msix_unpack: bool = True
    auto_escalate_vm: bool = True
    vm_profile: str = "auto"

    def validate(self) -> None:
        if not isinstance(self.dxvk_enabled, bool):
            raise ConfigValidationError("exe.dxvk_enabled must be a boolean")
        if not isinstance(self.isolate_home, bool):
            raise ConfigValidationError("exe.isolate_home must be a boolean")
        if not isinstance(self.auto_heal_enabled, bool):
            raise ConfigValidationError("exe.auto_heal_enabled must be a boolean")
        if (
            isinstance(self.disk_cap_mb, bool)
            or not isinstance(self.disk_cap_mb, int)
            or not (128 <= self.disk_cap_mb <= 1024)
        ):
            raise ConfigValidationError("exe.disk_cap_mb must be an integer between 128 and 1024")
        if not isinstance(self.direct_msix_unpack, bool):
            raise ConfigValidationError("exe.direct_msix_unpack must be a boolean")
        if not isinstance(self.auto_escalate_vm, bool):
            raise ConfigValidationError("exe.auto_escalate_vm must be a boolean")
        if self.vm_profile not in ("auto", "nano", "creative"):
            raise ConfigValidationError("exe.vm_profile must be 'auto', 'nano', or 'creative'")


@dataclass(slots=True)
class ComputerUseConfig:
    """Native Wayland / Hyprland computer-use privacy and control policy."""

    enabled: bool = True
    allow_input_control: bool = False
    allow_cloud_vision: bool = False
    retain_screenshots: bool = False

    def validate(self) -> None:
        if not isinstance(self.enabled, bool):
            raise ConfigValidationError("computer_use.enabled must be a boolean")
        if not isinstance(self.allow_input_control, bool):
            raise ConfigValidationError("computer_use.allow_input_control must be a boolean")
        if not isinstance(self.allow_cloud_vision, bool):
            raise ConfigValidationError("computer_use.allow_cloud_vision must be a boolean")
        if not isinstance(self.retain_screenshots, bool):
            raise ConfigValidationError("computer_use.retain_screenshots must be a boolean")


VALID_STT_BACKENDS = ("auto", "parakeet", "whisper.cpp", "faster-whisper", "vosk", "cloud")
VALID_TTS_BACKENDS = ("auto", "piper", "espeak-ng", "spd-say", "voicestudio", "cloud")


@dataclass(slots=True)
class VoiceConfig:
    """On-demand local-first Voice (PipeWire/VAD/STT/TTS) policy and preferences."""

    enabled: bool = True
    muted: bool = False
    stt_backend: str = "auto"
    tts_backend: str = "auto"
    tts_voice: str = ""
    tts_speed: float = 1.0
    input_device: str = "default"
    output_device: str = "default"
    allow_cloud_voice: bool = False
    wake_word_enabled: bool = False
    wake_word: str = "Hey Sidr"
    live_mode: bool = False
    sfx_enabled: bool = True
    idle_unload_s: float = 30.0

    def validate(self) -> None:
        for flag_name in (
            "enabled",
            "muted",
            "allow_cloud_voice",
            "wake_word_enabled",
            "live_mode",
            "sfx_enabled",
        ):
            if not isinstance(getattr(self, flag_name), bool):
                raise ConfigValidationError(f"voice.{flag_name} must be a boolean")
        if not isinstance(self.wake_word, str) or not (2 <= len(self.wake_word.strip()) <= 40):
            raise ConfigValidationError("voice.wake_word must be 2..40 characters")
        self.wake_word = self.wake_word.strip()
        if not isinstance(self.stt_backend, str) or self.stt_backend not in VALID_STT_BACKENDS:
            raise ConfigValidationError(
                f"voice.stt_backend must be one of {VALID_STT_BACKENDS}, got {self.stt_backend!r}"
            )
        if not isinstance(self.tts_backend, str) or self.tts_backend not in VALID_TTS_BACKENDS:
            raise ConfigValidationError(
                f"voice.tts_backend must be one of {VALID_TTS_BACKENDS}, got {self.tts_backend!r}"
            )
        if not isinstance(self.tts_voice, str):
            raise ConfigValidationError("voice.tts_voice must be a string")
        self.tts_voice = self.tts_voice.strip()
        if (
            isinstance(self.tts_speed, bool)
            or not isinstance(self.tts_speed, (int, float))
            or not (0.5 <= float(self.tts_speed) <= 2.5)
        ):
            raise ConfigValidationError("voice.tts_speed must be a number between 0.5 and 2.5")
        self.tts_speed = float(self.tts_speed)
        for dev_name in ("input_device", "output_device"):
            val = getattr(self, dev_name)
            if not isinstance(val, str) or not val.strip():
                raise ConfigValidationError(f"voice.{dev_name} must be a non-empty string")
            setattr(self, dev_name, val.strip())
        if (
            isinstance(self.idle_unload_s, bool)
            or not isinstance(self.idle_unload_s, (int, float))
            or not (1.0 <= float(self.idle_unload_s) <= 3600.0)
        ):
            raise ConfigValidationError("voice.idle_unload_s must be between 1.0 and 3600.0")
        self.idle_unload_s = float(self.idle_unload_s)


@dataclass(slots=True)
class AgentsConfig:
    """Background specialist agents, task planner, concurrency & scope constraints."""

    enabled: bool = True
    max_concurrent: int = 2
    max_steps_per_task: int = 12
    require_plan_approval: bool = True
    allowed_project_roots: list[str] = field(default_factory=list)

    def validate(self) -> None:
        if not isinstance(self.enabled, bool):
            raise ConfigValidationError("agents.enabled must be a boolean")
        if (
            isinstance(self.max_concurrent, bool)
            or not isinstance(self.max_concurrent, int)
            or not (1 <= self.max_concurrent <= 8)
        ):
            raise ConfigValidationError("agents.max_concurrent must be an integer between 1 and 8")
        if (
            isinstance(self.max_steps_per_task, bool)
            or not isinstance(self.max_steps_per_task, int)
            or not (1 <= self.max_steps_per_task <= 50)
        ):
            raise ConfigValidationError(
                "agents.max_steps_per_task must be an integer between 1 and 50"
            )
        if not isinstance(self.require_plan_approval, bool):
            raise ConfigValidationError("agents.require_plan_approval must be a boolean")
        if not isinstance(self.allowed_project_roots, list) or any(
            not isinstance(p, str) or not p.strip() for p in self.allowed_project_roots
        ):
            raise ConfigValidationError(
                "agents.allowed_project_roots must be a list of non-empty path strings"
            )
        self.allowed_project_roots = [p.strip() for p in self.allowed_project_roots]


VALID_MCP_TRANSPORTS = ("stdio", "streamable-http", "sse")
_MCP_SERVER_NAME_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$")


@dataclass(slots=True)
class McpServerConfig:
    """Validated Model Context Protocol (MCP) server configuration entry."""

    name: str
    transport: str = "stdio"
    enabled: bool = True
    command: str = ""
    args: list[str] = field(default_factory=list)
    url: str = ""
    env: dict[str, str] = field(default_factory=dict)
    headers: dict[str, str] = field(default_factory=dict)
    default_tier: ActionTier = ActionTier.IMPACTFUL
    trusted: bool = False
    allowed_tools: list[str] = field(default_factory=list)
    blocked_tools: list[str] = field(default_factory=list)
    timeout_s: float = 15.0
    max_reconnects: int = 2

    def validate(self) -> None:
        if not isinstance(self.name, str) or not _MCP_SERVER_NAME_RE.match(self.name.strip()):
            raise ConfigValidationError(
                "integrations.mcp_servers[].name must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$"
            )
        self.name = self.name.strip()
        if not isinstance(self.transport, str) or self.transport not in VALID_MCP_TRANSPORTS:
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].transport must be one of {VALID_MCP_TRANSPORTS}, "
                f"got {self.transport!r}"
            )
        if not isinstance(self.enabled, bool):
            raise ConfigValidationError(f"mcp_servers[{self.name}].enabled must be a boolean")
        if not isinstance(self.trusted, bool):
            raise ConfigValidationError(f"mcp_servers[{self.name}].trusted must be a boolean")
        if not isinstance(self.command, str):
            raise ConfigValidationError(f"mcp_servers[{self.name}].command must be a string")
        self.command = self.command.strip()
        if not isinstance(self.url, str):
            raise ConfigValidationError(f"mcp_servers[{self.name}].url must be a string")
        self.url = self.url.strip()
        if self.transport == "stdio":
            if not self.command:
                raise ConfigValidationError(
                    f"mcp_servers[{self.name}].command is required for stdio transport"
                )
        elif not (self.url.startswith("http://") or self.url.startswith("https://")):
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].url must start with http:// or https://"
            )
        if not isinstance(self.args, list) or any(not isinstance(a, str) for a in self.args):
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].args must be a list of strings"
            )
        self.args = [str(a) for a in self.args]
        for mapping_name in ("env", "headers"):
            mapping = getattr(self, mapping_name)
            if not isinstance(mapping, dict) or any(
                not isinstance(k, str) or not isinstance(v, str) for k, v in mapping.items()
            ):
                raise ConfigValidationError(
                    f"mcp_servers[{self.name}].{mapping_name} must be a dict[str, str]"
                )
        if not isinstance(self.default_tier, ActionTier):
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].default_tier must be an ActionTier"
            )
        if self.default_tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].default_tier cannot be Tier 3 (DESTRUCTIVE_PRIVILEGED)"
            )
        for list_name in ("allowed_tools", "blocked_tools"):
            tools = getattr(self, list_name)
            if not isinstance(tools, list) or any(
                not isinstance(t, str) or not t.strip() for t in tools
            ):
                raise ConfigValidationError(
                    f"mcp_servers[{self.name}].{list_name} must be a list of non-empty strings"
                )
            setattr(self, list_name, [t.strip() for t in tools])
        if (
            isinstance(self.timeout_s, bool)
            or not isinstance(self.timeout_s, (int, float))
            or not (1.0 <= float(self.timeout_s) <= 120.0)
        ):
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].timeout_s must be between 1.0 and 120.0"
            )
        self.timeout_s = float(self.timeout_s)
        if (
            isinstance(self.max_reconnects, bool)
            or not isinstance(self.max_reconnects, int)
            or not (0 <= self.max_reconnects <= 10)
        ):
            raise ConfigValidationError(
                f"mcp_servers[{self.name}].max_reconnects must be an integer between 0 and 10"
            )


@dataclass(slots=True)
class IntegrationsConfig:
    """Declarative skills & Model Context Protocol (MCP) integration settings."""

    skills_enabled: bool = True
    skills_dir: str = ""
    disabled_skills: list[str] = field(default_factory=list)
    mcp_servers: list[McpServerConfig] = field(default_factory=list)
    mcp_config_path: str = ""

    def validate(self) -> None:
        if not isinstance(self.skills_enabled, bool):
            raise ConfigValidationError("integrations.skills_enabled must be a boolean")
        if not isinstance(self.skills_dir, str):
            raise ConfigValidationError("integrations.skills_dir must be a string")
        self.skills_dir = self.skills_dir.strip()
        if not isinstance(self.mcp_config_path, str):
            raise ConfigValidationError("integrations.mcp_config_path must be a string")
        self.mcp_config_path = self.mcp_config_path.strip()
        if not isinstance(self.disabled_skills, list) or any(
            not isinstance(s, str) or not s.strip() for s in self.disabled_skills
        ):
            raise ConfigValidationError(
                "integrations.disabled_skills must be a list of non-empty skill names"
            )
        cleaned_disabled: list[str] = []
        for s in self.disabled_skills:
            norm = s.strip()
            if norm not in cleaned_disabled:
                cleaned_disabled.append(norm)
        self.disabled_skills = cleaned_disabled
        if not isinstance(self.mcp_servers, list):
            raise ConfigValidationError("integrations.mcp_servers must be a list")
        seen_names: set[str] = set()
        for srv in self.mcp_servers:
            if not isinstance(srv, McpServerConfig):
                raise ConfigValidationError(
                    "integrations.mcp_servers entries must be McpServerConfig objects"
                )
            srv.validate()
            if srv.name in seen_names:
                raise ConfigValidationError(f"Duplicate MCP server name: {srv.name}")
            seen_names.add(srv.name)


VALID_SEARCH_PROVIDERS = ("auto", "searxng", "duckduckgo", "brave")


@dataclass(slots=True)
class ResearchConfig:
    """Web research & local document intelligence policy and limits."""

    enabled: bool = True
    search_provider: str = "auto"
    searxng_url: str = ""
    max_fetch_bytes: int = 1_048_576
    excluded_paths: list[str] = field(default_factory=list)
    max_index_file_mb: int = 20

    def validate(self) -> None:
        if not isinstance(self.enabled, bool):
            raise ConfigValidationError("research.enabled must be a boolean")
        if not isinstance(self.search_provider, str) or (
            self.search_provider not in VALID_SEARCH_PROVIDERS
        ):
            raise ConfigValidationError(
                f"research.search_provider must be one of {VALID_SEARCH_PROVIDERS}, "
                f"got {self.search_provider!r}"
            )
        if not isinstance(self.searxng_url, str):
            raise ConfigValidationError("research.searxng_url must be a string")
        self.searxng_url = self.searxng_url.strip()
        if self.searxng_url and not (
            self.searxng_url.startswith("http://") or self.searxng_url.startswith("https://")
        ):
            raise ConfigValidationError(
                "research.searxng_url must start with http:// or https://"
            )
        if (
            isinstance(self.max_fetch_bytes, bool)
            or not isinstance(self.max_fetch_bytes, int)
            or not (1024 <= self.max_fetch_bytes <= 10 * 1024 * 1024)
        ):
            raise ConfigValidationError(
                "research.max_fetch_bytes must be an integer between 1024 and 10485760"
            )
        if not isinstance(self.excluded_paths, list) or any(
            not isinstance(p, str) or not p.strip() for p in self.excluded_paths
        ):
            raise ConfigValidationError(
                "research.excluded_paths must be a list of non-empty path or glob strings"
            )
        cleaned_excl: list[str] = []
        for entry in self.excluded_paths:
            norm = entry.strip()
            if norm not in cleaned_excl:
                cleaned_excl.append(norm)
        self.excluded_paths = cleaned_excl
        if (
            isinstance(self.max_index_file_mb, bool)
            or not isinstance(self.max_index_file_mb, int)
            or not (1 <= self.max_index_file_mb <= 100)
        ):
            raise ConfigValidationError(
                "research.max_index_file_mb must be an integer between 1 and 100"
            )


@dataclass(slots=True)
class AutomationConfig:
    """Zero-idle-RAM scheduled routines, reminders, focus guard & systemd user timer."""

    enabled: bool = True
    timezone: str = "local"
    max_concurrent_routines: int = 1
    systemd_user_timer: bool = False
    focus_distractions: list[str] = field(default_factory=list)

    def validate(self) -> None:
        if not isinstance(self.enabled, bool):
            raise ConfigValidationError("automation.enabled must be a boolean")
        if not isinstance(self.timezone, str) or not self.timezone.strip():
            raise ConfigValidationError("automation.timezone must be a non-empty string")
        self.timezone = self.timezone.strip()
        if self.timezone.lower() != "local":
            try:
                ZoneInfo(self.timezone)
            except (ZoneInfoNotFoundError, ValueError, KeyError) as exc:
                raise ConfigValidationError(
                    f"automation.timezone '{self.timezone}' is not a valid IANA timezone or 'local'"
                ) from exc
        else:
            self.timezone = "local"
        if (
            isinstance(self.max_concurrent_routines, bool)
            or not isinstance(self.max_concurrent_routines, int)
            or not (1 <= self.max_concurrent_routines <= 4)
        ):
            raise ConfigValidationError(
                "automation.max_concurrent_routines must be an integer between 1 and 4"
            )
        if not isinstance(self.systemd_user_timer, bool):
            raise ConfigValidationError("automation.systemd_user_timer must be a boolean")
        if not isinstance(self.focus_distractions, list) or any(
            not isinstance(d, str) or not d.strip() for d in self.focus_distractions
        ):
            raise ConfigValidationError(
                "automation.focus_distractions must be a list of non-empty strings"
            )
        self.focus_distractions = [d.strip().lower() for d in self.focus_distractions]


@dataclass(slots=True)
class ProfileConfig:
    """User desktop and greeter profile metadata persisted by Settings & ConfigStore."""

    displayName: str = ""
    bio: str = ""
    avatarPath: str = ""

    def validate(self) -> None:
        if not isinstance(self.displayName, str) or len(self.displayName) > 200:
            raise ConfigValidationError(
                "profile.displayName must be a string <= 200 characters"
            )
        if not isinstance(self.bio, str) or len(self.bio) > 2000:
            raise ConfigValidationError("profile.bio must be a string <= 2000 characters")
        if not isinstance(self.avatarPath, str) or len(self.avatarPath) > 4096:
            raise ConfigValidationError(
                "profile.avatarPath must be a string <= 4096 characters"
            )


@dataclass(slots=True)
class UpdatesConfig:
    """Shell update check, startup-reminder, hot-reload, and config-sync preferences written by ConfigStore.qml."""

    auto_check: bool = True
    remind_on_startup: bool = True
    auto_reload: bool = True
    sync_config: bool = False

    def validate(self) -> None:
        for flag_name in ("auto_check", "remind_on_startup", "auto_reload", "sync_config"):
            if not isinstance(getattr(self, flag_name), bool):
                raise ConfigValidationError(f"updates.{flag_name} must be a boolean")


@dataclass(slots=True)
class ShellConfig:
    """Root validated configuration for ai-native-shell."""

    schema_version: int = 1
    ai_enabled: bool = False
    theme: ThemeConfig = field(default_factory=ThemeConfig)
    panel: PanelConfig = field(default_factory=PanelConfig)
    spotlight: SpotlightConfig = field(default_factory=SpotlightConfig)
    ai: AiConfig = field(default_factory=AiConfig)
    exe: ExeConfig = field(default_factory=ExeConfig)
    profile: ProfileConfig = field(default_factory=ProfileConfig)
    updates: UpdatesConfig = field(default_factory=UpdatesConfig)
    safety: SafetyPolicyConfig = field(default_factory=SafetyPolicyConfig)
    computer_use: ComputerUseConfig = field(default_factory=ComputerUseConfig)
    voice: VoiceConfig = field(default_factory=VoiceConfig)
    agents: AgentsConfig = field(default_factory=AgentsConfig)
    integrations: IntegrationsConfig = field(default_factory=IntegrationsConfig)
    research: ResearchConfig = field(default_factory=ResearchConfig)
    automation: AutomationConfig = field(default_factory=AutomationConfig)

    def validate(self) -> None:
        if isinstance(self.schema_version, bool) or self.schema_version != 1:
            raise ConfigValidationError(
                f"Unsupported schema_version: {self.schema_version} (expected 1)"
            )
        if not isinstance(self.ai_enabled, bool):
            raise ConfigValidationError("ai_enabled must be a boolean")
        self.theme.validate()
        self.panel.validate()
        self.spotlight.validate()
        self.ai.validate()
        self.exe.validate()
        self.profile.validate()
        self.updates.validate()
        self.safety.validate()
        self.computer_use.validate()
        self.voice.validate()
        self.agents.validate()
        self.integrations.validate()
        self.research.validate()
        self.automation.validate()

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["safety"]["max_autonomous_tier"] = int(self.safety.max_autonomous_tier)
        data["safety"]["require_confirmation_from_tier"] = int(
            self.safety.require_confirmation_from_tier
        )
        for srv in data.get("integrations", {}).get("mcp_servers", []):
            if "default_tier" in srv:
                srv["default_tier"] = int(srv["default_tier"])
        return data

    def to_json(self) -> str:
        return json.dumps(self.to_dict(), indent=2) + "\n"

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ShellConfig:
        if not isinstance(data, dict):
            raise ConfigValidationError("Root config must be a JSON/TOML object")

        allowed_top = {
            "schema_version",
            "ai_enabled",
            "theme",
            "panel",
            "spotlight",
            "ai",
            "exe",
            "profile",
            "updates",
            "safety",
            "computer_use",
            "voice",
            "agents",
            "integrations",
            "research",
            "automation",
        }
        unknown = set(data.keys()) - allowed_top
        if unknown:
            raise ConfigValidationError(f"Unknown top-level config keys: {sorted(unknown)}")

        theme_raw = _expect_mapping(data.get("theme", {}), "theme")
        panel_raw = _expect_mapping(data.get("panel", {}), "panel")
        spotlight_raw = _expect_mapping(data.get("spotlight", {}), "spotlight")
        ai_raw = _expect_mapping(data.get("ai", {}), "ai")
        exe_raw = _expect_mapping(data.get("exe", {}), "exe")
        profile_raw = dict(_expect_mapping(data.get("profile", {}), "profile"))
        if "display_name" in profile_raw and "displayName" not in profile_raw:
            profile_raw["displayName"] = profile_raw.pop("display_name")
        if "avatar_path" in profile_raw and "avatarPath" not in profile_raw:
            profile_raw["avatarPath"] = profile_raw.pop("avatar_path")
        updates_raw = _expect_mapping(data.get("updates", {}), "updates")
        safety_raw = _expect_mapping(data.get("safety", {}), "safety")
        computer_use_raw = _expect_mapping(data.get("computer_use", {}), "computer_use")
        voice_raw = _expect_mapping(data.get("voice", {}), "voice")
        agents_raw = _expect_mapping(data.get("agents", {}), "agents")
        integrations_raw = dict(_expect_mapping(data.get("integrations", {}), "integrations"))
        research_raw = _expect_mapping(data.get("research", {}), "research")
        automation_raw = _expect_mapping(data.get("automation", {}), "automation")

        raw_servers = integrations_raw.get("mcp_servers", [])
        if not isinstance(raw_servers, list):
            raise ConfigValidationError("integrations.mcp_servers must be a list")
        parsed_servers: list[McpServerConfig] = []
        for idx, entry in enumerate(raw_servers):
            srv_map = dict(_expect_mapping(entry, f"integrations.mcp_servers[{idx}]"))
            if "default_tier" in srv_map:
                srv_map["default_tier"] = _parse_tier(
                    srv_map["default_tier"],
                    f"integrations.mcp_servers[{idx}].default_tier",
                )
            try:
                parsed_servers.append(McpServerConfig(**srv_map))
            except TypeError as exc:
                raise ConfigValidationError(
                    f"Invalid integrations.mcp_servers[{idx}] field: {exc}"
                ) from exc
        if "mcp_servers" in integrations_raw:
            integrations_raw["mcp_servers"] = parsed_servers

        if "max_autonomous_tier" in safety_raw:
            safety_raw = {
                **safety_raw,
                "max_autonomous_tier": _parse_tier(
                    safety_raw["max_autonomous_tier"], "safety.max_autonomous_tier"
                ),
            }
        if "require_confirmation_from_tier" in safety_raw:
            safety_raw = {
                **safety_raw,
                "require_confirmation_from_tier": _parse_tier(
                    safety_raw["require_confirmation_from_tier"],
                    "safety.require_confirmation_from_tier",
                ),
            }

        schema_ver = data.get("schema_version", 1)
        if isinstance(schema_ver, bool) or not isinstance(schema_ver, int):
            raise ConfigValidationError("schema_version must be integer 1")

        ai_enabled = data.get("ai_enabled", False)
        if not isinstance(ai_enabled, bool):
            raise ConfigValidationError("ai_enabled must be a boolean")

        try:
            cfg = cls(
                schema_version=schema_ver,
                ai_enabled=ai_enabled,
                theme=ThemeConfig(**theme_raw),
                panel=PanelConfig(**panel_raw),
                spotlight=SpotlightConfig(**spotlight_raw),
                ai=AiConfig(**ai_raw),
                exe=ExeConfig(**exe_raw),
                profile=ProfileConfig(**profile_raw),
                updates=UpdatesConfig(**updates_raw),
                safety=SafetyPolicyConfig(**safety_raw),
                computer_use=ComputerUseConfig(**computer_use_raw),
                voice=VoiceConfig(**voice_raw),
                agents=AgentsConfig(**agents_raw),
                integrations=IntegrationsConfig(**integrations_raw),
                research=ResearchConfig(**research_raw),
                automation=AutomationConfig(**automation_raw),
            )
        except TypeError as exc:
            raise ConfigValidationError(f"Invalid config field: {exc}") from exc

        cfg.validate()
        return cfg


def _expect_mapping(value: Any, section: str) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise ConfigValidationError(f"{section} must be a mapping")
    return value


def _parse_tier(value: Any, field_name: str) -> ActionTier:
    if isinstance(value, bool) or not isinstance(value, int):
        raise ConfigValidationError(f"{field_name} must be an integer tier (0..3)")
    try:
        return ActionTier(value)
    except ValueError as exc:
        raise ConfigValidationError(f"{field_name} out of range (0..3): {value}") from exc


def load_config(path: Path | None = None, *, fallback_on_error: bool | None = None) -> ShellConfig:
    """Load and validate configuration from JSON or TOML, with safe fallback option.

    When `path` is None, reads `default_config_path()` (`~/.config/ai-native-shell/config.json`)
    if present and defaults `fallback_on_error` to True so malformed user configs never crash
    the shell. When `path` is provided, `fallback_on_error` defaults to False unless specified.
    """
    use_fallback = (path is None) if fallback_on_error is None else fallback_on_error
    target = default_config_path() if path is None else path

    if not target.exists():
        cfg = ShellConfig()
        cfg.validate()
        return cfg

    try:
        text = target.read_text(encoding="utf-8")
        raw = tomllib.loads(text) if target.suffix.lower() == ".toml" else json.loads(text)
        return ShellConfig.from_dict(raw)
    except (OSError, json.JSONDecodeError, tomllib.TOMLDecodeError, ConfigValidationError) as exc:
        if use_fallback:
            logger.warning(
                "Failed to load config from %s (%s); falling back to defaults",
                target,
                exc,
            )
            cfg = ShellConfig()
            cfg.validate()
            return cfg
        if isinstance(exc, ConfigValidationError):
            raise
        raise ConfigValidationError(f"Failed to parse config {target}: {exc}") from exc


def save_config(cfg: ShellConfig, path: Path | None = None) -> Path:
    """Validate and atomically write a JSON configuration file."""
    cfg.validate()
    target = default_config_path() if path is None else path.expanduser()
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_name(target.name + ".tmp")
    tmp.write_text(cfg.to_json(), encoding="utf-8")
    tmp.replace(target)
    return target


def save_default_config(path: Path | None = None, *, overwrite: bool = False) -> Path:
    """Write a validated default JSON configuration file and return its path."""
    target = default_config_path() if path is None else path
    if target.exists() and not overwrite:
        return target

    cfg = ShellConfig()
    cfg.validate()
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(cfg.to_json(), encoding="utf-8")
    return target
