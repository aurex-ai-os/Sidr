"""Smoke tests for ai-native-shell config schema validation."""

from __future__ import annotations

from pathlib import Path

import pytest

from ai_shell.config import (
    ActionTier,
    ConfigValidationError,
    ShellConfig,
    load_config,
)


def test_default_config_validates() -> None:
    cfg = load_config()
    assert cfg.schema_version == 1
    assert cfg.theme.accent_color == "#cba6f7"
    assert cfg.panel.workspace_count == 10
    assert cfg.safety.local_only is True
    assert cfg.safety.max_autonomous_tier == ActionTier.REVERSIBLE
    assert cfg.safety.require_confirmation_from_tier == ActionTier.IMPACTFUL


def test_load_valid_toml(tmp_path: Path) -> None:
    cfg_file = tmp_path / "shell.toml"
    cfg_file.write_text(
        """
schema_version = 1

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
