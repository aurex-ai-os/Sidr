"""Project-root-scoped Coder background specialist agent."""

from __future__ import annotations

import json
from typing import Any

from ai_shell.config import ActionTier

from ..runtime.task_manager import TaskRecord, TaskStep
from .base import AgentStepResult, ScopedAgentBroker, SpecialistAgent, SpecialistProfile

CODER_PROFILE = SpecialistProfile(
    name="coder",
    display_name="Coder",
    system_instructions=(
        "Implement, edit, inspect git diffs, run sandboxed tests, review changes, and verify code "
        "strictly inside the assigned project_root. Present reviewable diff previews before "
        "committing or mutating branches, respect 4-tier SafetyBroker approvals, and never access "
        "files outside project_root."
    ),
    allowed_tools=frozenset(
        {
            "read_file",
            "write_file",
            "edit_file",
            "code_eval",
            "run_shell",
            "dev_workspace_info",
            "dev_git_status",
            "dev_git_diff",
            "dev_run_tests",
            "dev_code_review",
            "dev_git_branch",
            "dev_git_commit",
        }
    ),
    read_only_only=False,
    requires_project_root=True,
    max_tool_tier=ActionTier.IMPACTFUL,
    approval_required_tools=frozenset({"dev_git_branch", "dev_git_commit"}),
    include_user_memory=False,
)


class CoderAgent(SpecialistAgent):
    """Code editor, reviewer, Git workflow & test runner strictly confined to `project_root`."""

    profile = CODER_PROFILE

    async def _run_offline_fallback(
        self,
        task: TaskRecord,
        step: TaskStep,
        *,
        scoped_broker: ScopedAgentBroker,
        prior_results: list[str],
    ) -> AgentStepResult:
        del task, prior_results
        root_err = scoped_broker._validate_project_root_policy()
        if root_err is not None:
            return AgentStepResult(ok=False, error=root_err, blocked=True)

        assert scoped_broker.project_root is not None
        root_str = str(scoped_broker.project_root)
        low_title = step.title.lower()

        ws_res = scoped_broker.execute_tool(
            "dev_workspace_info", {"project_root": root_str}, preapproved=True
        )
        if ws_res.get("blocked") or not ws_res.get("ok"):
            return AgentStepResult(
                ok=False,
                error=str(ws_res.get("output") or "Workspace inspection failed"),
                blocked=bool(ws_res.get("blocked")),
                tool_used="dev_workspace_info",
            )

        ws_info: dict[str, Any] = dict(ws_res.get("workspace") or {})
        parts: list[str] = [
            f"[coder] Verified scoped step in {scoped_broker.project_root}: {step.title}",
            f"Toolchains: {', '.join(ws_info.get('toolchains', [])) or 'none'}",
        ]

        if ws_info.get("is_git_repo"):
            if any(k in low_title for k in ("review", "diff", "audit")):
                rev = scoped_broker.execute_tool(
                    "dev_code_review",
                    {"project_root": root_str, "include_visual": True},
                    preapproved=True,
                )
                if rev.get("ok"):
                    parts.append(str(rev.get("summary") or "Code review completed"))
            else:
                st = scoped_broker.execute_tool(
                    "dev_git_status", {"project_root": root_str}, preapproved=True
                )
                if st.get("ok"):
                    parts.append(str(st.get("summary") or "Git inspected"))

        if any(k in low_title for k in ("test", "pytest", "lint")) and ws_info.get("test_commands"):
            test_res = scoped_broker.execute_tool(
                "dev_run_tests",
                {"project_root": root_str, "kind": "test"},
            )
            if test_res.get("deferred"):
                req = test_res["request"]
                return AgentStepResult(
                    ok=True,
                    deferred=True,
                    request_id=req.request_id,
                    output=f"Approval queued ({req.request_id}): {req.summary}",
                    tool_used="dev_run_tests",
                )
            if not test_res.get("ok"):
                err_msg = (
                    test_res.get("failure_summary")
                    or test_res.get("output")
                    or "Tests failed"
                )
                return AgentStepResult(
                    ok=False,
                    error=str(err_msg),
                    tool_used="dev_run_tests",
                    metadata={"test_result": test_res},
                )
            parts.append(str(test_res.get("summary") or "Tests passed"))

        return AgentStepResult(
            ok=True,
            output=" | ".join(parts),
            metadata={"workspace": json.loads(json.dumps(ws_info, default=str))},
        )
