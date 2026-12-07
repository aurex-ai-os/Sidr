"""Structured multi-step TaskPlanner with specialist routing and policy risk gates."""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

from ai_shell.config import ActionTier, AgentsConfig, ShellConfig

from ..security.broker import SafetyBroker
from .task_manager import StepStatus, TaskStep

VALID_SPECIALISTS: tuple[str, ...] = ("researcher", "coder", "organizer")

_NUMBERED_PREFIX_RE = re.compile(r"^\s*(?:\d+[.)]|[-*•])\s+")
_THEN_SPLIT_RE = re.compile(r"\s*(?:;|\band\s+then\b|\bthen\b|\bafter\s+that\b)\s*", re.I)

_CODER_HINT_RE = re.compile(
    r"\b(?:edit|write|create|patch|refactor|fix|implement|update|test|pytest|lint|"
    r"compile|build|code|module|script|function)\b",
    re.I,
)
_ORGANIZER_HINT_RE = re.compile(
    r"\b(?:organize|move|rename|sort|clean\s*up|archive|group|deduplicate|downloads|desktop)\b",
    re.I,
)
_RESEARCHER_HINT_RE = re.compile(
    r"\b(?:inspect|read|search|find|list|analyze|audit|check|summarize|diagnose|status|explain)\b",
    re.I,
)
_SHELL_HINT_RE = re.compile(
    r"\b(?:run\s+command|run\s+shell|pytest|ruff|mypy|git\s+status|git\s+diff|execute|move|mv)\b",
    re.I,
)
_EDIT_HINT_RE = re.compile(r"\b(?:edit|patch|replace|modify|update)\b", re.I)
_WRITE_HINT_RE = re.compile(r"\b(?:write|create|save\s+file|generate\s+file)\b", re.I)
_READ_HINT_RE = re.compile(r"\b(?:read|inspect|open|check\s+file|cat)\b", re.I)
_DIAG_HINT_RE = re.compile(r"\b(?:system\s+status|diagnostics|cpu|ram|disk|health\s+check)\b", re.I)
_PATH_TOKEN_RE = re.compile(r"(?:~/?|/|\./|\.\./)?[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)+")


@dataclass(slots=True)
class PlannedStep:
    """Single planned execution step prior to persistence into `TaskManager`."""

    step_index: int
    title: str
    specialist: str
    tool_hint: str
    risk_tier: int
    destructive: bool = False
    args: dict[str, Any] = field(default_factory=dict)

    def to_task_step(self, task_id: str = "") -> TaskStep:
        return TaskStep(
            step_id=f"{task_id}-s{self.step_index}" if task_id else f"s{self.step_index}",
            task_id=task_id,
            step_index=self.step_index,
            title=self.title,
            specialist=self.specialist,
            tool_hint=self.tool_hint,
            risk_tier=self.risk_tier,
            status=StepStatus.PENDING.value,
            args=dict(self.args),
            destructive=self.destructive,
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "step_index": self.step_index,
            "title": self.title,
            "specialist": self.specialist,
            "tool_hint": self.tool_hint,
            "risk_tier": self.risk_tier,
            "destructive": self.destructive,
            "args": dict(self.args),
        }


@dataclass(slots=True)
class TaskPlan:
    """Ordered multi-step plan produced by `TaskPlanner`."""

    goal: str
    title: str
    specialist: str
    project_root: str
    steps: list[PlannedStep]
    requires_plan_approval: bool
    max_risk_tier: int
    summary: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "goal": self.goal,
            "title": self.title,
            "specialist": self.specialist,
            "project_root": self.project_root,
            "requires_plan_approval": self.requires_plan_approval,
            "max_risk_tier": self.max_risk_tier,
            "summary": self.summary,
            "steps": [s.to_dict() for s in self.steps],
        }


def _split_clauses(goal: str) -> list[str]:
    lines = [
        _NUMBERED_PREFIX_RE.sub("", ln).strip()
        for ln in goal.splitlines()
        if ln.strip()
    ]
    clauses: list[str] = []
    for ln in lines:
        for part in _THEN_SPLIT_RE.split(ln):
            cleaned = part.strip(" \t\r\n,.")
            if cleaned:
                clauses.append(cleaned)
    return clauses if clauses else [goal.strip()]


