"""Built-in routine workflows, desktop notifications, and execution-time SafetyBroker guard."""

from __future__ import annotations

import contextlib
import shutil
import subprocess
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from typing import Any

from ai_shell.config import ShellConfig, load_config

from ..events import emit_event
from ..security.approvals import DeferredToolRequest
from ..security.audit import EmergencyStopError
from ..security.broker import SafetyBroker
from ..security.redaction import redact_secrets
from .scheduler import AutomationScheduler, RoutineRecord
from .triggers import (
    SystemTriggerState,
    collect_system_trigger_state,
    evaluate_condition_trigger,
    mark_condition_fired,
)


def send_desktop_notification(title: str, body: str) -> bool:
    """Best-effort lightweight desktop notification via `notify-send` or D-Bus."""
    clean_title = redact_secrets(str(title or "Sidr Automation"))[:120]
    clean_body = redact_secrets(str(body or ""))[:400]
    notify_bin = shutil.which("notify-send")
    if notify_bin:
        try:
            res = subprocess.run(
                [notify_bin, "--app-name=Sidr AI", clean_title, clean_body],
                capture_output=True,
                text=True,
                timeout=2.0,
                check=False,
            )
            return res.returncode == 0
        except Exception:
            return False

    gdbus_bin = shutil.which("gdbus")
    if gdbus_bin:
        try:
            res = subprocess.run(
                [
                    gdbus_bin,
                    "call",
                    "--session",
                    "--dest",
                    "org.freedesktop.Notifications",
                    "--object-path",
                    "/org/freedesktop/Notifications",
                    "--method",
                    "org.freedesktop.Notifications.Notify",
                    "Sidr AI",
                    "0",
                    "",
                    clean_title,
                    clean_body,
                    "[]",
                    "{}",
                    "5000",
                ],
                capture_output=True,
                text=True,
                timeout=2.0,
                check=False,
            )
            return res.returncode == 0
        except Exception:
            return False
    return False


@dataclass(slots=True)
class RoutineExecutionResult:
    """Structured outcome of running a single scheduled or manual routine."""

    ok: bool
    routine_id: str
    routine_name: str
    kind: str
    run_id: str
    status: str
    summary: str = ""
    error: str = ""
    blocked_by_policy: bool = False
    approval_request_id: str = ""
    output: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "routine_id": self.routine_id,
            "routine_name": self.routine_name,
            "kind": self.kind,
            "run_id": self.run_id,
            "status": self.status,
            "summary": self.summary,
            "error": self.error,
            "blocked_by_policy": self.blocked_by_policy,
            "approval_request_id": self.approval_request_id,
            "output": dict(self.output),
        }


@dataclass(slots=True)
class TickReport:
    """Summary returned by `RoutineExecutor.run_due_tick()`."""

    ok: bool
    tick_at: float
    checked_count: int
    executed_count: int
    skipped_reason: str = ""
    results: list[RoutineExecutionResult] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "tick_at": self.tick_at,
            "checked_count": self.checked_count,
            "executed_count": self.executed_count,
            "skipped_reason": self.skipped_reason,
            "results": [r.to_dict() for r in self.results],
        }


class _DeferredApprovalNeeded(Exception):
    """Internal signal carrying a queued SafetyBroker DeferredToolRequest."""

    def __init__(self, req: DeferredToolRequest | dict[str, Any]) -> None:
        self.request = req
        super().__init__("Routine step queued Tier 2 approval")


