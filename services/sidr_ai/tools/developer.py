"""Developer Workspace tools (`code_eval`, workspace, Git, test runner, and code review)."""

from __future__ import annotations

import ast
import json
import math
from pathlib import Path
from typing import Any

from ai_shell.config import ActionTier

from ..developer import (
    check_git_operation_tier3_block,
    classify_dev_command,
    detect_workspace_context,
    git_branch_info,
    git_commit,
    git_create_branch,
    git_delete_branch,
    git_diff,
    git_status,
    resolve_confined_project_root,
    resolve_default_dev_command,
    resolve_repo_subpath,
    review_code_changes,
    run_project_command,
    validate_git_branch_name,
)
from .schemas import (
    CodeEvalArgs,
    DevCodeReviewArgs,
    DevGitBranchArgs,
    DevGitCommitArgs,
    DevGitDiffArgs,
    DevGitStatusArgs,
    DevRunTestsArgs,
    DevWorkspaceInfoArgs,
    ToolExecutionContext,
    ToolSpec,
)


def safe_code_mode_eval(expr: str) -> str:
    """Single-turn AST-checked Python evaluation capability for read-only math/data chaining."""
    tree = ast.parse(expr.strip(), mode="eval")
    allowed_nodes = (
        ast.Expression,
        ast.BinOp,
        ast.UnaryOp,
        ast.Call,
        ast.Constant,
        ast.Name,
        ast.List,
        ast.Tuple,
        ast.Dict,
        ast.Add,
        ast.Sub,
        ast.Mult,
        ast.Div,
        ast.FloorDiv,
        ast.Mod,
        ast.Pow,
        ast.USub,
        ast.UAdd,
        ast.ListComp,
        ast.GeneratorExp,
        ast.comprehension,
        ast.Load,
        ast.Store,
        ast.Compare,
        ast.Eq,
        ast.NotEq,
        ast.Lt,
        ast.LtE,
        ast.Gt,
        ast.GtE,
    )
    allowed_funcs: dict[str, Any] = {
        "len": len,
        "sum": sum,
        "min": min,
        "max": max,
        "round": round,
        "sorted": sorted,
        "abs": abs,
        "sqrt": math.sqrt,
    }
    for node in ast.walk(tree):
        if not isinstance(node, allowed_nodes):
            raise ValueError(f"Disallowed CodeMode AST node: {type(node).__name__}")
        if (
            isinstance(node, ast.Name)
            and node.id not in allowed_funcs
            and not node.id.startswith("_")
        ):
            continue
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and (
            not isinstance(node.func, ast.Name) or node.func.id not in allowed_funcs
        ):
            raise ValueError("Disallowed CodeMode function call")
    compiled = compile(tree, "<sidr-codemode>", "eval")
    result = eval(compiled, {"__builtins__": {}}, allowed_funcs)  # noqa: S307
    return repr(result)


def _handle_code_eval(args: dict[str, Any], _ctx: ToolExecutionContext) -> dict[str, Any]:
    val = safe_code_mode_eval(str(args["expression"]))
    return {"ok": True, "output": val}


def _resolve_ctx_root(args: dict[str, Any], ctx: ToolExecutionContext) -> Path:
    raw_root = str(args.get("project_root", "") or "").strip()
    return resolve_confined_project_root(
        raw_root or ctx.working_dir,
        path_policy=ctx.path_policy,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
    )