def _infer_specialist(clause: str, preferred: str) -> str:
    pref = (preferred or "auto").strip().lower()
    if pref in VALID_SPECIALISTS:
        return pref
    if _ORGANIZER_HINT_RE.search(clause):
        return "organizer"
    if _CODER_HINT_RE.search(clause) and not _RESEARCHER_HINT_RE.match(clause):
        return "coder"
    return "researcher"


def _infer_tool_and_args(
    clause: str, specialist: str
) -> tuple[str, dict[str, Any], bool]:
    low = clause.lower()
    path_match = _PATH_TOKEN_RE.search(clause)
    path_arg = path_match.group(0) if path_match else ""

    if _DIAG_HINT_RE.search(low):
        return ("system_diagnostics", {}, False)
    if low.startswith("run command:") or low.startswith("run shell:"):
        cmd = clause.split(":", 1)[1].strip()
        return ("run_shell", {"command": cmd}, True)
    if specialist == "researcher":
        if path_arg:
            return ("read_file", {"path": path_arg}, False)
        return ("", {}, False)
    if _EDIT_HINT_RE.search(low) and specialist == "coder":
        args = {"path": path_arg} if path_arg else {}
        return ("edit_file", args, True)
    if _WRITE_HINT_RE.search(low) and specialist in ("coder", "organizer"):
        args = {"path": path_arg} if path_arg else {}
        return ("write_file", args, True)
    if _SHELL_HINT_RE.search(low) or (
        specialist == "organizer" and _ORGANIZER_HINT_RE.search(low)
    ):
        return ("run_shell", {"command": ""}, True)
    if _READ_HINT_RE.search(low) and path_arg:
        return ("read_file", {"path": path_arg}, False)
    if specialist == "coder" and path_arg:
        return ("read_file", {"path": path_arg}, False)
    return ("", {}, False)


