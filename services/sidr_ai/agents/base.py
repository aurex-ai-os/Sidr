"""Base specialist agent profile, privilege-scoped broker proxy & child-process registry."""

from __future__ import annotations

import asyncio
import contextlib
import json
import shlex
import subprocess
import threading
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ai_shell.config import ActionTier
from sidr_ai import HAS_PYDANTIC_AI

from ..providers.capabilities import ModelCapabilities
from ..runtime.task_manager import TaskRecord, TaskStep
from ..security.audit import EmergencyStopError
from ..security.broker import SafetyBroker
from ..security.redaction import redact_secrets
from ..security.sandbox import SandboxRunResult
from ..tools.registry import ToolRegistry


@dataclass(frozen=True, slots=True)
class SpecialistProfile:
    """Least-privilege capability envelope for a background specialist agent."""

    name: str
    display_name: str
    system_instructions: str
    allowed_tools: frozenset[str]
    read_only_only: bool = False
    requires_project_root: bool = False
    max_tool_tier: ActionTier = ActionTier.IMPACTFUL
    approval_required_tools: frozenset[str] = frozenset()
    include_user_memory: bool = False


@dataclass(slots=True)
class AgentStepResult:
    """Outcome of a single specialist step execution."""

    ok: bool
    output: str = ""
    error: str = ""
    blocked: bool = False
    deferred: bool = False
    cancelled: bool = False
    request_id: str = ""
    tool_used: str = ""
    metadata: dict[str, Any] = field(default_factory=dict)


