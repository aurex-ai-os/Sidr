"""Read-only analysis + approval-gated file organization specialist agent."""

from __future__ import annotations

from ai_shell.config import ActionTier

from ..runtime.task_manager import TaskRecord, TaskStep
from .base import AgentStepResult, ScopedAgentBroker, SpecialistAgent, SpecialistProfile

ORGANIZER_PROFILE = SpecialistProfile(
    name="organizer",
    display_name="Organizer",
    system_instructions=(
        "Analyze folders read-only first, propose clean file organization plans, "
        "and require explicit human approval before moving or writing any files."
    ),
    allowed_tools=frozenset(
        {"read_file", "system_diagnostics", "code_eval", "run_shell", "write_file"}
    ),
    read_only_only=False,
    requires_project_root=False,
    max_tool_tier=ActionTier.IMPACTFUL,
    approval_required_tools=frozenset({"run_shell", "write_file"}),
    include_user_memory=False,
)


class OrganizerAgent(SpecialistAgent):
    """Directory analyst with mandatory approval gates on file moves/writes."""

    profile = ORGANIZER_PROFILE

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
        target_dir = scoped_broker.project_root or scoped_broker.working_dir
        count = len(list(target_dir.iterdir())) if target_dir.is_dir() else 0
        return AgentStepResult(
            ok=True,
            output=(
                f"[organizer] Read-only inventory of {target_dir} ({count} items) "
                f"for '{step.title}'"
            ),
        )
