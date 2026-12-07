"""Bounded async BackgroundAgentManager with EmergencyStopLatch & clean cancellation."""

from __future__ import annotations

import asyncio
from collections.abc import Callable, Sequence
from typing import Any

from ai_shell.config import AgentsConfig, ShellConfig

from ..events import emit_event
from ..runtime.planner import TaskPlan, TaskPlanner
from ..runtime.task_manager import (
    TERMINAL_TASK_STATES,
    StepStatus,
    TaskManager,
    TaskRecord,
    TaskState,
)
from ..security.broker import SafetyBroker
from .base import (
    ScopedAgentBroker,
    SpecialistAgent,
    TrackedProcessRegistry,
)
from .coder import CoderAgent
from .organizer import OrganizerAgent
from .researcher import ResearcherAgent

SPECIALIST_REGISTRY: dict[str, type[SpecialistAgent]] = {
    "researcher": ResearcherAgent,
    "coder": CoderAgent,
    "organizer": OrganizerAgent,
}


def get_specialist_agent(name: str) -> SpecialistAgent:
    norm = (name or "researcher").strip().lower()
    cls = SPECIALIST_REGISTRY.get(norm, ResearcherAgent)
    return cls()


class BackgroundAgentManager:
    """Async multi-agent task coordinator bounded by `AgentsConfig.max_concurrent`."""

    def __init__(
        self,
        *,
        broker: SafetyBroker,
        task_manager: TaskManager,
        planner: TaskPlanner | None = None,
        config: ShellConfig | None = None,
        runner: Any = None,
        emit_fn: Callable[..., dict[str, Any]] | None = None,
        emit_stdout: bool = False,
    ) -> None:
        self.broker = broker
        self.task_manager = task_manager
        self.config = config if config is not None else broker.config
        self.planner = planner or TaskPlanner(broker=broker, config=self.config)
        self.runner = runner
        self.process_registry = TrackedProcessRegistry()
        self._emit_stdout = emit_stdout
        self._custom_emit = emit_fn

        self._agents_cfg = self.config.agents if self.config is not None else AgentsConfig()
        self.max_concurrent = max(1, min(8, int(self._agents_cfg.max_concurrent)))

        self._lock: asyncio.Lock | None = None
        self._semaphore: asyncio.Semaphore | None = None
        self._active_task_ids: set[str] = set()
        self._active_workers: dict[str, asyncio.Task[TaskRecord]] = {}
        self._cancelled_ids: set[str] = set()
        self._paused_ids: set[str] = set()
        self.peak_concurrent: int = 0
        self.current_concurrent: int = 0

    def _ensure_async_primitives(self) -> tuple[asyncio.Semaphore, asyncio.Lock]:
        if self._semaphore is None:
            self._semaphore = asyncio.Semaphore(self.max_concurrent)
        if self._lock is None:
            self._lock = asyncio.Lock()
        return self._semaphore, self._lock

    def emit(self, event_type: str, **payload: Any) -> dict[str, Any]:
        if self._custom_emit is not None:
            return self._custom_emit(event_type, **payload)
        if self._emit_stdout:
            return emit_event(event_type, **payload)
        return {"type": event_type, **payload}

    def _emit_task_progress(
        self, task: TaskRecord, *, step_index: int = 0, step_title: str = "", detail: str = ""
    ) -> None:
        self.emit(
            "agent.progress",
            task_id=task.task_id,
            title=task.title,
            status=task.status,
            specialist=task.specialist,
            step_index=step_index,
            step_title=step_title,
            completed_steps=task.completed_steps_count,
            total_steps=task.total_steps_count,
            detail=detail,
        )

    def plan_task(
        self,
        goal: str,
        *,
        title: str = "",
        specialist: str = "auto",
        project_root: str = "",
        explicit_steps: list[dict[str, Any]] | None = None,
        auto_approve_plan: bool = False,
        require_plan_approval: bool | None = None,
    ) -> tuple[TaskRecord, TaskPlan]:
        if not self._agents_cfg.enabled:
            raise PermissionError("Background agents are disabled (agents.enabled=false).")
        self.broker.ensure_not_stopped()

        task = self.task_manager.create_task(
            goal,
            title=title,
            specialist=specialist,
            project_root=project_root,
            status=TaskState.PLANNING,
        )
        plan = self.planner.plan(
            goal,
            title=task.title,
            specialist=specialist,
            project_root=project_root,
            explicit_steps=explicit_steps,
            max_steps=self._agents_cfg.max_steps_per_task,
            require_plan_approval=require_plan_approval,
        )
        needs_approval = bool(plan.requires_plan_approval and not auto_approve_plan)
        step_models = [s.to_task_step(task.task_id) for s in plan.steps]
        updated = self.task_manager.set_plan(
            task.task_id,
            step_models,
            requires_plan_approval=needs_approval,
            summary=plan.summary,
        )
        if auto_approve_plan and updated.status == TaskState.AWAITING_PLAN_APPROVAL.value:
            updated = self.task_manager.approve_plan(updated.task_id)

        self.emit(
            "agent.plan.created",
            task_id=updated.task_id,
            title=updated.title,
            specialist=updated.specialist,
            status=updated.status,
            requires_approval=needs_approval,
            total_steps=updated.total_steps_count,
            summary=updated.summary,
            steps=[s.to_dict() for s in updated.steps],
        )
        return (updated, plan)

    def _build_scoped_broker(
        self, task: TaskRecord, specialist_name: str
    ) -> ScopedAgentBroker:
        agent = get_specialist_agent(specialist_name)
        return ScopedAgentBroker(
            self.broker,
            profile=agent.profile,
            task_id=task.task_id,
            project_root=task.project_root,
            allowed_project_roots=tuple(self._agents_cfg.allowed_project_roots),
            process_registry=self.process_registry,
            cancel_check=lambda: self._is_halted(task.task_id),
        )

    def _is_halted(self, task_id: str) -> bool:
        return (
            self.broker.is_emergency_stopped()
            or task_id in self._cancelled_ids
            or task_id in self._paused_ids
        )

    async def execute_task(
        self,
        task_id: str,
        *,
        model_override: Any = None,
        step_timeout_s: float = 45.0,
    ) -> TaskRecord:
        if not self._agents_cfg.enabled:
            raise PermissionError("Background agents are disabled (agents.enabled=false).")

        task = self.task_manager.get_task(task_id)
        if task is None:
            raise KeyError(f"Unknown task_id: {task_id}")
        if task.status in TERMINAL_TASK_STATES:
            return task
        if task.requires_plan_approval and not task.plan_approved:
            return task

        if self.broker.is_emergency_stopped():
            st = self.broker.emergency_stop_status()
            reason = f"Emergency stop active: {st.get('reason', 'stopped')}"
            cancelled = self.task_manager.cancel_task(task_id, reason=reason)
            self.emit("agent.cancelled", task_id=task_id, title=cancelled.title, reason=reason)
            return cancelled

        max_steps = self._agents_cfg.max_steps_per_task
        if len(task.steps) > max_steps:
            err = f"Task exceeds max_steps_per_task budget ({len(task.steps)} > {max_steps})"
            failed = self.task_manager.transition_task(task_id, TaskState.FAILED, error=err)
            self.emit("agent.failed", task_id=task_id, title=failed.title, error=err)
            return failed

        sem, lock = self._ensure_async_primitives()
        async with sem:
            async with lock:
                self._active_task_ids.add(task_id)
                self.current_concurrent = len(self._active_task_ids)
                if self.current_concurrent > self.peak_concurrent:
                    self.peak_concurrent = self.current_concurrent

            try:
                loaded_task = self.task_manager.get_task(task_id)
                assert loaded_task is not None
                cur_task = loaded_task
                if cur_task.status in (
                    TaskState.PAUSED.value,
                    TaskState.RETRYING.value,
                    TaskState.AWAITING_TOOL_APPROVAL.value,
                ):
                    cur_task = self.task_manager.resume_task(task_id)

                prior_results = [
                    st.result
                    for st in cur_task.steps
                    if st.status == StepStatus.COMPLETED.value and st.result
                ]

                for step in cur_task.steps:
                    # Skip already COMPLETED checkpoints so retries/resumes keep prior work
                    if step.status == StepStatus.COMPLETED.value:
                        continue

                    if self.broker.is_emergency_stopped():
                        return self._abort_task_sync(
                            task_id,
                            reason="Halted immediately by EmergencyStopLatch",
                        )
                    if task_id in self._cancelled_ids:
                        return self._abort_task_sync(task_id, reason="Cancelled by user")
                    if task_id in self._paused_ids:
                        return self.task_manager.pause_task(task_id, reason="Paused by user")

                    running_step = self.task_manager.start_step(task_id, step.step_index)
                    latest_task = self.task_manager.get_task(task_id)
                    assert latest_task is not None
                    self._emit_task_progress(
                        latest_task,
                        step_index=running_step.step_index,
                        step_title=running_step.title,
                        detail=(
                            f"Running step {running_step.step_index + 1}/"
                            f"{latest_task.total_steps_count}"
                        ),
                    )

                    specialist_agent = get_specialist_agent(running_step.specialist)
                    scoped_broker = self._build_scoped_broker(latest_task, running_step.specialist)

                    try:
                        outcome = await asyncio.wait_for(
                            specialist_agent.execute_step(
                                latest_task,
                                running_step,
                                scoped_broker=scoped_broker,
                                prior_results=prior_results,
                                cancel_check=lambda: self._is_halted(task_id),
                                runner=self.runner,
                                model_override=model_override,
                            ),
                            timeout=max(0.5, float(step_timeout_s)),
                        )
                    except TimeoutError:
                        self.process_registry.terminate_task_processes(task_id)
                        err_to = f"Step {running_step.step_index} timed out after {step_timeout_s}s"
                        self.task_manager.fail_step(task_id, running_step.step_index, err_to)
                        timed_out_task = self.task_manager.get_task(task_id)
                        assert timed_out_task is not None
                        self.emit(
                            "agent.failed",
                            task_id=task_id,
                            title=timed_out_task.title,
                            error=err_to,
                            step_index=running_step.step_index,
                        )
                        return timed_out_task
                    except asyncio.CancelledError:
                        self.process_registry.terminate_task_processes(task_id)
                        cancelled_t = self.task_manager.cancel_task(
                            task_id, reason="Async worker cancelled"
                        )
                        self.emit(
                            "agent.cancelled",
                            task_id=task_id,
                            title=cancelled_t.title,
                            reason="Async worker cancelled",
                        )
                        raise

                    if outcome.cancelled or self.broker.is_emergency_stopped():
                        why = (
                            "Halted immediately by EmergencyStopLatch"
                            if self.broker.is_emergency_stopped()
                            else (outcome.error or "Cancelled by user")
                        )
                        return self._abort_task_sync(task_id, reason=why)

                    if task_id in self._paused_ids:
                        return self.task_manager.pause_task(task_id, reason="Paused by user")

                    if outcome.deferred:
                        self.task_manager.mark_step_awaiting_approval(
                            task_id,
                            running_step.step_index,
                            request_id=outcome.request_id,
                            summary=outcome.output,
                        )
                        loaded_wait = self.task_manager.get_task(task_id)
                        assert loaded_wait is not None
                        waiting_t = loaded_wait
                        self.emit(
                            "approval_required",
                            request_id=outcome.request_id,
                            tier=max(1, running_step.risk_tier),
                            tool=outcome.tool_used or running_step.tool_hint,
                            summary=outcome.output,
                            task_id=task_id,
                        )
                        self._emit_task_progress(
                            waiting_t,
                            step_index=running_step.step_index,
                            step_title=running_step.title,
                            detail=outcome.output,
                        )
                        return waiting_t

                    if not outcome.ok:
                        err_msg = outcome.error or "Step failed"
                        self.task_manager.fail_step(task_id, running_step.step_index, err_msg)
                        failed_t = self.task_manager.get_task(task_id)
                        assert failed_t is not None
                        self.emit(
                            "agent.failed",
                            task_id=task_id,
                            title=failed_t.title,
                            error=err_msg,
                            step_index=running_step.step_index,
                            blocked=outcome.blocked,
                        )
                        return failed_t

                    self.task_manager.complete_step(
                        task_id, running_step.step_index, outcome.output
                    )
                    prior_results.append(outcome.output)
                    progressed = self.task_manager.get_task(task_id)
                    assert progressed is not None
                    self._emit_task_progress(
                        progressed,
                        step_index=running_step.step_index,
                        step_title=running_step.title,
                        detail=outcome.output[:200],
                    )

                self.task_manager.transition_task(task_id, TaskState.VERIFYING)
                final_summary = prior_results[-1][:400] if prior_results else "Task completed"
                completed = self.task_manager.transition_task(
                    task_id, TaskState.COMPLETED, summary=final_summary
                )
                self.emit(
                    "agent.completed",
                    task_id=task_id,
                    title=completed.title,
                    specialist=completed.specialist,
                    summary=final_summary,
                    completed_steps=completed.completed_steps_count,
                    total_steps=completed.total_steps_count,
                )
                return completed
            finally:
                self.process_registry.terminate_task_processes(task_id)
                async with lock:
                    self._active_task_ids.discard(task_id)
                    self._active_workers.pop(task_id, None)
                    self.current_concurrent = len(self._active_task_ids)

    def _abort_task_sync(self, task_id: str, *, reason: str) -> TaskRecord:
        self.process_registry.terminate_task_processes(task_id)
        cancelled = self.task_manager.cancel_task(task_id, reason=reason)
        self.emit(
            "agent.cancelled",
            task_id=task_id,
            title=cancelled.title,
            reason=reason,
        )
        return cancelled

    async def run_many(
        self,
        task_ids: Sequence[str],
        *,
        model_override: Any = None,
        step_timeout_s: float = 45.0,
    ) -> list[TaskRecord]:
        """Run multiple tasks concurrently, strictly bounded by `max_concurrent`."""
        tasks: list[asyncio.Task[TaskRecord]] = []
        for tid in task_ids:
            t = asyncio.create_task(
                self.execute_task(
                    tid,
                    model_override=model_override,
                    step_timeout_s=step_timeout_s,
                )
            )
            self._active_workers[tid] = t
            tasks.append(t)
        return list(await asyncio.gather(*tasks))

    async def cancel_task(
        self, task_id: str, *, reason: str = "Cancelled by user"
    ) -> TaskRecord:
        self._cancelled_ids.add(task_id)
        self.process_registry.terminate_task_processes(task_id)
        worker = self._active_workers.get(task_id)
        if worker is not None and not worker.done():
            worker.cancel()
            try:
                await worker
            except asyncio.CancelledError:
                pass
            except Exception:
                pass
        return self._abort_task_sync(task_id, reason=reason)

    def cancel_task_sync(
        self, task_id: str, *, reason: str = "Cancelled by user"
    ) -> TaskRecord:
        self._cancelled_ids.add(task_id)
        worker = self._active_workers.get(task_id)
        if worker is not None and not worker.done():
            worker.cancel()
        return self._abort_task_sync(task_id, reason=reason)

    def abort_all_on_emergency_stop(
        self, reason: str = "Emergency stop triggered"
    ) -> list[TaskRecord]:
        """Immediately halt active workers, kill child processes, and cancel active tasks."""
        self.process_registry.terminate_all()
        active_ids = set(self._active_task_ids) | set(self._active_workers.keys())
        for task in self.task_manager.list_tasks(limit=100):
            if task.status not in TERMINAL_TASK_STATES:
                active_ids.add(task.task_id)
        aborted: list[TaskRecord] = []
        for tid in sorted(active_ids):
            self._cancelled_ids.add(tid)
            worker = self._active_workers.get(tid)
            if worker is not None and not worker.done():
                worker.cancel()
            aborted.append(self._abort_task_sync(tid, reason=reason))
        return aborted

    def recover_on_startup(self) -> list[TaskRecord]:
        """Recover interrupted SQLite tasks at startup cleanly without repeating completed steps."""
        recovered = self.task_manager.recover_interrupted_tasks()
        for t in recovered:
            self._emit_task_progress(
                t,
                step_index=t.current_step_index,
                detail=t.summary or "Recovered interrupted task",
            )
        return recovered