def _classify_root_scope(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier | None:
    """Return Tier 3 if `project_root` violates PathPolicy or `allowed_project_roots`."""
    try:
        _resolve_ctx_root(args, ctx)
        return None
    except (PermissionError, ValueError):
        return ActionTier.DESTRUCTIVE_PRIVILEGED
    except FileNotFoundError:
        return None


def _classify_dev_readonly(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    blocked = _classify_root_scope(args, ctx)
    if blocked is not None:
        return blocked
    return ActionTier.READ_ONLY


def _classify_dev_git_diff(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    blocked = _classify_root_scope(args, ctx)
    if blocked is not None:
        return blocked
    paths = list(args.get("paths") or [])
    if paths:
        try:
            root = _resolve_ctx_root(args, ctx)
            for p in paths:
                if str(p).strip():
                    resolve_repo_subpath(root, p, path_policy=ctx.path_policy, for_write=False)
        except (PermissionError, ValueError):
            return ActionTier.DESTRUCTIVE_PRIVILEGED
        except FileNotFoundError:
            return ActionTier.DESTRUCTIVE_PRIVILEGED
    return ActionTier.READ_ONLY


def _classify_dev_run_tests(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    blocked = _classify_root_scope(args, ctx)
    if blocked is not None:
        return blocked
    try:
        root = _resolve_ctx_root(args, ctx)
    except FileNotFoundError:
        return ActionTier.REVERSIBLE
    kind = str(args.get("kind", "auto") or "auto")
    cmd = str(args.get("command", "") or "").strip()
    if not cmd:
        cmd = resolve_default_dev_command(
            root,
            kind=kind if kind in ("auto", "test", "lint", "build") else "auto",  # type: ignore[arg-type]
            path_policy=ctx.path_policy,
        )
    if not cmd:
        return ActionTier.IMPACTFUL if kind == "build" else ActionTier.REVERSIBLE
    tier, block_reason = classify_dev_command(
        cmd, project_root=root, path_policy=ctx.path_policy, kind=kind
    )
    if block_reason is not None:
        return ActionTier.DESTRUCTIVE_PRIVILEGED
    return tier


def _classify_dev_git_branch(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    blocked = _classify_root_scope(args, ctx)
    if blocked is not None:
        return blocked
    action = str(args.get("action", "list") or "list").strip().lower()
    branch_name = str(args.get("branch_name", "") or "").strip()
    force = bool(args.get("force", False))

    if action == "list":
        return ActionTier.READ_ONLY
    if action == "delete":
        if check_git_operation_tier3_block(
            "delete_branch", branch_name=branch_name, force=force
        ) is not None:
            return ActionTier.DESTRUCTIVE_PRIVILEGED
        return ActionTier.IMPACTFUL
    if action == "create":
        if check_git_operation_tier3_block(
            "create_branch", branch_name=branch_name, force=force
        ) is not None:
            return ActionTier.DESTRUCTIVE_PRIVILEGED
        if branch_name:
            try:
                validate_git_branch_name(branch_name)
            except ValueError:
                return ActionTier.DESTRUCTIVE_PRIVILEGED
        return ActionTier.IMPACTFUL
    return ActionTier.DESTRUCTIVE_PRIVILEGED


def _classify_dev_git_commit(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    blocked = _classify_root_scope(args, ctx)
    if blocked is not None:
        return blocked
    force = bool(args.get("force", False))
    amend = bool(args.get("amend", False))
    if check_git_operation_tier3_block("commit", force=force, amend=amend) is not None:
        return ActionTier.DESTRUCTIVE_PRIVILEGED
    stage_paths = list(args.get("stage_paths") or [])
    if stage_paths:
        try:
            root = _resolve_ctx_root(args, ctx)
            for p in stage_paths:
                if str(p).strip():
                    resolve_repo_subpath(root, p, path_policy=ctx.path_policy, for_write=False)
        except (PermissionError, ValueError):
            return ActionTier.DESTRUCTIVE_PRIVILEGED
        except FileNotFoundError:
            return ActionTier.IMPACTFUL
    return ActionTier.IMPACTFUL


def _handle_dev_workspace_info(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    info = detect_workspace_context(
        str(args.get("project_root", "") or "").strip() or ctx.working_dir,
        path_policy=ctx.path_policy,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
        max_files=int(args.get("max_files", 80)),
    )
    payload = info.to_dict()
    return {
        "ok": True,
        "workspace": payload,
        "output": json.dumps(payload, ensure_ascii=False, indent=2),
    }


def _handle_dev_git_status(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    return git_status(
        str(args.get("project_root", "") or "").strip() or ctx.working_dir,
        path_policy=ctx.path_policy,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
        extra_secrets=ctx.extra_secrets,
        max_entries=int(args.get("max_entries", 200)),
    )


def _handle_dev_git_diff(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    return git_diff(
        str(args.get("project_root", "") or "").strip() or ctx.working_dir,
        staged=bool(args.get("staged", False)),
        base_ref=str(args.get("base_ref", "") or ""),
        target=str(args.get("target", "") or ""),
        paths=list(args.get("paths") or []),
        max_chars=int(args.get("max_chars", 16000)),
        path_policy=ctx.path_policy,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
        extra_secrets=ctx.extra_secrets,
    )


def _handle_dev_run_tests(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    kind_val = str(args.get("kind", "auto") or "auto")
    return run_project_command(
        str(args.get("project_root", "") or "").strip() or ctx.working_dir,
        kind=kind_val if kind_val in ("auto", "test", "lint", "build") else "auto",  # type: ignore[arg-type]
        command=str(args.get("command", "") or ""),
        timeout_s=float(args.get("timeout_s", 30.0)),
        path_policy=ctx.path_policy,
        shell_executor=ctx.shell_executor,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
        extra_secrets=ctx.extra_secrets,
        cancel_check=ctx.is_emergency_stopped,
    )


def _handle_dev_code_review(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    include_visual = bool(args.get("include_visual", False) or args.get("emit_visual", False))
    report = review_code_changes(
        str(args.get("project_root", "") or "").strip() or ctx.working_dir,
        staged=bool(args.get("staged", False)),
        base_ref=str(args.get("base_ref", "") or ""),
        include_visual=include_visual,
        path_policy=ctx.path_policy,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
        extra_secrets=ctx.extra_secrets,
    )
    if (
        bool(args.get("emit_visual", False))
        and report.visual_payload is not None
        and ctx.emit_event
    ):
        vis = report.visual_payload
        ctx.emit_event(
            "visual.rendered",
            visual_id=vis.visual_id,
            title=vis.title,
            summary=vis.summary,
            alt_text=vis.alt_text,
            fallback_markdown=vis.fallback_markdown,
            visual=vis.model_dump(),
        )
    return report.to_dict()


def _handle_dev_git_branch(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    action = str(args.get("action", "list") or "list").strip().lower()
    root_arg = str(args.get("project_root", "") or "").strip() or ctx.working_dir
    if action == "list":
        return git_branch_info(
            root_arg,
            path_policy=ctx.path_policy,
            working_dir=ctx.working_dir,
            allowed_project_roots=ctx.allowed_project_roots,
        )
    if action == "create":
        return git_create_branch(
            root_arg,
            str(args.get("branch_name", "") or ""),
            start_point=str(args.get("start_point", "") or ""),
            checkout=bool(args.get("checkout", True)),
            force=bool(args.get("force", False)),
            path_policy=ctx.path_policy,
            working_dir=ctx.working_dir,
            allowed_project_roots=ctx.allowed_project_roots,
        )
    if action == "delete":
        return git_delete_branch(
            root_arg,
            str(args.get("branch_name", "") or ""),
            force=bool(args.get("force", False)),
            path_policy=ctx.path_policy,
            working_dir=ctx.working_dir,
            allowed_project_roots=ctx.allowed_project_roots,
        )
    raise ValueError(f"Unsupported dev_git_branch action: {action}")


def _handle_dev_git_commit(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    return git_commit(
        str(args.get("project_root", "") or "").strip() or ctx.working_dir,
        str(args.get("message", "") or ""),
        stage_paths=list(args.get("stage_paths") or []),
        stage_all=bool(args.get("stage_all", False)),
        force=bool(args.get("force", False)),
        amend=bool(args.get("amend", False)),
        path_policy=ctx.path_policy,
        working_dir=ctx.working_dir,
        allowed_project_roots=ctx.allowed_project_roots,
        extra_secrets=ctx.extra_secrets,
    )


DEVELOPER_TOOLS: tuple[ToolSpec, ...] = (
    ToolSpec(
        name="code_eval",
        description="Evaluate a safe pure-Python math/list expression (Tier 0).",
        category="developer",
        parameters_model=CodeEvalArgs,
        default_tier=ActionTier.READ_ONLY,
        handler=_handle_code_eval,
        read_only=True,
    ),
    ToolSpec(
        name="dev_workspace_info",
        description=(
            "Discover project root, languages, test/build toolchains & safe files (Tier 0)."
        ),
        category="developer",
        parameters_model=DevWorkspaceInfoArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=_classify_dev_readonly,
        handler=_handle_dev_workspace_info,
        read_only=True,
    ),
    ToolSpec(
        name="dev_git_status",
        description=(
            "Inspect scoped repository branch, staged, unstaged & untracked files (Tier 0)."
        ),
        category="developer",
        parameters_model=DevGitStatusArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=_classify_dev_readonly,
        handler=_handle_dev_git_status,
        read_only=True,
    ),
    ToolSpec(
        name="dev_git_diff",
        description=(
            "Inspect scrubbed git diff with PathPolicy filtering & untrusted boundaries (Tier 0)."
        ),
        category="developer",
        parameters_model=DevGitDiffArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=_classify_dev_git_diff,
        handler=_handle_dev_git_diff,
        read_only=True,
    ),
    ToolSpec(
        name="dev_run_tests",
        description=(
            "Run project test, lint, or build command via SandboxedShellExecutor (Tier 1/2)."
        ),
        category="developer",
        parameters_model=DevRunTestsArgs,
        default_tier=ActionTier.REVERSIBLE,
        risk_classifier=_classify_dev_run_tests,
        handler=_handle_dev_run_tests,
        read_only=False,
    ),
    ToolSpec(
        name="dev_code_review",
        description=(
            "Analyze diff for risks, secret leaks, missing tests & visual checklist (Tier 0)."
        ),
        category="developer",
        parameters_model=DevCodeReviewArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=_classify_dev_readonly,
        handler=_handle_dev_code_review,
        read_only=True,
    ),
    ToolSpec(
        name="dev_git_branch",
        description=(
            "List branches (Tier 0) or create/delete branches via Tier 2 approval "
            "(Tier 3 blocks force)."
        ),
        category="developer",
        parameters_model=DevGitBranchArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_dev_git_branch,
        handler=_handle_dev_git_branch,
        read_only=False,
    ),
    ToolSpec(
        name="dev_git_commit",
        description=(
            "Stage safe repo changes and commit after Tier 2 diff-preview approval."
        ),
        category="developer",
        parameters_model=DevGitCommitArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_dev_git_commit,
        handler=_handle_dev_git_commit,
        read_only=False,
    ),
)