class TrackedProcessRegistry:
    """Thread-safe registry of live child subprocesses per task for zero-leak cancellation."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._procs: dict[str, set[subprocess.Popen[str]]] = {}

    def register(self, task_id: str, proc: subprocess.Popen[str]) -> None:
        with self._lock:
            self._procs.setdefault(task_id, set()).add(proc)

    def unregister(self, task_id: str, proc: subprocess.Popen[str]) -> None:
        with self._lock:
            bucket = self._procs.get(task_id)
            if bucket is not None:
                bucket.discard(proc)
                if not bucket:
                    self._procs.pop(task_id, None)

    def active_pids(self, task_id: str | None = None) -> list[int]:
        with self._lock:
            if task_id is not None:
                return [
                    int(p.pid)
                    for p in self._procs.get(task_id, set())
                    if p.poll() is None and p.pid
                ]
            pids: list[int] = []
            for bucket in self._procs.values():
                for p in bucket:
                    if p.poll() is None and p.pid:
                        pids.append(int(p.pid))
            return pids

    def terminate_task_processes(self, task_id: str) -> int:
        """Terminate and reap all live child processes owned by `task_id`."""
        with self._lock:
            procs = list(self._procs.pop(task_id, set()))
        terminated = 0
        for proc in procs:
            if proc.poll() is None:
                terminated += 1
                self._kill_proc(proc)
        return terminated

    def terminate_all(self) -> int:
        with self._lock:
            all_ids = list(self._procs.keys())
        total = 0
        for tid in all_ids:
            total += self.terminate_task_processes(tid)
        return total

    @staticmethod
    def _kill_proc(proc: subprocess.Popen[str]) -> None:
        from ..security.sandbox import SandboxedShellExecutor

        SandboxedShellExecutor._terminate_process_group(proc, force=False)
        if proc.poll() is None:
            SandboxedShellExecutor._terminate_process_group(proc, force=True)
        with contextlib.suppress(Exception):
            proc.wait(timeout=0.5)


def _extract_path_like_tokens(command: str) -> list[str]:
    try:
        tokens = shlex.split(command)
    except ValueError:
        tokens = command.split()
    out: list[str] = []
    for tok in tokens[1:]:
        if tok.startswith("-") and "=" in tok:
            _, val = tok.split("=", 1)
            tok = val
        elif tok.startswith("-"):
            continue
        if "/" in tok or tok.startswith("~") or ".." in tok:
            out.append(tok)
    return out


class ScopedAgentBroker:
    """Privilege-bounded proxy delegating strictly to parent `SafetyBroker`."""

    def __init__(
        self,
        parent: SafetyBroker,
        *,
        profile: SpecialistProfile,
        task_id: str,
        project_root: str = "",
        allowed_project_roots: tuple[str, ...] = (),
        process_registry: TrackedProcessRegistry | None = None,
        cancel_check: Callable[[], bool] | None = None,
    ) -> None:
        self.parent = parent
        self.profile = profile
        self.task_id = task_id
        self.process_registry = process_registry
        self.cancel_check = cancel_check

        filtered_specs = tuple(
            spec for spec in parent.registry.list_tools() if spec.name in profile.allowed_tools
        )
        self.registry = ToolRegistry(specs=filtered_specs)

        self._raw_project_root = str(project_root or "").strip()
        self.project_root: Path | None = (
            Path(self._raw_project_root).expanduser().resolve(strict=False)
            if self._raw_project_root
            else None
        )
        self.allowed_project_roots: tuple[Path, ...] = tuple(
            Path(r).expanduser().resolve(strict=False)
            for r in allowed_project_roots
            if str(r).strip()
        )
        self.working_dir = self.project_root or parent.working_dir

    @property
    def local_only(self) -> bool:
        return self.parent.local_only

    @property
    def extra_secrets(self) -> set[str]:
        return self.parent.extra_secrets

    @property
    def selected_model_capabilities(self) -> ModelCapabilities | None:
        return self.parent.selected_model_capabilities

    def is_emergency_stopped(self) -> bool:
        return self.parent.is_emergency_stopped()

    def ensure_not_stopped(self) -> None:
        self.parent.ensure_not_stopped()

    def append_audit(self, event: dict[str, Any]) -> None:
        self.parent.append_audit(
            {"task_id": self.task_id, "specialist": self.profile.name, **event}
        )

    def _validate_project_root_policy(self) -> str | None:
        if self.profile.requires_project_root and self.project_root is None:
            return (
                f"BLOCKED (scope): specialist '{self.profile.name}' requires an explicit "
                "project_root."
            )
        if self.project_root is None:
            return None
        root_check = self.parent.path_policy.resolve_path(
            str(self.project_root), working_dir=self.project_root
        )
        if root_check.is_blocked_for_write:
            return f"BLOCKED (scope): invalid project_root ({root_check.matched_rule})."
        if self.allowed_project_roots:
            canon = root_check.canonical
            if not any(
                canon == root or canon.is_relative_to(root)
                for root in self.allowed_project_roots
            ):
                return (
                    f"BLOCKED (scope): project_root '{canon}' is outside "
                    "agents.allowed_project_roots."
                )
        return None

    def check_tool_policy(self, tool_name: str, args: dict[str, Any]) -> str | None:
        if tool_name not in self.profile.allowed_tools:
            return (
                f"BLOCKED (privilege): specialist '{self.profile.name}' cannot use "
                f"tool '{tool_name}'."
            )
        root_err = self._validate_project_root_policy()
        if root_err is not None:
            return root_err

        parent_block = self.parent.check_tool_policy(tool_name, args)
        if parent_block is not None:
            return parent_block

        # Strict path containment inside project_root when configured
        if tool_name in ("read_file", "write_file", "edit_file"):
            raw_path = str(args.get("path", "")).strip()
            res = self.parent.path_policy.resolve_path(raw_path, working_dir=self.working_dir)
            blocked = (
                res.is_blocked_for_read
                if tool_name == "read_file"
                else res.is_blocked_for_write
            )
            if blocked:
                return f"BLOCKED ({res.matched_rule}): {raw_path}"
            if self.project_root is not None and not res.canonical.is_relative_to(
                self.project_root
            ):
                return (
                    f"BLOCKED (scope): path '{res.canonical}' escapes scoped "
                    f"project_root '{self.project_root}'."
                )

        if tool_name == "run_shell" and self.project_root is not None:
            cmd = str(args.get("command", ""))
            for tok in _extract_path_like_tokens(cmd):
                res = self.parent.path_policy.resolve_path(tok, working_dir=self.project_root)
                if res.is_strict_blocked_system or res.is_sensitive_credential:
                    return f"BLOCKED ({res.matched_rule}): {tok}"
                if not res.canonical.is_relative_to(self.project_root):
                    return (
                        f"BLOCKED (scope): shell path '{res.canonical}' escapes scoped "
                        f"project_root '{self.project_root}'."
                    )

        if tool_name.startswith("dev_") and self.project_root is not None:
            raw_root = str(args.get("project_root", "") or "").strip()
            if raw_root:
                root_res = self.parent.path_policy.resolve_path(
                    raw_root, working_dir=self.project_root
                )
                if root_res.is_blocked_for_write:
                    return f"BLOCKED ({root_res.matched_rule}): {raw_root}"
                if root_res.canonical != self.project_root and (
                    not root_res.canonical.is_relative_to(self.project_root)
                ):
                    return (
                        f"BLOCKED (scope): project_root '{root_res.canonical}' escapes scoped "
                        f"project_root '{self.project_root}'."
                    )

        tier = self.classify_tool(tool_name, args)
        if self.profile.read_only_only and tier > ActionTier.READ_ONLY:
            return (
                f"BLOCKED (privilege): specialist '{self.profile.name}' is read-only "
                f"(Tier {int(tier)} denied)."
            )
        if tier > self.profile.max_tool_tier:
            return (
                f"BLOCKED (privilege): specialist '{self.profile.name}' exceeds "
                f"max_tool_tier ({int(self.profile.max_tool_tier)})."
            )
        return None

    def classify_tool(self, tool_name: str, args: dict[str, Any]) -> ActionTier:
        # Always consult authoritative parent SafetyBroker + registry, never lower tier
        if tool_name not in self.profile.allowed_tools:
            return ActionTier.DESTRUCTIVE_PRIVILEGED
        tier = self.parent.classify_tool(tool_name, args)
        if tool_name in self.profile.approval_required_tools:
            tier = max(tier, ActionTier.IMPACTFUL)
        return tier

    def requires_approval(self, tier: ActionTier, *, tool_name: str = "") -> bool:
        if tool_name and tool_name in self.profile.approval_required_tools:
            if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
                raise PermissionError("Tier 3 privileged/destructive action is strictly blocked")
            return True
        return self.parent.requires_approval(tier)

    def queue_approval(
        self,
        tool_name: str,
        args: dict[str, Any],
        summary: str,
        diff_preview: str = "",
        prompt_context: str = "",
        *,
        tool_call_id: str = "",
        pydantic_messages_json: str = "",
        provider: str = "",
        model: str = "",
        conversation_id: str = "",
    ) -> Any:
        return self.parent.queue_approval(
            tool_name=tool_name,
            args=args,
            summary=summary,
            diff_preview=diff_preview,
            prompt_context=prompt_context,
            tool_call_id=tool_call_id,
            pydantic_messages_json=pydantic_messages_json,
            provider=provider,
            model=model,
            conversation_id=conversation_id,
        )

    def _run_cancellable_shell(self, command: str) -> SandboxRunResult:
        def _spawn(proc: subprocess.Popen[str]) -> None:
            if self.process_registry is not None:
                self.process_registry.register(self.task_id, proc)

        def _exit(proc: subprocess.Popen[str]) -> None:
            if self.process_registry is not None:
                self.process_registry.unregister(self.task_id, proc)

        def _cancel() -> bool:
            if self.parent.is_emergency_stopped():
                return True
            return bool(self.cancel_check()) if self.cancel_check is not None else False

        return self.parent.shell_executor.run(
            command,
            working_dir=self.working_dir,
            cancel_check=_cancel,
            on_spawn=_spawn,
            on_exit=_exit,
        )

    def execute_tool(
        self,
        tool_name: str,
        args: dict[str, Any],
        *,
        preapproved: bool = False,
        prompt_context: str = "",
        conversation_id: str = "",
        redact_output: bool = False,
    ) -> dict[str, Any]:
        self.ensure_not_stopped()
        if self.cancel_check is not None and self.cancel_check():
            return {"ok": False, "cancelled": True, "output": "Task cancelled"}

        if self.registry.get(tool_name) is None:
            reason = (
                f"BLOCKED (privilege): specialist '{self.profile.name}' cannot use "
                f"tool '{tool_name}'."
            )
            self.append_audit(
                {"kind": "agent_privilege_blocked", "tool": tool_name, "reason": reason}
            )
            return {"ok": False, "blocked": True, "output": reason}

        validated_args = self.registry.validate_args(tool_name, args)
        policy_block = self.check_tool_policy(tool_name, validated_args)
        if policy_block is not None:
            self.append_audit(
                {
                    "kind": "agent_scope_blocked",
                    "tool": tool_name,
                    "reason": policy_block,
                    "args": validated_args,
                }
            )
            return {"ok": False, "blocked": True, "output": policy_block}

        tier = self.classify_tool(tool_name, validated_args)
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            self.append_audit(
                {
                    "kind": "blocked",
                    "tool": tool_name,
                    "tier": int(tier),
                    "args": validated_args,
                }
            )
            raise PermissionError("Tier 3 privileged/destructive action is strictly blocked")

        if not preapproved and self.requires_approval(tier, tool_name=tool_name):
            summary, diff = self.parent._build_approval_summary(tool_name, validated_args)
            req = self.parent.queue_approval(
                tool_name=tool_name,
                args=validated_args,
                summary=f"[{self.profile.name}] {summary}",
                diff_preview=diff,
                prompt_context=prompt_context,
                conversation_id=conversation_id,
            )
            return {"ok": True, "deferred": True, "request": req}

        if tool_name == "run_shell":
            run_res = self._run_cancellable_shell(str(validated_args.get("command", "")))
            out_txt = run_res.output
            if redact_output:
                out_txt = redact_secrets(out_txt, extra_secrets=self.parent.extra_secrets)
            self.append_audit(
                {
                    "kind": "tool_exec",
                    "tool": "run_shell",
                    "tier": int(tier),
                    "command": str(validated_args.get("command", "")),
                    "returncode": run_res.returncode,
                    "backend": run_res.backend,
                }
            )
            return {
                "ok": run_res.ok,
                "output": out_txt,
                "returncode": run_res.returncode,
                "backend": run_res.backend,
                "cancelled": run_res.returncode == 130,
            }

        # Rewrite relative path against scoped working_dir without mutating parent
        exec_args = dict(validated_args)
        if tool_name in ("read_file", "write_file", "edit_file") and self.project_root is not None:
            raw_p = Path(str(exec_args.get("path", ""))).expanduser()
            if not raw_p.is_absolute():
                exec_args["path"] = str((self.project_root / raw_p).resolve(strict=False))
        elif tool_name.startswith("dev_") and self.project_root is not None:
            raw_root = str(exec_args.get("project_root", "") or "").strip()
            exec_args["project_root"] = str(
                self.parent.path_policy.resolve_path(
                    raw_root, working_dir=self.project_root
                ).canonical
                if raw_root
                else self.project_root
            )

        return self.parent.execute_tool(
            tool_name,
            exec_args,
            preapproved=True,
            prompt_context=prompt_context,
            conversation_id=conversation_id,
            redact_output=redact_output,
        )


class SpecialistAgent:
    """Base specialist executing single steps strictly inside `ScopedAgentBroker`."""

    profile: SpecialistProfile

    def build_minimal_prompt(
        self,
        task: TaskRecord,
        step: TaskStep,
        prior_results: list[str],
    ) -> tuple[str, str]:
        """Construct minimal task-scoped prompt without unrelated user memory dumps."""
        sys_lines = [
            f"You are Sidr's {self.profile.display_name} specialist background agent.",
            self.profile.system_instructions,
            f"Permitted tools ONLY: {', '.join(sorted(self.profile.allowed_tools))}.",
            "Do not request or rely on unrelated user memory or tools outside your allowlist.",
        ]
        if task.project_root:
            sys_lines.append(f"Scoped project_root: {task.project_root}")

        user_lines = [
            f"Task Goal: {task.goal}",
            f"Current Step [{step.step_index}]: {step.title}",
        ]
        if prior_results:
            user_lines.append("Prior Step Results:")
            for idx, r in enumerate(prior_results[-4:]):
                user_lines.append(f"- [{idx}] {r[:300]}")
        if step.args:
            user_lines.append(f"Step Args: {json.dumps(step.args, ensure_ascii=False)}")
        return ("\n".join(sys_lines), "\n".join(user_lines))

    async def execute_step(
        self,
        task: TaskRecord,
        step: TaskStep,
        *,
        scoped_broker: ScopedAgentBroker,
        prior_results: list[str],
        cancel_check: Callable[[], bool],
        runner: Any = None,
        model_override: Any = None,
    ) -> AgentStepResult:
        try:
            scoped_broker.ensure_not_stopped()
        except EmergencyStopError as exc:
            return AgentStepResult(ok=False, error=str(exc), blocked=True)

        if cancel_check():
            return AgentStepResult(
                ok=False, error="Cancelled before step execution", cancelled=True
            )

        # 1. Explicit tool execution via ScopedAgentBroker -> SafetyBroker
        if step.tool_hint:
            can_preapprove = bool(
                task.plan_approved
                and step.tool_hint not in scoped_broker.profile.approval_required_tools
            )
            try:
                res = await asyncio.to_thread(
                    scoped_broker.execute_tool,
                    step.tool_hint,
                    dict(step.args),
                    preapproved=can_preapprove,
                    prompt_context=f"{task.goal} :: {step.title}",
                )
            except PermissionError as exc:
                return AgentStepResult(
                    ok=False,
                    error=str(exc),
                    blocked=True,
                    tool_used=step.tool_hint,
                )
            except Exception as exc:
                return AgentStepResult(
                    ok=False,
                    error=str(exc),
                    tool_used=step.tool_hint,
                )

            if res.get("deferred"):
                req = res["request"]
                return AgentStepResult(
                    ok=True,
                    deferred=True,
                    request_id=req.request_id,
                    output=f"Approval queued ({req.request_id}): {req.summary}",
                    tool_used=step.tool_hint,
                )
            if res.get("cancelled"):
                return AgentStepResult(
                    ok=False,
                    error=str(res.get("output") or "Step cancelled"),
                    cancelled=True,
                    tool_used=step.tool_hint,
                )
            if res.get("blocked"):
                return AgentStepResult(
                    ok=False,
                    error=str(res.get("output") or "Action blocked by policy"),
                    blocked=True,
                    tool_used=step.tool_hint,
                )
            if not res.get("ok"):
                return AgentStepResult(
                    ok=False,
                    error=str(res.get("output") or f"Tool {step.tool_hint} failed"),
                    tool_used=step.tool_hint,
                )
            return AgentStepResult(
                ok=True,
                output=str(res.get("output", "")),
                tool_used=step.tool_hint,
            )

        # 2. Optional scoped Pydantic-AI turn when a model_override is provided (never full memory)
        if model_override is not None and HAS_PYDANTIC_AI:
            from pydantic_ai import Agent, DeferredToolRequests

            sys_prompt, user_prompt = self.build_minimal_prompt(task, step, prior_results)
            tools = scoped_broker.registry.to_pydantic_tools(
                redact_output=not scoped_broker.local_only
            )
            p_agent: Agent[Any, Any] = Agent(
                model=model_override,
                output_type=[str, DeferredToolRequests],
                instructions=sys_prompt,
                deps_type=ScopedAgentBroker,
                tools=tools,
                name=f"sidr-{self.profile.name}",
            )
            try:
                run_res = await p_agent.run(user_prompt, deps=scoped_broker)
            except Exception as exc:
                return AgentStepResult(ok=False, error=str(exc))

            if isinstance(run_res.output, DeferredToolRequests) and run_res.output.approvals:
                call = run_res.output.approvals[0]
                call_args = call.args_as_dict()
                summary, diff = scoped_broker.parent._build_approval_summary(
                    call.tool_name, call_args
                )
                queued = scoped_broker.queue_approval(
                    tool_name=call.tool_name,
                    args=call_args,
                    summary=f"[{self.profile.name}] {summary}",
                    diff_preview=diff,
                    prompt_context=user_prompt,
                    tool_call_id=call.tool_call_id,
                )
                return AgentStepResult(
                    ok=True,
                    deferred=True,
                    request_id=queued.request_id,
                    output=queued.summary,
                    tool_used=call.tool_name,
                )

            return AgentStepResult(ok=True, output=str(run_res.output).strip())

        # 3. Deterministic offline fallback per specialist (zero LLM RAM)
        del runner
        return await self._run_offline_fallback(
            task, step, scoped_broker=scoped_broker, prior_results=prior_results
        )

    async def _run_offline_fallback(
        self,
        task: TaskRecord,
        step: TaskStep,
        *,
        scoped_broker: ScopedAgentBroker,
        prior_results: list[str],
    ) -> AgentStepResult:
        del task, scoped_broker, prior_results
        return AgentStepResult(
            ok=True,
            output=f"[{self.profile.name}] Completed step: {step.title}",
        )
