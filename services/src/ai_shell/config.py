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

logger = logging.getLogger(__name__)

_HEX_COLOR_RE = re.compile(r"^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")
_VALID_THEME_PRESETS = frozenset({"mokka", "ryoku-noir", "nord-slate"})
_VALID_BAR_STYLES = frozenset({"minimal-pills", "liquid"})
_VALID_BAR_POSITIONS = frozenset({"top", "bottom"})
_VALID_CLOCK_POSITIONS = frozenset({"top-left", "top-center", "top-right"})
_VALID_WALLPAPER_MODES = frozenset({"static", "live"})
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
    widget_clock_size: str = "medium"
    widget_media_size: str = "medium"
    widget_weather_size: str = "medium"
    widget_scratchpad_size: str = "medium"
    widget_rings_size: str = "medium"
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
        ):
            if not isinstance(getattr(self, flag_name), bool):
                raise ConfigValidationError(f"panel.{flag_name} must be a boolean")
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
        self.pinned_apps = [
            app.strip().lower().removesuffix(".desktop") for app in self.pinned_apps
        ]


@dataclass(slots=True)
class SafetyPolicyConfig:
    """Local-first and 4-tier execution policy constraints."""

    local_only: bool = True
    max_autonomous_tier: ActionTier = ActionTier.REVERSIBLE
    require_confirmation_from_tier: ActionTier = ActionTier.IMPACTFUL
    audit_log_enabled: bool = True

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
        self.excluded_dirs = [d.strip() for d in self.excluded_dirs]


@dataclass(slots=True)
class AiConfig:
    """Right-side dock AI Robot Pill, provider routing, memory privacy, and strictness."""

    dock_pill_enabled: bool = True
    provider: str = "auto"
    model: str = ""
    memory_paused: bool = False
    approval_strictness: str = "balanced"

    def validate(self) -> None:
        if not isinstance(self.dock_pill_enabled, bool):
            raise ConfigValidationError("ai.dock_pill_enabled must be a boolean")
        if self.provider not in (
            "auto",
            "ollama",
            "llamacpp",
            "omniroute",
            "gemini",
            "anthropic",
            "openai",
            "openrouter",
            "offline",
        ):
            raise ConfigValidationError(f"Unsupported ai.provider: {self.provider}")
        if not isinstance(self.model, str):
            raise ConfigValidationError("ai.model must be a string")
        if not isinstance(self.memory_paused, bool):
            raise ConfigValidationError("ai.memory_paused must be a boolean")
        if self.approval_strictness not in ("balanced", "strict"):
            raise ConfigValidationError(
                f"ai.approval_strictness must be balanced|strict: {self.approval_strictness}"
            )


@dataclass(slots=True)
class ExeConfig:
    """Zero-idle-RAM Windows (.exe) Wine/DXVK compatibility layer settings."""

    dxvk_enabled: bool = True
    isolate_home: bool = True
    auto_heal_enabled: bool = True
    disk_cap_mb: int = 1024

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
    safety: SafetyPolicyConfig = field(default_factory=SafetyPolicyConfig)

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
        self.safety.validate()

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["safety"]["max_autonomous_tier"] = int(self.safety.max_autonomous_tier)
        data["safety"]["require_confirmation_from_tier"] = int(
            self.safety.require_confirmation_from_tier
        )
        return data

    def to_json(self) -> str:
        return json.dumps(self.to_dict(), indent=2) + "\n"

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ShellConfig:
        if not isinstance(data, dict):
            raise ConfigValidationError("Root config must be a JSON/TOML object")

        allowed_top = {
            "schema_version", "ai_enabled", "theme", "panel", "spotlight", "ai", "exe", "safety"
        }
        unknown = set(data.keys()) - allowed_top
        if unknown:
            raise ConfigValidationError(f"Unknown top-level config keys: {sorted(unknown)}")

        theme_raw = _expect_mapping(data.get("theme", {}), "theme")
        panel_raw = _expect_mapping(data.get("panel", {}), "panel")
        spotlight_raw = _expect_mapping(data.get("spotlight", {}), "spotlight")
        ai_raw = _expect_mapping(data.get("ai", {}), "ai")
        exe_raw = _expect_mapping(data.get("exe", {}), "exe")
        safety_raw = _expect_mapping(data.get("safety", {}), "safety")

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
                safety=SafetyPolicyConfig(**safety_raw),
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