class RoutineExecutor:
    """Runs routines while re-validating live ShellConfig, EmergencyStopLatch & SafetyBroker."""

    def __init__(
        self,
        scheduler: AutomationScheduler,
        *,
        config: ShellConfig | None = None,
        config_loader: Callable[[], ShellConfig] | None = None,
        broker: SafetyBroker | None = None,
        broker_factory: Callable[[ShellConfig], SafetyBroker] | None = None,
        runner_factory: Callable[[ShellConfig, SafetyBroker], Any] | None = None,
        emit_fn: Callable[..., dict[str, Any]] | None = None,
        ipc_dispatch_fn: Callable[[dict[str, Any]], bool] | None = None,
        notify_fn: Callable[[str, str], bool] | None = None,
        emit_stdout: bool = False,
        send_notifications: bool = True,
    ) -> None:
        self.scheduler = scheduler
        self._static_config = config
        self._config_loader = config_loader
        self._static_broker = broker
        self._broker_factory = broker_factory
        self._runner_factory = runner_factory
        self._emit_fn = emit_fn
        self._ipc_dispatch_fn = ipc_dispatch_fn
        self._notify_fn = notify_fn or send_desktop_notification
        self._emit_stdout = emit_stdout
        self._send_notifications = send_notifications

    def _resolve_live_config(self) -> ShellConfig:
        if self._config_loader is not None:
            return self._config_loader()
        if self._static_config is not None:
            return self._static_config
        return load_config()

    def _resolve_live_broker(self, cfg: ShellConfig) -> SafetyBroker:
        if self._broker_factory is not None:
            return self._broker_factory(cfg)
        if self._static_broker is not None:
            return self._static_broker
        return SafetyBroker(data_dir=self.scheduler.data_dir, config=cfg)

    def _emit_and_dispatch(self, event_type: str, **payload: Any) -> dict[str, Any]:
        ev: dict[str, Any]
        if self._emit_fn is not None:
            ev = self._emit_fn(event_type, **payload)
        elif self._emit_stdout:
            ev = emit_event(event_type, **payload)
        else:
            ev = {"type": event_type, "ts": self.scheduler.clock(), **payload}

        if self._ipc_dispatch_fn is not None:
            ui_state = "tool"
            if event_type == "automation.completed":
                ui_state = "done"
            elif event_type == "automation.failed":
                ui_state = "error"
            self._ipc_dispatch_fn(
                {
                    "type": event_type,
                    "event_type": event_type,
                    "state": ui_state,
                    "source": "automation",
                    "session": "sidr",
                    "tool": str(payload.get("kind") or "automation"),
                    "summary": str(
                        payload.get("summary")
                        or payload.get("error")
                        or payload.get("routine_name")
                        or event_type
                    ),
                    **payload,
                }
            )
        return ev

    def _maybe_notify(self, routine: RoutineRecord, title: str, body: str) -> None:
        if not self._send_notifications:
            return
        if routine.payload.get("notify") is False:
            return
        with contextlib.suppress(Exception):
            self._notify_fn(title, body)

    def _execute_tool_checked(
        self,
        broker: SafetyBroker,
        tool_name: str,
        args: dict[str, Any],
        *,
        routine: RoutineRecord,
    ) -> dict[str, Any]:
        res = broker.execute_tool(
            tool_name,
            args,
            prompt_context=f"automation:{routine.name}",
            redact_output=True,
        )
        if res.get("blocked"):
            raise PermissionError(str(res.get("output") or f"Blocked tool '{tool_name}'"))
        if res.get("deferred") and "request" in res:
            req = res["request"]
            if isinstance(req, DeferredToolRequest | dict):
                raise _DeferredApprovalNeeded(req)
        return res

    def _build_morning_briefing(
        self,
        routine: RoutineRecord,
        broker: SafetyBroker,
        *,
        now_ts: float,
    ) -> dict[str, Any]:
        from ..documents import DocumentIndexStore
        from ..memory import MemoryStore
        from ..runtime import TaskManager

        broker.ensure_not_stopped()
        state = collect_system_trigger_state(data_dir=self.scheduler.data_dir, now=now_ts)

        enabled_routines = self.scheduler.list_routines(enabled_only=True)
        upcoming_reminders = [
            {
                "name": r.name,
                "message": redact_secrets(r.prompt or str(r.payload.get("message", ""))),
                "next_run_at": r.next_run_at,
            }
            for r in enabled_routines
            if r.kind == "reminder"
        ][:5]

        task_mgr = TaskManager(data_dir=self.scheduler.data_dir)
        all_tasks = task_mgr.list_tasks(limit=25)
        terminal = ("COMPLETED", "FAILED", "CANCELLED")
        active_tasks = [t for t in all_tasks if t.status not in terminal]
        recent_failed = [t for t in all_tasks if t.status == "FAILED"]

        mem_store = MemoryStore(data_dir=self.scheduler.data_dir)
        recent_memories = mem_store.list_memories(limit=5)
        memory_highlights = [
            f"[{m.category}] {redact_secrets(m.content[:100])}" for m in recent_memories
        ]

        doc_store = DocumentIndexStore(data_dir=self.scheduler.data_dir)
        doc_stats = doc_store.stats()

        due_calendar: list[str] = []
        for ev in state.calendar_due_events:
            start_val = ev.get("start_ts")
            if start_val is None:
                continue
            delta = float(start_val) - now_ts
            if -3600.0 <= delta <= 86400.0:
                due_calendar.append(str(ev.get("title") or ev.get("summary") or "Calendar event"))
        due_calendar = due_calendar[:5]

        n_docs = doc_stats.get("documents", 0)
        n_chunks = doc_stats.get("chunks", 0)
        lines = [
            "## Sidr Morning Briefing",
            f"- **Reminders queued**: {len(upcoming_reminders)}",
            f"- **Active/pending tasks**: {len(active_tasks)} (failed: {len(recent_failed)})",
            f"- **Calendar items (24h)**: {len(due_calendar)}",
            f"- **Indexed documents**: {n_docs} docs / {n_chunks} chunks",
            f"- **Stored memory notes**: {len(recent_memories)} recent shown",
        ]
        if state.battery_percent is not None:
            bat_state = "discharging" if state.battery_discharging else "charging/AC"
            lines.append(f"- **Battery**: {state.battery_percent:.0f}% ({bat_state})")
        if due_calendar:
            lines.append("\n### Upcoming Calendar")
            lines.extend(f"- {item}" for item in due_calendar)
        if upcoming_reminders:
            lines.append("\n### Reminders")
            lines.extend(f"- {item['name']}: {item['message']}" for item in upcoming_reminders)
        if memory_highlights:
            lines.append("\n### Memory Highlights")
            lines.extend(f"- {h}" for h in memory_highlights)

        markdown = redact_secrets("\n".join(lines))
        summary = (
            f"Briefing ready: {len(upcoming_reminders)} reminder(s), "
            f"{len(active_tasks)} active task(s), {len(due_calendar)} calendar item(s)"
        )
        return {
            "summary": summary,
            "markdown": markdown,
            "counts": {
                "reminders": len(upcoming_reminders),
                "active_tasks": len(active_tasks),
                "failed_tasks": len(recent_failed),
                "calendar_events": len(due_calendar),
                "documents": int(n_docs or 0),
                "memories_sampled": len(recent_memories),
            },
        }

    def _run_scheduled_research(
        self,
        routine: RoutineRecord,
        broker: SafetyBroker,
        live_cfg: ShellConfig,
    ) -> dict[str, Any]:
        query = (routine.prompt or str(routine.payload.get("query", ""))).strip()
        if not query:
            raise ValueError("scheduled_research routine has an empty query/prompt")
        if not live_cfg.research.enabled:
            raise PermissionError(
                "BLOCKED: research subsystem is disabled (research.enabled=false)."
            )

        provider = str(
            routine.payload.get("provider") or live_cfg.research.search_provider or "auto"
        )
        limit = int(routine.payload.get("limit", 5) or 5)
        res = self._execute_tool_checked(
            broker,
            "web_search",
            {"query": query, "provider": provider, "max_results": limit},
            routine=routine,
        )
        hits = res.get("results", []) if isinstance(res, dict) else []
        return {
            "summary": f"Research '{query[:60]}' returned {len(hits)} hit(s)",
            "search": res,
        }

    def _run_agent_prompt(
        self,
        routine: RoutineRecord,
        broker: SafetyBroker,
        live_cfg: ShellConfig,
    ) -> tuple[str, dict[str, Any], str]:
        """Return `(status, output_dict, approval_request_id)` for custom routines."""
        tool_name = str(routine.payload.get("tool_name") or "").strip()
        if tool_name:
            raw_args = routine.payload.get("tool_args", {})
            tool_args = dict(raw_args) if isinstance(raw_args, dict) else {}
            res = self._execute_tool_checked(broker, tool_name, tool_args, routine=routine)
            return (
                "COMPLETED",
                {
                    "summary": f"Tool '{tool_name}' completed",
                    "tool_result": res,
                },
                "",
            )

        prompt = (routine.prompt or str(routine.payload.get("prompt", ""))).strip()
        if not prompt:
            raise ValueError("agent_prompt routine requires a non-empty prompt")

        from ..agent import AgentRequest, SidrAgentRunner

        runner = (
            self._runner_factory(live_cfg, broker)
            if self._runner_factory is not None
            else SidrAgentRunner(
                config=live_cfg,
                data_dir=self.scheduler.data_dir,
                working_dir=broker.working_dir,
            )
        )
        req = AgentRequest(
            prompt=prompt,
            provider=str(routine.payload.get("provider") or "auto"),
            model=str(routine.payload.get("model") or ""),
            strictness=str(routine.payload.get("strictness") or "balanced"),
            memory_paused=bool(routine.payload.get("memory_paused", False)),
            context={"automation_routine": routine.name, "routine_id": routine.routine_id},
        )
        turn_res = runner.run_turn(req, emit_stdout=False)
        if turn_res.get("deferred"):
            reqs = turn_res.get("requests") or []
            first = reqs[0] if reqs and isinstance(reqs[0], dict) else {}
            req_id = str(first.get("request_id", ""))
            if req_id:
                self._emit_and_dispatch(
                    "approval_required",
                    request_id=req_id,
                    tier=first.get("tier", 2),
                    tool=first.get("tool_name", "action"),
                    summary=first.get("summary", f"Routine '{routine.name}' awaits approval"),
                    diff_preview=first.get("diff_preview", ""),
                    routine_id=routine.routine_id,
                    routine_name=routine.name,
                )
            return (
                "AWAITING_APPROVAL",
                {
                    "summary": (
                        f"Routine '{routine.name}' queued Tier 2 approval ({req_id or 'pending'})"
                    ),
                    "turn": turn_res,
                },
                req_id,
            )
        if not turn_res.get("ok"):
            raise RuntimeError(str(turn_res.get("error") or "Agent routine failed"))
        reply_txt = redact_secrets(str(turn_res.get("text") or "").strip())
        return (
            "COMPLETED",
            {
                "summary": reply_txt[:160] or f"Routine '{routine.name}' completed",
                "text": reply_txt,
                "provider": turn_res.get("provider", ""),
                "model": turn_res.get("model", ""),
            },
            "",
        )

    def _finish_approval_wait(
        self,
        rec: RoutineRecord,
        run_id: str,
        req_obj: DeferredToolRequest | dict[str, Any],
        *,
        now_ts: float,
    ) -> RoutineExecutionResult:
        if isinstance(req_obj, DeferredToolRequest):
            req_id = req_obj.request_id
            tier = req_obj.tier
            tool_name = req_obj.tool_name
            summary = req_obj.summary
            diff_preview = req_obj.diff_preview
        else:
            req_id = str(req_obj.get("request_id", ""))
            tier = int(req_obj.get("tier", 2) or 2)
            tool_name = str(req_obj.get("tool_name", "action"))
            summary = str(req_obj.get("summary", f"Routine '{rec.name}' awaits approval"))
            diff_preview = str(req_obj.get("diff_preview", ""))

        err_msg = f"Queued Tier {tier} approval ({req_id})"
        self._emit_and_dispatch(
            "approval_required",
            request_id=req_id,
            tier=tier,
            tool=tool_name,
            summary=summary,
            diff_preview=diff_preview,
            routine_id=rec.routine_id,
            routine_name=rec.name,
        )
        self._maybe_notify(rec, f"Approval required: {rec.name}", err_msg)
        self.scheduler.finish_run(
            rec.routine_id,
            run_id,
            status="AWAITING_APPROVAL",
            summary=err_msg,
            error=err_msg,
            approval_request_id=req_id,
            now=now_ts,
        )
        self._emit_and_dispatch(
            "automation.failed",
            routine_id=rec.routine_id,
            routine_name=rec.name,
            kind=rec.kind,
            run_id=run_id,
            status="AWAITING_APPROVAL",
            approval_request_id=req_id,
            error=err_msg,
        )
        return RoutineExecutionResult(
            ok=False,
            routine_id=rec.routine_id,
            routine_name=rec.name,
            kind=rec.kind,
            run_id=run_id,
            status="AWAITING_APPROVAL",
            summary=err_msg,
            error=err_msg,
            approval_request_id=req_id,
        )

    def execute_routine(
        self,
        routine_or_id: RoutineRecord | str,
        *,
        trigger_source: str = "timer",
        now: float | None = None,
        allow_disabled: bool = False,
    ) -> RoutineExecutionResult:
        """Execute one routine after re-validating enabled state, config, stop latch & broker."""
        rec = (
            self.scheduler.get_routine(routine_or_id)
            if isinstance(routine_or_id, str)
            else self.scheduler.get_routine(routine_or_id.routine_id)
        )
        if rec is None:
            raise KeyError(f"Unknown routine: {routine_or_id}")

        now_ts = float(now if now is not None else self.scheduler.clock())
        live_cfg = self._resolve_live_config()
        live_broker = self._resolve_live_broker(live_cfg)

        if not rec.enabled and not allow_disabled:
            return RoutineExecutionResult(
                ok=False,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id="",
                status="BLOCKED",
                error="Routine is disabled and cannot run automatically.",
                blocked_by_policy=True,
            )

        run_rec = self.scheduler.mark_running(
            rec.routine_id, trigger_source=trigger_source, now=now_ts
        )
        self._emit_and_dispatch(
            "automation.triggered",
            routine_id=rec.routine_id,
            routine_name=rec.name,
            kind=rec.kind,
            run_id=run_rec.run_id,
            trigger_source=trigger_source,
            summary=f"Running routine '{rec.name}' ({rec.kind})",
        )

        # Re-check global automation switch & EmergencyStopLatch before any side effect
        if not live_cfg.automation.enabled:
            err = "Automation subsystem is disabled (automation.enabled=false)."
            self.scheduler.finish_run(
                rec.routine_id,
                run_rec.run_id,
                status="BLOCKED",
                error=err,
                now=now_ts,
            )
            self._emit_and_dispatch(
                "automation.failed",
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="BLOCKED",
                error=err,
            )
            return RoutineExecutionResult(
                ok=False,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="BLOCKED",
                error=err,
                blocked_by_policy=True,
            )

        try:
            live_broker.ensure_not_stopped()
        except EmergencyStopError as exc:
            err = str(exc)
            self.scheduler.finish_run(
                rec.routine_id,
                run_rec.run_id,
                status="PAUSED",
                error=err,
                advance_schedule=False,
                now=now_ts,
            )
            self._emit_and_dispatch(
                "automation.failed",
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="PAUSED",
                error=err,
            )
            return RoutineExecutionResult(
                ok=False,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="PAUSED",
                error=err,
                blocked_by_policy=True,
            )

        try:
            if rec.kind == "reminder":
                raw_msg = rec.prompt or str(rec.payload.get("message") or rec.name)
                clean_msg = redact_secrets(raw_msg.strip())
                self._maybe_notify(rec, f"Reminder: {rec.name}", clean_msg)
                summary = f"Reminder delivered: {clean_msg[:120]}"
                output: dict[str, Any] = {"message": clean_msg, "summary": summary}
                self.scheduler.finish_run(
                    rec.routine_id,
                    run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                    output=output,
                    now=now_ts,
                )
                self._emit_and_dispatch(
                    "automation.completed",
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                )
                return RoutineExecutionResult(
                    ok=True,
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                    output=output,
                )

            if rec.kind == "morning_briefing":
                brief = self._build_morning_briefing(rec, live_broker, now_ts=now_ts)
                summary = str(brief["summary"])
                self._maybe_notify(rec, "Sidr Morning Briefing", summary)
                self.scheduler.finish_run(
                    rec.routine_id,
                    run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                    output=brief,
                    now=now_ts,
                )
                self._emit_and_dispatch(
                    "automation.completed",
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                )
                return RoutineExecutionResult(
                    ok=True,
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                    output=brief,
                )

            if rec.kind == "scheduled_research":
                res_out = self._run_scheduled_research(rec, live_broker, live_cfg)
                summary = str(res_out["summary"])
                self._maybe_notify(rec, f"Research: {rec.name}", summary)
                self.scheduler.finish_run(
                    rec.routine_id,
                    run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                    output=res_out,
                    now=now_ts,
                )
                self._emit_and_dispatch(
                    "automation.completed",
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                )
                return RoutineExecutionResult(
                    ok=True,
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="COMPLETED",
                    summary=summary,
                    output=res_out,
                )

            status_out, agent_out, approval_id = self._run_agent_prompt(rec, live_broker, live_cfg)
            summary = str(agent_out.get("summary") or f"Routine '{rec.name}' -> {status_out}")
            if status_out == "AWAITING_APPROVAL":
                self._maybe_notify(rec, f"Approval needed: {rec.name}", summary)
                self.scheduler.finish_run(
                    rec.routine_id,
                    run_rec.run_id,
                    status="AWAITING_APPROVAL",
                    summary=summary,
                    error="Requires human approval via SafetyBroker",
                    output=agent_out,
                    approval_request_id=approval_id,
                    now=now_ts,
                )
                self._emit_and_dispatch(
                    "automation.failed",
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="AWAITING_APPROVAL",
                    approval_request_id=approval_id,
                    error=summary,
                )
                return RoutineExecutionResult(
                    ok=False,
                    routine_id=rec.routine_id,
                    routine_name=rec.name,
                    kind=rec.kind,
                    run_id=run_rec.run_id,
                    status="AWAITING_APPROVAL",
                    summary=summary,
                    error="Requires human approval via SafetyBroker",
                    approval_request_id=approval_id,
                    output=agent_out,
                )

            self._maybe_notify(rec, f"Routine: {rec.name}", summary)
            self.scheduler.finish_run(
                rec.routine_id,
                run_rec.run_id,
                status="COMPLETED",
                summary=summary,
                output=agent_out,
                now=now_ts,
            )
            self._emit_and_dispatch(
                "automation.completed",
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="COMPLETED",
                summary=summary,
            )
            return RoutineExecutionResult(
                ok=True,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="COMPLETED",
                summary=summary,
                output=agent_out,
            )

        except _DeferredApprovalNeeded as def_exc:
            return self._finish_approval_wait(
                rec, run_rec.run_id, def_exc.request, now_ts=now_ts
            )
        except EmergencyStopError as stop_exc:
            err_msg = redact_secrets(str(stop_exc))
            self.scheduler.finish_run(
                rec.routine_id,
                run_rec.run_id,
                status="PAUSED",
                error=err_msg,
                advance_schedule=False,
                now=now_ts,
            )
            self._emit_and_dispatch(
                "automation.failed",
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="PAUSED",
                error=err_msg,
            )
            return RoutineExecutionResult(
                ok=False,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="PAUSED",
                error=err_msg,
                blocked_by_policy=True,
            )
        except PermissionError as perm_exc:
            err_msg = redact_secrets(str(perm_exc))
            self.scheduler.finish_run(
                rec.routine_id,
                run_rec.run_id,
                status="BLOCKED",
                error=err_msg,
                now=now_ts,
            )
            self._emit_and_dispatch(
                "automation.failed",
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="BLOCKED",
                error=err_msg,
            )
            return RoutineExecutionResult(
                ok=False,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="BLOCKED",
                error=err_msg,
                blocked_by_policy=True,
            )
        except Exception as exc:
            err_msg = redact_secrets(str(exc))
            self.scheduler.finish_run(
                rec.routine_id,
                run_rec.run_id,
                status="FAILED",
                error=err_msg,
                now=now_ts,
            )
            self._emit_and_dispatch(
                "automation.failed",
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="FAILED",
                error=err_msg,
            )
            return RoutineExecutionResult(
                ok=False,
                routine_id=rec.routine_id,
                routine_name=rec.name,
                kind=rec.kind,
                run_id=run_rec.run_id,
                status="FAILED",
                error=err_msg,
            )

    def run_due_tick(
        self,
        *,
        now: float | None = None,
        system_state: SystemTriggerState | None = None,
        max_concurrent: int | None = None,
    ) -> TickReport:
        """Evaluate all due scheduled & conditional routines, executing them cleanly."""
        now_ts = float(now if now is not None else self.scheduler.clock())
        live_cfg = self._resolve_live_config()
        live_broker = self._resolve_live_broker(live_cfg)

        if not live_cfg.automation.enabled:
            return TickReport(
                ok=False,
                tick_at=now_ts,
                checked_count=0,
                executed_count=0,
                skipped_reason="automation.enabled=false",
            )
        if live_broker.is_emergency_stopped():
            return TickReport(
                ok=False,
                tick_at=now_ts,
                checked_count=0,
                executed_count=0,
                skipped_reason="EmergencyStopLatch active",
            )

        due = self.scheduler.get_due_routines(now=now_ts)
        due_ids = {r.routine_id for r in due}
        work: list[tuple[RoutineRecord, str, Any]] = [(r, "timer", None) for r in due]

        cond_candidates = self.scheduler.list_condition_routines()
        if cond_candidates:
            sig = system_state or collect_system_trigger_state(
                data_dir=self.scheduler.data_dir, now=now_ts
            )
            for cand in cond_candidates:
                if cand.routine_id in due_ids:
                    continue
                ev = evaluate_condition_trigger(
                    cand,
                    sig,
                    scheduler=self.scheduler,
                    now=now_ts,
                )
                if ev.matched:
                    work.append((cand, f"condition:{cand.condition_type}", ev))

        if not work:
            return TickReport(
                ok=True,
                tick_at=now_ts,
                checked_count=len(cond_candidates),
                executed_count=0,
            )

        workers = max(
            1,
            min(
                4,
                int(
                    max_concurrent
                    if max_concurrent is not None
                    else live_cfg.automation.max_concurrent_routines
                ),
            ),
        )
        results: list[RoutineExecutionResult] = []
        if workers == 1 or len(work) == 1:
            for item, src, cond_ev in work:
                if cond_ev is not None:
                    mark_condition_fired(self.scheduler, item, cond_ev, now=now_ts)
                results.append(self.execute_routine(item, trigger_source=src, now=now_ts))
        else:
            for item, _, cond_ev in work:
                if cond_ev is not None:
                    mark_condition_fired(self.scheduler, item, cond_ev, now=now_ts)
            with ThreadPoolExecutor(max_workers=workers) as pool:
                futs = [
                    pool.submit(self.execute_routine, item, trigger_source=src, now=now_ts)
                    for item, src, _ in work
                ]
                for fut in futs:
                    results.append(fut.result())

        return TickReport(
            ok=all(
                r.ok or r.blocked_by_policy or r.status == "AWAITING_APPROVAL"
                for r in results
            ),
            tick_at=now_ts,
            checked_count=len(due) + len(cond_candidates),
            executed_count=len(results),
            results=results,
        )
