"""Configuration schema and validation for ai-native-shell."""

from __future__ import annotations

import re
import tomllib
from dataclasses import asdict, dataclass, field
from enum import IntEnum
from pathlib import Path
from typing import Any

_HEX_COLOR_RE = re.compile(r"^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")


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
    accent_color: str = "#cba6f7"
    font_sans: str = "Inter"
    font_mono: str = "JetBrainsMono Nerd Font"
    reduced_motion: bool = False

    def validate(self) -> None:
        if not self.name.strip():
            raise ConfigValidationError("theme.name must not be empty")
        if not _HEX_COLOR_RE.match(self.accent_color):
            raise ConfigValidationError(
                f"theme.accent_color must be #RRGGBB or #RRGGBBAA, got {self.accent_color!r}"
            )
        if not self.font_sans.strip() or not self.font_mono.strip():
            raise ConfigValidationError("theme fonts must not be empty")


@dataclass(slots=True)
class PanelConfig:
    """Top bar layout and widget settings."""

    height: int = 38
    workspace_count: int = 10
    clock_format: str = "ddd dd MMM  HH:mm"
    show_ai_placeholder: bool = True

    def validate(self) -> None:
        if not 24 <= self.height <= 96:
            raise ConfigValidationError(f"panel.height must be in 24..96, got {self.height}")
        if not 1 <= self.workspace_count <= 10:
            raise ConfigValidationError(
                f"panel.workspace_count must be in 1..10, got {self.workspace_count}"
            )
        if not self.clock_format.strip():
            raise ConfigValidationError("panel.clock_format must not be empty")


@dataclass(slots=True)
class SafetyPolicyConfig:
    """Local-first and 4-tier execution policy constraints."""

    local_only: bool = True
    max_autonomous_tier: ActionTier = ActionTier.REVERSIBLE
    require_confirmation_from_tier: ActionTier = ActionTier.IMPACTFUL
    audit_log_enabled: bool = True

    def validate(self) -> None:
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
class ShellConfig:
    """Root validated configuration for ai-native-shell."""

    schema_version: int = 1
    theme: ThemeConfig = field(default_factory=ThemeConfig)
    panel: PanelConfig = field(default_factory=PanelConfig)
    safety: SafetyPolicyConfig = field(default_factory=SafetyPolicyConfig)

    def validate(self) -> None:
        if self.schema_version != 1:
            raise ConfigValidationError(
                f"Unsupported schema_version: {self.schema_version} (expected 1)"
            )
        self.theme.validate()
        self.panel.validate()
        self.safety.validate()

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ShellConfig:
        allowed_top = {"schema_version", "theme", "panel", "safety"}
        unknown = set(data.keys()) - allowed_top
        if unknown:
            raise ConfigValidationError(f"Unknown top-level config keys: {sorted(unknown)}")

        theme_raw = _expect_mapping(data.get("theme", {}), "theme")
        panel_raw = _expect_mapping(data.get("panel", {}), "panel")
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

        try:
            cfg = cls(
                schema_version=int(data.get("schema_version", 1)),
                theme=ThemeConfig(**theme_raw),
                panel=PanelConfig(**panel_raw),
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


def load_config(path: Path | None = None) -> ShellConfig:
    """Load and validate configuration from a TOML file, or return defaults."""
    if path is None:
        cfg = ShellConfig()
        cfg.validate()
        return cfg

    raw = tomllib.loads(path.read_text(encoding="utf-8"))
    return ShellConfig.from_dict(raw)
