"""System diagnostics tool (`system_diagnostics`) definition."""

from __future__ import annotations

import json
from typing import Any

from ai_shell.config import ActionTier

from .schemas import SystemDiagnosticsArgs, ToolExecutionContext, ToolSpec


def _handle_system_diagnostics(_args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    diag = ctx.collect_diagnostics()
    return {"ok": True, "output": json.dumps(diag, ensure_ascii=False)}


SYSTEM_TOOLS: tuple[ToolSpec, ...] = (
    ToolSpec(
        name="system_diagnostics",
        description="Collect Tier-0 CPU, memory, uptime, disk, GPU and Hyprland telemetry.",
        category="system",
        parameters_model=SystemDiagnosticsArgs,
        default_tier=ActionTier.READ_ONLY,
        handler=_handle_system_diagnostics,
        read_only=True,
    ),
)
