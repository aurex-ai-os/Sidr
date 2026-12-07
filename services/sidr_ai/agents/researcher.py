"""Read-only Researcher background specialist agent."""

from __future__ import annotations

from pathlib import Path

from ai_shell.config import ActionTier

from ..runtime.task_manager import TaskRecord, TaskStep
from .base import AgentStepResult, ScopedAgentBroker, SpecialistAgent, SpecialistProfile

RESEARCHER_PROFILE = SpecialistProfile(
    name="researcher",
    display_name="Researcher",
    system_instructions=(
        "Inspect files, search indexed local documents, conduct SSRF-safe web research "
        "when policy permits, run read-only diagnostics, evaluate read-only expressions, "
        "and gather desktop context concisely. Never modify files or run mutating commands."
    ),
    allowed_tools=frozenset(
        {
            "read_file",
            "system_diagnostics",
            "code_eval",
            "desktop_context",
            "web_search",
            "fetch_webpage",
            "research_topic",
            "search_documents",
        }
    ),
    read_only_only=True,
    requires_project_root=False,
    max_tool_tier=ActionTier.READ_ONLY,
    include_user_memory=False,
)


class ResearcherAgent(SpecialistAgent):
    """Strictly read-only researcher specialist."""

    profile = RESEARCHER_PROFILE

    async def _run_offline_fallback(
        self,
        task: TaskRecord,
        step: TaskStep,
        *,
        scoped_broker: ScopedAgentBroker,
        prior_results: list[str],
    ) -> AgentStepResult:
        del prior_results
        root_err = scoped_broker._validate_project_root_policy()
        if root_err is not None:
            return AgentStepResult(ok=False, error=root_err, blocked=True)

        target_dir = scoped_broker.project_root or scoped_broker.working_dir
        if target_dir.is_dir():
            entries = sorted(
                p.name + ("/" if p.is_dir() else "")
                for p in target_dir.iterdir()
                if not p.name.startswith(".")
            )[:25]
            return AgentStepResult(
                ok=True,
                output=(
                    f"[researcher] Inspected {Path(target_dir)}: "
                    + (", ".join(entries) if entries else "(empty)")
                ),
            )
        return AgentStepResult(
            ok=True,
            output=f"[researcher] Summarized read-only step: {step.title} ({task.goal[:60]})",
        )
