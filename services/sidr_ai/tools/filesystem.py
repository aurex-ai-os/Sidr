"""Canonical filesystem tools (`read_file`, `write_file`, `edit_file`) with snapshots."""

from __future__ import annotations

import difflib
import os
from pathlib import Path
from typing import Any

from ai_shell.config import ActionTier

from .schemas import EditFileArgs, ReadFileArgs, ToolExecutionContext, ToolSpec, WriteFileArgs


def build_unified_diff(
    target_path: Path,
    new_content: str = "",
    *,
    replace_target: str = "",
    replacement: str = "",
    max_lines: int = 40,
) -> str:
    """Produce a compact unified diff preview (+ / - lines) for the Dock Approval Card."""
    resolved = target_path.expanduser().resolve(strict=False)
    old_lines: list[str] = []
    if resolved.is_file():
        try:
            old_text = resolved.read_text(encoding="utf-8", errors="replace")
            old_lines = old_text.splitlines()
        except OSError:
            old_lines = []
    else:
        old_text = ""

    if replace_target:
        new_text = old_text.replace(replace_target, replacement, 1) if old_text else replacement
    else:
        new_text = new_content

    new_lines = new_text.splitlines()
    diff = list(
        difflib.unified_diff(
            old_lines,
            new_lines,
            fromfile=f"a/{resolved.name}",
            tofile=f"b/{resolved.name}",
            n=2,
            lineterm="",
        )
    )
    if not diff:
        return "\n".join(f"+ {ln}" for ln in new_lines[:max_lines])
    return "\n".join(diff[:max_lines])


def _classify_read(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    raw_path = str(args.get("path", "")).strip()
    if not raw_path:
        return ActionTier.IMPACTFUL
    try:
        tier, _ = ctx.path_policy.classify_file_access(
            raw_path, mode="read", working_dir=ctx.working_dir
        )
        return tier
    except (ValueError, PermissionError):
        return ActionTier.DESTRUCTIVE_PRIVILEGED


def _classify_write(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    raw_path = str(args.get("path", "")).strip()
    if not raw_path:
        return ActionTier.DESTRUCTIVE_PRIVILEGED
    try:
        tier, _ = ctx.path_policy.classify_file_access(
            raw_path, mode="write", working_dir=ctx.working_dir
        )
        return tier
    except (ValueError, PermissionError):
        return ActionTier.DESTRUCTIVE_PRIVILEGED


def _handle_read_file(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    res = ctx.path_policy.resolve_path(str(args["path"]), working_dir=ctx.working_dir)
    if res.is_blocked_for_read:
        raise PermissionError(f"Tier 3 blocked read of sensitive/protected path: {res.canonical}")
    p = res.canonical
    if not p.is_file():
        return {"ok": False, "output": f"File not found: {p}", "path": str(p)}
    txt = p.read_text(encoding="utf-8", errors="replace")[:16000]
    return {"ok": True, "output": txt, "path": str(p)}


def _handle_write_file(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    res = ctx.path_policy.resolve_path(str(args["path"]), working_dir=ctx.working_dir)
    if res.is_blocked_for_write:
        raise PermissionError(f"Tier 3 blocked write to protected path: {res.canonical}")
    p = res.canonical
    content = str(args["content"])
    snap = ctx.create_snapshot(p)
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_name(p.name + ".sidr-tmp")
    tmp.write_text(content, encoding="utf-8")
    os.replace(tmp, p)
    return {
        "ok": True,
        "output": f"Wrote {len(content)} chars to {p}",
        "snapshot": str(snap) if snap else "",
        "path": str(p),
    }


def _handle_edit_file(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    res = ctx.path_policy.resolve_path(str(args["path"]), working_dir=ctx.working_dir)
    if res.is_blocked_for_write:
        raise PermissionError(f"Tier 3 blocked edit of protected path: {res.canonical}")
    p = res.canonical
    if not p.is_file():
        return {"ok": False, "output": f"File not found: {p}", "path": str(p)}
    target_str = str(args["target"])
    replacement = str(args["replacement"])
    raw = p.read_text(encoding="utf-8")
    if target_str not in raw:
        return {"ok": False, "output": "Target text not found in file", "path": str(p)}
    snap = ctx.create_snapshot(p)
    updated = raw.replace(target_str, replacement, 1)
    tmp = p.with_name(p.name + ".sidr-tmp")
    tmp.write_text(updated, encoding="utf-8")
    os.replace(tmp, p)
    return {
        "ok": True,
        "output": f"Edited {p}",
        "snapshot": str(snap) if snap else "",
        "path": str(p),
    }


FILESYSTEM_TOOLS: tuple[ToolSpec, ...] = (
    ToolSpec(
        name="read_file",
        description="Read a UTF-8 file up to 16 KB (canonical path checked).",
        category="filesystem",
        parameters_model=ReadFileArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=_classify_read,
        handler=_handle_read_file,
        read_only=True,
    ),
    ToolSpec(
        name="write_file",
        description="Write content to a file with atomic backup snapshot (Tier 2/3 enforced).",
        category="filesystem",
        parameters_model=WriteFileArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_write,
        handler=_handle_write_file,
        read_only=False,
    ),
    ToolSpec(
        name="edit_file",
        description="Replace a target substring in a file with atomic backup snapshot.",
        category="filesystem",
        parameters_model=EditFileArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_write,
        handler=_handle_edit_file,
        read_only=False,
    ),
)
