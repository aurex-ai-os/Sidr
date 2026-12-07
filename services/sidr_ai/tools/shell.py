"""Sandboxed `run_shell` tool definition integrated with structured inspection."""

from __future__ import annotations

from typing import Any

from ai_shell.config import ActionTier
from sidr_ai.security.sandbox import inspect_shell_command

from .schemas import RunShellArgs, ToolExecutionContext, ToolSpec


def _classify_shell(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    cmd = str(args.get("command", ""))
    return inspect_shell_command(
        cmd, path_policy=ctx.path_policy, working_dir=ctx.working_dir
    ).tier


def _handle_run_shell(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cmd = str(args["command"]).strip()
    inspection = inspect_shell_command(
        cmd, path_policy=ctx.path_policy, working_dir=ctx.working_dir
    )
    if inspection.blocked_reason:
        raise PermissionError(inspection.blocked_reason)
    res = ctx.shell_executor.run(cmd, working_dir=ctx.working_dir)
    return {
        "ok": res.ok,
        "output": res.output,
        "returncode": res.returncode,
        "backend": res.backend,
        "fallback_reason": res.fallback_reason,
        "command": cmd,
    }


SHELL_TOOLS: tuple[ToolSpec, ...] = (
    ToolSpec(
        name="run_shell",
        description="Execute a shell command subject to structured 4-tier safety & sandboxing.",
        category="shell",
        parameters_model=RunShellArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_shell,
        handler=_handle_run_shell,
        read_only=False,
    ),
)