class TaskPlanner:
    """Deterministic + policy-aware planner converting requests into `PlannedStep` plans."""

    def __init__(
        self,
        *,
        broker: SafetyBroker | None = None,
        config: ShellConfig | None = None,
    ) -> None:
        self.broker = broker
        self.config = config

    def _agents_cfg(self) -> AgentsConfig:
        if self.config is not None:
            return self.config.agents
        return AgentsConfig()

    def _classify_step_tier(
        self,
        tool_hint: str,
        args: dict[str, Any],
        specialist: str,
        destructive: bool,
    ) -> int:
        if self.broker is not None and tool_hint:
            try:
                if tool_hint in ("write_file", "edit_file", "read_file") and not args.get("path"):
                    return int(
                        ActionTier.READ_ONLY
                        if tool_hint == "read_file"
                        else ActionTier.REVERSIBLE
                    )
                if tool_hint == "run_shell" and not args.get("command"):
                    return int(ActionTier.IMPACTFUL)
                return int(self.broker.classify_tool(tool_hint, args))
            except Exception:
                pass
        if destructive or specialist == "organizer" and tool_hint in ("run_shell", "write_file"):
            return int(ActionTier.IMPACTFUL if tool_hint == "run_shell" else ActionTier.REVERSIBLE)
        return int(ActionTier.READ_ONLY)

    def plan(
        self,
        goal: str,
        *,
        title: str = "",
        specialist: str = "auto",
        project_root: str = "",
        explicit_steps: list[dict[str, Any]] | None = None,
        max_steps: int | None = None,
        require_plan_approval: bool | None = None,
    ) -> TaskPlan:
        goal_clean = str(goal or "").strip()
        if not goal_clean:
            raise ValueError("Cannot create plan for an empty goal")

        agents_cfg = self._agents_cfg()
        step_cap = min(50, max(1, int(max_steps or agents_cfg.max_steps_per_task)))
        approval_gate_enabled = (
            bool(require_plan_approval)
            if require_plan_approval is not None
            else bool(agents_cfg.require_plan_approval)
        )
        clean_title = (title or goal_clean.splitlines()[0]).strip()[:72]
        pref_spec = (specialist or "auto").strip().lower() or "auto"

        planned: list[PlannedStep] = []
        if explicit_steps:
            for idx, item in enumerate(explicit_steps[:step_cap]):
                st_title = str(item.get("title") or f"Step {idx + 1}").strip()
                st_spec = _infer_specialist(st_title, str(item.get("specialist") or pref_spec))
                st_tool = str(item.get("tool_hint") or "")
                raw_args = item.get("args")
                st_args = dict(raw_args) if isinstance(raw_args, dict) else {}
                st_destr = bool(
                    item.get(
                        "destructive",
                        st_tool in ("write_file", "edit_file", "run_shell"),
                    )
                )
                inferred_tier = self._classify_step_tier(
                    st_tool, st_args, st_spec, st_destr
                )
                requested_tier = item.get("risk_tier")
                # Never allow planner caller to downgrade SafetyBroker's risk tier
                final_tier = (
                    max(inferred_tier, int(requested_tier))
                    if requested_tier is not None
                    else inferred_tier
                )
                planned.append(
                    PlannedStep(
                        step_index=idx,
                        title=st_title,
                        specialist=st_spec,
                        tool_hint=st_tool,
                        risk_tier=final_tier,
                        destructive=st_destr or final_tier >= int(ActionTier.IMPACTFUL),
                        args=st_args,
                    )
                )
        else:
            clauses = _split_clauses(goal_clean)
            if (
                len(clauses) == 1
                and pref_spec in ("auto", "coder", "organizer")
                and (
                    _CODER_HINT_RE.search(clauses[0])
                    or _ORGANIZER_HINT_RE.search(clauses[0])
                )
            ):
                primary_spec = _infer_specialist(clauses[0], pref_spec)
                action_tool, action_args, action_destr = _infer_tool_and_args(
                    clauses[0], primary_spec
                )
                clauses_spec: list[tuple[str, str, str, dict[str, Any], bool]] = [
                    (
                        f"Inspect context & files for: {clauses[0][:56]}",
                        "researcher",
                        "read_file" if action_args.get("path") else "",
                        {"path": action_args["path"]} if action_args.get("path") else {},
                        False,
                    ),
                    (
                        clauses[0],
                        primary_spec,
                        action_tool,
                        action_args,
                        action_destr or True,
                    ),
                ]
            else:
                clauses_spec = []
                for cl in clauses[:step_cap]:
                    sp = _infer_specialist(cl, pref_spec)
                    tool_hint, step_args, destr = _infer_tool_and_args(cl, sp)
                    clauses_spec.append((cl, sp, tool_hint, step_args, destr))

            for idx, (st_title, st_spec, st_tool, st_args, st_destr) in enumerate(
                clauses_spec[:step_cap]
            ):
                tier = self._classify_step_tier(st_tool, st_args, st_spec, st_destr)
                planned.append(
                    PlannedStep(
                        step_index=idx,
                        title=st_title,
                        specialist=st_spec,
                        tool_hint=st_tool,
                        risk_tier=tier,
                        destructive=st_destr or tier >= int(ActionTier.IMPACTFUL),
                        args=st_args,
                    )
                )

        max_tier = max((s.risk_tier for s in planned), default=0)
        has_high_impact = any(
            s.risk_tier >= int(ActionTier.IMPACTFUL) or s.destructive for s in planned
        )
        needs_approval = bool(approval_gate_enabled and has_high_impact)

        dominant_spec = pref_spec
        if dominant_spec == "auto":
            specs_used = [s.specialist for s in planned]
            if "coder" in specs_used:
                dominant_spec = "coder"
            elif "organizer" in specs_used:
                dominant_spec = "organizer"
            else:
                dominant_spec = "researcher"

        summary = (
            f"{len(planned)} step(s) via [{dominant_spec}] "
            f"(max Tier {max_tier}, approval={'required' if needs_approval else 'auto'})"
        )
        return TaskPlan(
            goal=goal_clean,
            title=clean_title,
            specialist=dominant_spec,
            project_root=str(project_root or "").strip(),
            steps=planned,
            requires_plan_approval=needs_approval,
            max_risk_tier=max_tier,
            summary=summary,
        )

    @staticmethod
    def preview_plan(plan: TaskPlan) -> str:
        """Render a concise human-readable plan preview for CLI or approval cards."""
        lines = [
            f"Plan: {plan.title} ({plan.summary})",
            f"Requires Approval: {plan.requires_plan_approval}",
        ]
        for st in plan.steps:
            tool_part = f" tool={st.tool_hint}" if st.tool_hint else ""
            lines.append(
                f"  [{st.step_index}] ({st.specialist}, Tier {st.risk_tier}{tool_part}) {st.title}"
            )
        return "\n".join(lines)
