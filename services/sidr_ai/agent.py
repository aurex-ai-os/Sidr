"""Composable V2 Agent runtime: Planning, Subagents, CodeMode, SummarizingCompaction & MCP."""

from __future__ import annotations

import asyncio
import json
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from ai_shell.config import ShellConfig, load_config

from . import HAS_PYDANTIC_AI
from .agents import BackgroundAgentManager
from .broker import EmergencyStopError, SafetyBroker, build_unified_diff
from .conversations import ConversationStore
from .events import emit_event
from .mcp import McpManager, load_mcp_json_servers
from .memory import MemoryStore, MemoryWriteResult
from .providers import (
    SECRETS_ENV_PATH,
    AttemptOutcome,
    FailoverOrchestrator,
    LocalOnlyPolicyError,
    ProviderRouter,
    ResolvedProvider,
    TurnCancelledError,
    build_pydantic_model,
    classify_task,
)
from .runtime import TaskManager, TaskPlanner
from .runtime.context import (
    ContextAssembler,
    compact_conversation_history,
    detect_project_scope,
)
from .security import extract_secrets_from_env_file, redact_secrets
from .skills import SkillLoader
from .tools import safe_code_mode_eval as safe_code_mode_eval
from .visual import (
    VisualPayload,
    build_diagnostics_visual,
    build_task_plan_visual,
    parse_visual_payload,
    redact_visual_payload,
)

if HAS_PYDANTIC_AI:
    pass
else:  # pragma: no cover - stdlib-only fallback environments
    pass

MCP_CONFIG_PATH = Path.home() / ".config" / "sidr" / "mcp.json"


def load_mcp_servers(path: Path | None = None) -> list[dict[str, Any]]:
    """Read MCP server metadata from ~/.config/sidr/mcp.json with 0 idle processes spawned."""
    servers, _ = load_mcp_json_servers(path or MCP_CONFIG_PATH)
    return [
        {
            "name": s.name,
            "transport": s.transport,
            "enabled": s.enabled,
            "command": s.command,
            "args": list(s.args),
            "url": s.url,
            "default_tier": int(s.default_tier),
        }
        for s in servers
    ]


def summarizing_compaction(
    history: list[dict[str, str]], keep_recent: int = 4, max_chars: int = 3500
) -> list[dict[str, str]]:
    """Compact older conversation turns into structured decisions/tasks + recent history."""
    total_chars = sum(len(m.get("content", "")) for m in history)
    if len(history) <= keep_recent or total_chars <= max_chars:
        return history
    comp = compact_conversation_history(
        history,
        max_tokens=max(64, max_chars // 4),
        keep_recent=keep_recent,
        strict_token_cap=False,
    )
    return comp.messages


@dataclass(slots=True)
class AgentRequest:
    """Single on-demand turn payload passed by Quickshell Dock AI Pill or CLI."""

    prompt: str
    provider: str = "auto"
    model: str = ""
    strictness: str = "balanced"
    memory_paused: bool = False
    context: dict[str, Any] | None = None
    history: list[dict[str, str]] | None = None
    conversation_id: str = ""
    model_override: Any = None
    failover_enabled: bool | None = None
    max_retries_per_provider: int | None = None
    requires_tools: bool | None = None
    requires_vision: bool | None = None
    task_type: str | None = None
    cancel_check: Callable[[], bool] | None = None
    lite_mode: bool | None = None


class _PartialStreamFailure(RuntimeError):
    """Signals a failure after chunks/tool events already streamed to stdout."""

    emitted_side_effect = True


def _summarize_tool_args(tool_name: str, args: dict[str, Any]) -> tuple[str, str]:
    """Return (human_summary, unified_diff_preview) for DeferredToolRequests cards."""
    if tool_name in ("write_file", "edit_file"):
        target_p = Path(str(args.get("path", ""))).expanduser()
        diff = build_unified_diff(
            target_p,
            new_content=str(args.get("content", "")),
            replace_target=str(args.get("target", "")),
            replacement=str(args.get("replacement", "")),
        )
        return (f"Modify file {target_p}", diff)
    if tool_name == "run_shell":
        return (f"Run command: {args.get('command', '')}", "")
    if tool_name == "dev_git_commit":
        return (f"Git commit: {args.get('message', '')}", "")
    if tool_name == "dev_git_branch":
        return (f"Git branch {args.get('action', 'create')}: {args.get('branch_name', '')}", "")
    if tool_name == "dev_run_tests":
        return (f"Run developer command: {args.get('command') or args.get('kind', 'auto')}", "")
    if tool_name == "capture_screen":
        return (f"Capture screen ({args.get('mode', 'region')})", "")
    if tool_name == "ocr_screen":
        return (f"OCR screen ({args.get('mode', 'region')})", "")
    if tool_name == "analyze_screen":
        return (f"Analyze screen ({args.get('mode', 'region')})", "")
    if tool_name == "desktop_window_action":
        win_tgt = args.get("target") or args.get("workspace", "")
        return (f"Window {args.get('action', 'focus')} {win_tgt}".strip(), "")
    if tool_name == "desktop_input_action":
        return (f"Desktop input {args.get('action', 'click')}", "")
    return (f"{tool_name}: {json.dumps(args, ensure_ascii=False)[:180]}", "")


def _map_effort_to_thinking(effort: str | None) -> Any:
    """Map Sidr `effort_levels` entry to PydanticAI `ModelSettings['thinking']`."""
    norm = (effort or "").strip().lower()
    if not norm:
        return None
    if norm == "off":
        return False
    if norm in ("low", "medium", "high", "xhigh"):
        return norm
    if norm in ("max", "ultra"):
        return "max"
    return None


class SidrAgentRunner:
    """Zero-idle-RAM orchestrator powered by Pydantic AI V2 + stdlib offline fallback."""

    def __init__(
        self,
        *,
        data_dir: Path | None = None,
        secrets_path: Path | None = None,
        skills_dirs: list[Path] | None = None,
        mcp_path: Path | None = None,
        strictness: str = "balanced",
        memory_paused: bool = False,
        config: ShellConfig | None = None,
        config_path: Path | None = None,
        local_only: bool | None = None,
        provider_priority: list[str] | None = None,
        failover_enabled: bool | None = None,
        max_retries_per_provider: int | None = None,
        retry_delay_s: float = 0.25,
        model_factory: Callable[[ResolvedProvider], Any] | None = None,
        clock: Callable[[], float] | None = None,
        working_dir: Path | None = None,
        approval_ttl_s: float = 300.0,
        sandbox_mode: str = "auto",
    ) -> None:
        self.config = config if config is not None else load_config(config_path)
        env_secrets = extract_secrets_from_env_file((secrets_path or SECRETS_ENV_PATH).expanduser())
        self.broker = SafetyBroker(
            data_dir=data_dir,
            strictness=strictness,
            config=self.config,
            working_dir=working_dir,
            approval_ttl_s=approval_ttl_s,
            sandbox_mode=sandbox_mode,
            clock=clock,
            extra_secrets=env_secrets,
        )
        effective_mem_paused = bool(memory_paused or self.config.ai.memory_paused)
        self.memory = MemoryStore(
            data_dir=data_dir,
            paused=effective_mem_paused,
            extra_secrets=env_secrets,
            clock=clock,
        )
        self.conversations = ConversationStore(data_dir=data_dir)
        self.skills = SkillLoader(
            search_dirs=skills_dirs,
            disabled_skills=self.config.integrations.disabled_skills,
            enabled=self.config.integrations.skills_enabled,
            skills_dir_override=self.config.integrations.skills_dir,
        )
        self.router = ProviderRouter(
            secrets_path=secrets_path,
            config=self.config,
            local_only=local_only,
            provider_priority=provider_priority,
            failover_enabled=failover_enabled,
            max_retries_per_provider=max_retries_per_provider,
            data_dir=data_dir,
            clock=clock,
        )
        self.orchestrator = FailoverOrchestrator(
            self.router.registry,
            retry_delay_s=retry_delay_s,
        )
        self._model_factory = model_factory
        self._working_dir = working_dir
        self.mcp_manager = McpManager(
            config=self.config,
            mcp_path=mcp_path,
            local_only=self.router.local_only,
            extra_secrets=env_secrets,
            clock=clock,
        )
        if self.mcp_manager.servers:
            self.mcp_manager.discover_and_register(self.broker.registry, broker=self.broker)
        self.mcp_servers = self.mcp_manager.server_summaries()
        self.context_assembler = ContextAssembler(
            memory=self.memory,
            skills=self.skills,
            mcp_servers=self.mcp_servers,
            working_dir=working_dir,
        )
        self.task_manager = TaskManager(data_dir=data_dir, clock=clock)
        self.planner = TaskPlanner(broker=self.broker, config=self.config)
        self.agent_manager = BackgroundAgentManager(
            broker=self.broker,
            task_manager=self.task_manager,
            planner=self.planner,
            config=self.config,
            runner=self,
        )

    def run_background_task(
        self,
        goal: str,
        *,
        title: str = "",
        specialist: str = "auto",
        project_root: str = "",
        explicit_steps: list[dict[str, Any]] | None = None,
        auto_approve_plan: bool = False,
        execute: bool = True,
        model_override: Any = None,
        emit_stdout: bool = True,
        conversation_id: str = "",
    ) -> dict[str, Any]:
        """Plan and optionally run a background multi-step task inside `SafetyBroker`."""

        def emit(etype: str, **kw: Any) -> dict[str, Any]:
            if emit_stdout:
                return emit_event(etype, **kw)
            return {"type": etype, **kw}

        mgr = BackgroundAgentManager(
            broker=self.broker,
            task_manager=self.task_manager,
            planner=self.planner,
            config=self.config,
            runner=self,
            emit_fn=emit,
        )
        if not self.config.agents.enabled:
            msg = "Background agents are disabled (`agents.enabled=false`)."
            emit("error", message=msg)
            return {"ok": False, "error": msg}

        try:
            task_rec, plan = mgr.plan_task(
                goal,
                title=title,
                specialist=specialist,
                project_root=project_root or (str(self._working_dir) if self._working_dir else ""),
                explicit_steps=explicit_steps,
                auto_approve_plan=auto_approve_plan,
            )
        except Exception as exc:
            emit("error", message=str(exc))
            return {"ok": False, "error": str(exc)}

        if task_rec.requires_plan_approval and not task_rec.plan_approved:
            preview = TaskPlanner.preview_plan(plan)
            msg = f"Task `{task_rec.task_id}` awaits plan approval:\n{preview}"
            vis_plan = build_task_plan_visual(task_rec)
            self._emit_visual(emit, vis_plan)
            if conversation_id:
                self.conversations.append_message(
                    conversation_id, "assistant", msg, provider="local", model="task-planner"
                )
            emit("chunk", text=msg + "\n")
            emit("done", provider="local", model="task-planner", text=msg)
            return {
                "ok": True,
                "deferred": True,
                "awaiting_plan_approval": True,
                "task_id": task_rec.task_id,
                "task": task_rec.to_dict(),
                "visual": vis_plan.model_dump(),
                "text": msg,
            }

        if execute:
            task_rec = asyncio.run(
                mgr.execute_task(task_rec.task_id, model_override=model_override)
            )

        out_txt = (
            task_rec.summary
            or task_rec.error
            or f"Task `{task_rec.task_id}` status: {task_rec.status}"
        )
        vis_done = build_task_plan_visual(task_rec)
        self._emit_visual(emit, vis_done)
        if conversation_id:
            self.conversations.append_message(
                conversation_id, "assistant", out_txt, provider="local", model="background-agent"
            )
        ok_flag = task_rec.status in ("COMPLETED", "AWAITING_TOOL_APPROVAL", "PAUSED")
        if ok_flag:
            emit("chunk", text=out_txt + "\n")
            emit("done", provider="local", model="background-agent", text=out_txt)
        else:
            emit("error", message=out_txt)
        return {
            "ok": ok_flag,
            "task_id": task_rec.task_id,
            "status": task_rec.status,
            "deferred": task_rec.status == "AWAITING_TOOL_APPROVAL",
            "task": task_rec.to_dict(),
            "visual": vis_done.model_dump(),
            "text": out_txt,
        }

    def build_system_prompt(self, query: str, *, project_scope: str | None = None) -> str:
        """Assemble base prompt + matched skill bodies + ranked redacted SQLite memory."""
        assembled = self.context_assembler.assemble(
            prompt=query,
            context_window=32768,
            desktop_context={"project_scope": project_scope} if project_scope else None,
        )
        return assembled.system_prompt

    def build_pydantic_agent(
        self, model: Any, system_prompt: str, *, redact_output: bool = False
    ) -> Any:
        """Instantiate a Pydantic AI V2 Agent bound dynamically to the central ToolRegistry."""
        from pydantic_ai import Agent, DeferredToolRequests

        tools = self.broker.registry.to_pydantic_tools(redact_output=redact_output)
        return Agent(
            model=model,
            output_type=[str, DeferredToolRequests],
            instructions=system_prompt,
            deps_type=SafetyBroker,
            tools=tools,
            name="sidr-ai",
        )

    def _detect_local_action_intent(self, prompt: str) -> tuple[str, dict[str, Any]] | None:
        """Detect explicit prefix requests for instant offline diagnostics/HITL testing."""
        low = prompt.strip().lower()
        if any(
            k in low
            for k in (
                "system status",
                "diagnostics",
                "cpu",
                "ram usage",
                "gpu temp",
                "health check",
            )
        ):
            return ("system_diagnostics", {})
        if low.startswith("run command:") or low.startswith("run shell:"):
            cmd = prompt.split(":", 1)[1].strip()
            return ("run_shell", {"command": cmd})
        if low.startswith("write note:") or low.startswith("save note:"):
            txt = prompt.split(":", 1)[1].strip()
            dest = Path.home() / ".local" / "share" / "sidr" / "ai-note.md"
            return ("write_file", {"path": str(dest), "content": txt + "\n"})
        return None

    async def _run_pydantic_async(
        self,
        agent: Any,
        user_prompt: str | None,
        resolved: ResolvedProvider,
        emit: Any,
        *,
        message_history: Any = None,
        deferred_tool_results: Any = None,
        conversation_id: str = "",
        prompt_context: str = "",
        cancel_check: Callable[[], bool] | None = None,
        active_effort: str | None = None,
    ) -> dict[str, Any]:
        from pydantic_ai import AgentRunResultEvent, DeferredToolRequests
        from pydantic_ai.messages import (
            FunctionToolCallEvent,
            PartDeltaEvent,
            PartStartEvent,
            TextPart,
            TextPartDelta,
        )

        if cancel_check is not None and cancel_check():
            raise TurnCancelledError("Cancelled before model execution")

        chunks: list[str] = []
        final_result: Any = None
        use_non_stream = (
            agent.model.__class__.__name__ == "FunctionModel"
            and getattr(agent.model, "stream_function", None) is None
        )
        run_kwargs: dict[str, Any] = {"deps": self.broker}
        if message_history is not None:
            run_kwargs["message_history"] = message_history
        if deferred_tool_results is not None:
            run_kwargs["deferred_tool_results"] = deferred_tool_results
        thinking_val = _map_effort_to_thinking(active_effort)
        if thinking_val is not None and agent.model.__class__.__name__ != "FunctionModel":
            run_kwargs["model_settings"] = {"thinking": thinking_val}

        if use_non_stream:
            final_result = await agent.run(user_prompt, **run_kwargs)
        else:
            async with agent.run_stream_events(user_prompt, **run_kwargs) as events:
                async for ev in events:
                    if cancel_check is not None and cancel_check():
                        raise TurnCancelledError("Cancelled during streamed response")
                    if isinstance(ev, PartStartEvent) and isinstance(ev.part, TextPart):
                        if ev.part.content:
                            chunks.append(ev.part.content)
                            emit("chunk", text=ev.part.content)
                    elif isinstance(ev, PartDeltaEvent) and isinstance(ev.delta, TextPartDelta):
                        if ev.delta.content_delta:
                            chunks.append(ev.delta.content_delta)
                            emit("chunk", text=ev.delta.content_delta)
                    elif isinstance(ev, FunctionToolCallEvent):
                        args_dict = ev.part.args_as_dict()
                        summary, _ = _summarize_tool_args(ev.part.tool_name, args_dict)
                        emit("tool_call", tool=ev.part.tool_name, summary=summary)
                    elif isinstance(ev, AgentRunResultEvent):
                        final_result = ev.result

        if final_result is not None and isinstance(final_result.output, DeferredToolRequests):
            approvals = final_result.output.approvals
            if approvals:
                call = approvals[0]
                args_dict = call.args_as_dict()
                summary, diff_preview = _summarize_tool_args(call.tool_name, args_dict)
                msg_json = final_result.all_messages_json().decode("utf-8")
                queued = self.broker.queue_approval(
                    tool_name=call.tool_name,
                    args=args_dict,
                    summary=summary,
                    diff_preview=diff_preview,
                    prompt_context=prompt_context or (user_prompt or ""),
                    tool_call_id=call.tool_call_id,
                    pydantic_messages_json=msg_json,
                    provider=resolved.provider,
                    model=resolved.model,
                    conversation_id=conversation_id,
                )
                emit(
                    "approval_required",
                    request_id=queued.request_id,
                    tier=queued.tier,
                    tool=queued.tool_name,
                    summary=queued.summary,
                    diff_preview=queued.diff_preview,
                )
                return {
                    "ok": True,
                    "deferred": True,
                    "request_id": queued.request_id,
                    "tier": queued.tier,
                    "summary": queued.summary,
                    "provider": resolved.provider,
                    "model": resolved.model,
                }

        full_text = "".join(chunks).strip()
        if not full_text and final_result is not None and isinstance(final_result.output, str):
            full_text = final_result.output.strip()
            if full_text:
                emit("chunk", text=full_text)
        return {
            "ok": True,
            "provider": resolved.provider,
            "model": resolved.model,
            "text": full_text,
        }

    def resume_deferred(
        self,
        request_id: str,
        *,
        approve: bool,
        model_override: Any = None,
        emit_stdout: bool = True,
    ) -> dict[str, Any]:
        """Resume a paused Pydantic AI V2 DeferredToolRequests turn (or stdlib broker)."""

        def emit(etype: str, **kw: Any) -> dict[str, Any]:
            if emit_stdout:
                return emit_event(etype, **kw)
            return {"type": etype, **kw}

        if approve and self.broker.is_emergency_stopped():
            st = self.broker.emergency_stop_status()
            msg = f"Execution halted by emergency stop ({st.get('reason', 'stopped')})."
            emit("error", emergency_stopped=True, message=msg)
            return {
                "ok": False,
                "approved": False,
                "stopped": True,
                "request_id": request_id,
                "error": msg,
            }

        pre_req = self.broker.load_request(request_id)
        if pre_req is None or pre_req.status != "pending":
            res_invalid = self.broker.resolve_approval(request_id, approve=approve)
            emit("error", message=str(res_invalid.get("error", "Approval failed")))
            return res_invalid

        if (
            pre_req.pydantic_messages_json
            and pre_req.tool_call_id
            and HAS_PYDANTIC_AI
        ):
            outcome, req, reason = self.broker.claim_approval(request_id, approve=approve)
            if outcome in ("missing", "already_resolved"):
                err = {"ok": False, "error": reason, "request_id": request_id}
                emit("error", message=reason)
                return err
            if outcome in ("tampered", "expired") and req is not None:
                err = {
                    "ok": False,
                    "approved": False,
                    "request_id": req.request_id,
                    "tool": req.tool_name,
                    "status": req.status,
                    "error": reason,
                }
                emit("error", message=reason)
                return err
            assert req is not None

            from pydantic_ai import (
                DeferredToolResults,
                ToolApproved,
                ToolDenied,
            )
            from pydantic_ai.messages import ModelMessagesTypeAdapter

            resolved = self.router.resolve(req.provider or "auto", req.model or "")
            p_model = (
                model_override
                if model_override is not None
                else build_pydantic_model(resolved)
            )
            if p_model is not None:
                is_local_cand = (
                    resolved.provider == "offline" or resolved.resolved_capabilities().is_local
                )
                sys_prompt = self.build_system_prompt(req.prompt_context)
                if not is_local_cand:
                    sys_prompt = redact_secrets(
                        sys_prompt, extra_secrets=self.broker.extra_secrets
                    )
                try:
                    history = ModelMessagesTypeAdapter.validate_json(req.pydantic_messages_json)
                    results = DeferredToolResults()
                    results.approvals[req.tool_call_id] = (
                        ToolApproved()
                        if approve
                        else ToolDenied("Tool call denied by user in Sidr Dock Pill.")
                    )
                    agent = self.build_pydantic_agent(
                        p_model, sys_prompt, redact_output=not is_local_cand
                    )
                    emit(
                        "tool_call",
                        tool=req.tool_name,
                        summary=("Approved: " if approve else "Denied: ") + req.request_id,
                    )
                    self.broker.selected_model_capabilities = resolved.resolved_capabilities()
                    self.broker.event_sink = emit
                    try:
                        res_turn = asyncio.run(
                            self._run_pydantic_async(
                                agent,
                                None,
                                resolved,
                                emit,
                                message_history=history,
                                deferred_tool_results=results,
                                conversation_id=req.conversation_id,
                                prompt_context=req.prompt_context,
                                cancel_check=self.broker.is_emergency_stopped,
                            )
                        )
                    finally:
                        self.broker.selected_model_capabilities = None
                        self.broker.event_sink = None
                    self.broker.set_request_terminal_status(
                        req.request_id, "executed" if approve else "denied"
                    )
                    if res_turn.get("deferred"):
                        return {
                            "ok": True,
                            "approved": approve,
                            "deferred": True,
                            "request_id": res_turn.get("request_id", ""),
                            "tool": req.tool_name,
                            "via": "pydantic_ai",
                        }

                    out_text = str(res_turn.get("text", "")).strip()
                    if req.conversation_id and out_text:
                        self.conversations.append_message(
                            req.conversation_id,
                            "assistant",
                            out_text,
                            provider=resolved.provider,
                            model=resolved.model,
                        )
                    emit("done", provider=resolved.provider, model=resolved.model, text=out_text)
                    return {
                        "ok": True,
                        "approved": approve,
                        "request_id": req.request_id,
                        "tool": req.tool_name,
                        "output": out_text,
                        "via": "pydantic_ai",
                    }
                except Exception as exc:
                    self.broker.append_audit(
                        {
                            "kind": "approval_resume_error",
                            "request_id": req.request_id,
                            "tool": req.tool_name,
                            "error": str(exc),
                        }
                    )
                    if not approve:
                        return {
                            "ok": True,
                            "approved": False,
                            "request_id": req.request_id,
                            "tool": req.tool_name,
                            "output": "Action denied by user.",
                        }
                    self.broker.selected_model_capabilities = resolved.resolved_capabilities()
                    self.broker.event_sink = emit
                    try:
                        res_exec = self.broker.execute_tool(
                            req.tool_name, req.args, preapproved=True
                        )
                    finally:
                        self.broker.selected_model_capabilities = None
                        self.broker.event_sink = None
                    self.broker.set_request_terminal_status(
                        req.request_id, "executed" if res_exec.get("ok") else "failed"
                    )
                    out_fallback = str(res_exec.get("output", ""))
                    if res_exec.get("ok"):
                        emit("chunk", text=out_fallback)
                        emit("done", provider="broker", model="4-tier-safety", text=out_fallback)
                    else:
                        emit("error", message=out_fallback or "Approval execution failed")
                    return {
                        "ok": bool(res_exec.get("ok")),
                        "approved": True,
                        "request_id": req.request_id,
                        "tool": req.tool_name,
                        "output": out_fallback,
                        "snapshot": res_exec.get("snapshot", ""),
                    }

        res_dict = self.broker.resolve_approval(request_id, approve=approve)
        if res_dict.get("ok"):
            out_txt = str(res_dict.get("output", ""))
            if pre_req.conversation_id and out_txt:
                self.conversations.append_message(
                    pre_req.conversation_id,
                    "assistant",
                    out_txt,
                    provider="broker",
                    model="4-tier-safety",
                )
            emit(
                "tool_call",
                tool=res_dict.get("tool", "action"),
                summary=("Approved: " if approve else "Denied: ") + request_id,
            )
            emit("chunk", text=out_txt)
            emit(
                "done",
                provider="broker",
                model="4-tier-safety",
                text=out_txt,
            )
        else:
            emit("error", message=str(res_dict.get("error", "Approval failed")))
        return res_dict

    def _emit_visual(self, emit: Any, visual: VisualPayload) -> dict[str, Any]:
        """Redact, validate, and emit a structured `visual.rendered` JSONL event."""
        safe_vis = redact_visual_payload(visual)
        vis_dict = safe_vis.model_dump()
        emit(
            "visual.rendered",
            visual_id=safe_vis.visual_id,
            title=safe_vis.title,
            summary=safe_vis.summary,
            alt_text=safe_vis.alt_text,
            fallback_markdown=safe_vis.fallback_markdown,
            visual=vis_dict,
        )
        return vis_dict

    def _construct_model(self, resolved: ResolvedProvider) -> Any | None:
        if self._model_factory is not None:
            return self._model_factory(resolved)
        return build_pydantic_model(resolved)

    def _emit_memory_outcome(
        self, emit: Any, outcome: MemoryWriteResult
    ) -> None:
        if outcome.action in ("added", "merged", "contradiction", "rejected_secret"):
            rec = outcome.record
            emit(
                "memory_updated",
                action=outcome.action,
                ok=outcome.ok,
                memory_id=rec.id if rec else "",
                category=rec.category if rec else "",
                project_scope=rec.project_scope if rec else None,
                content=rec.content if rec else "",
                contradicts_id=outcome.contradicts.id if outcome.contradicts else None,
                warning=outcome.warning,
                reason=outcome.reason,
            )

    def _run_single_candidate(
        self,
        cand: ResolvedProvider,
        *,
        sys_prompt: str,
        full_user_prompt: str,
        raw_prompt: str,
        convo_id: str,
        emit: Any,
        model_override: Any = None,
        cancel_check: Callable[[], bool] | None = None,
        assembled_window: int = 32768,
        desktop_context: dict[str, Any] | None = None,
        history_pairs: list[dict[str, str]] | None = None,
        extra_context_lines: list[str] | None = None,
        memory_paused: bool = False,
        lite_mode: bool = False,
        active_effort: str | None = None,
    ) -> AttemptOutcome:
        if (cancel_check is not None and cancel_check()) or self.broker.is_emergency_stopped():
            raise TurnCancelledError("Cancelled or emergency-stopped before provider turn")

        is_local_cand = cand.provider == "offline" or cand.resolved_capabilities().is_local
        if self.router.local_only and model_override is None and not is_local_cand:
            raise LocalOnlyPolicyError(
                f"Blocked by safety.local_only: {cand.provider} ({cand.model}) is non-local."
            )

        cand_window = cand.resolved_capabilities().context_window
        if lite_mode:
            cand_window = min(cand_window, 12000)
        if cand_window < assembled_window:
            reassembled = self.context_assembler.assemble(
                prompt=raw_prompt,
                context_window=cand_window,
                desktop_context=desktop_context,
                history=history_pairs,
                extra_context_lines=extra_context_lines or (),
                memory_paused=memory_paused,
            )
            outbound_sys = reassembled.system_prompt
            outbound_user = reassembled.user_prompt
        else:
            outbound_sys = sys_prompt
            outbound_user = full_user_prompt

        if not is_local_cand:
            outbound_sys = redact_secrets(outbound_sys, extra_secrets=self.broker.extra_secrets)
            outbound_user = redact_secrets(outbound_user, extra_secrets=self.broker.extra_secrets)

        def effective_cancel() -> bool:
            if self.broker.is_emergency_stopped():
                return True
            return bool(cancel_check()) if cancel_check is not None else False

        emitted_side_effect = False

        def guarded_emit(etype: str, **kw: Any) -> dict[str, Any]:
            nonlocal emitted_side_effect
            if etype in ("chunk", "tool_call", "approval_required"):
                emitted_side_effect = True
            res_ev: dict[str, Any] = emit(etype, **kw)
            return res_ev

        pydantic_model = (
            model_override if model_override is not None else self._construct_model(cand)
        )
        try:
            if pydantic_model is not None and HAS_PYDANTIC_AI:
                agent = self.build_pydantic_agent(
                    pydantic_model, outbound_sys, redact_output=not is_local_cand
                )
                self.broker.selected_model_capabilities = cand.resolved_capabilities()
                self.broker.event_sink = guarded_emit
                try:
                    turn_res = asyncio.run(
                        self._run_pydantic_async(
                            agent,
                            outbound_user,
                            cand,
                            guarded_emit,
                            conversation_id=convo_id,
                            prompt_context=outbound_user,
                            cancel_check=effective_cancel,
                            active_effort=active_effort,
                        )
                    )
                finally:
                    self.broker.selected_model_capabilities = None
                    self.broker.event_sink = None
                return AttemptOutcome(result=turn_res, emitted_side_effect=emitted_side_effect)

            chunks: list[str] = []
            for ch in self.router.stream_chat(cand, outbound_sys, outbound_user):
                if effective_cancel():
                    raise TurnCancelledError("Cancelled during stdlib stream")
                chunks.append(ch)
                guarded_emit("chunk", text=ch)
            full_text = "".join(chunks).strip()
            return AttemptOutcome(
                result={
                    "ok": True,
                    "provider": cand.provider,
                    "model": cand.model,
                    "text": full_text,
                },
                emitted_side_effect=emitted_side_effect,
            )
        except (asyncio.CancelledError, KeyboardInterrupt, TurnCancelledError, EmergencyStopError):
            raise
        except Exception as exc:
            if emitted_side_effect:
                raise _PartialStreamFailure(str(exc)) from exc
            raise

    def run_turn(self, req: AgentRequest, *, emit_stdout: bool = True) -> dict[str, Any]:
        """Run a prompt turn with task-aware routing and bounded cross-provider failover."""

        def emit(etype: str, **kw: Any) -> dict[str, Any]:
            if emit_stdout:
                return emit_event(etype, **kw)
            return {"type": etype, **kw}

        if self.broker.is_emergency_stopped():
            st = self.broker.emergency_stop_status()
            msg = (
                f"Execution halted by emergency stop ({st.get('reason', 'stopped')}). "
                "Run `sidr stop --clear` to resume."
            )
            emit("error", emergency_stopped=True, message=msg)
            return {"ok": False, "stopped": True, "error": msg}

        turn_mem_paused = bool(req.memory_paused or self.memory.paused)
        extra_ctx_lines: list[str] = []

        convo_id = (req.conversation_id or "").strip()
        history_pairs = req.history
        if convo_id and history_pairs is None:
            history_pairs = self.conversations.get_history_pairs(convo_id)
        if convo_id and req.prompt.strip():
            self.conversations.append_message(convo_id, "user", req.prompt)

        # CodeMode quick expression evaluation (`py: ...`) routed exclusively through SafetyBroker
        if req.prompt.strip().lower().startswith("py:"):
            emit("thinking", provider="local", model="CodeMode", pydantic_ai=HAS_PYDANTIC_AI)
            code_expr = req.prompt.strip()[3:].strip()
            emit("tool_call", tool="CodeMode", summary=code_expr)
            try:
                tool_res = self.broker.execute_tool(
                    "code_eval", {"expression": code_expr}, preapproved=True
                )
                val = str(tool_res.get("output", ""))
                out_code = f"CodeMode result: `{val}`"
                if convo_id:
                    self.conversations.append_message(
                        convo_id, "assistant", out_code, provider="local", model="CodeMode"
                    )
                emit("chunk", text=out_code + "\n")
                emit("done", provider="local", model="CodeMode", text=out_code)
                return {"ok": True, "text": val, "provider": "local"}
            except Exception as exc:
                emit("error", message=str(exc))
                return {"ok": False, "error": str(exc)}

        # Explicit local `remember:` shortcut when memory is active (still passes secret check)
        prompt_stripped = req.prompt.strip()
        project_scope = detect_project_scope(req.prompt, req.context, self._working_dir)
        low_prompt = prompt_stripped.lower()
        if (
            low_prompt.startswith(("task:", "plan:", "delegate:"))
            and req.model_override is None
        ):
            goal_txt = prompt_stripped.split(":", 1)[1].strip()
            ctx_root = (
                str(req.context.get("project_root") or req.context.get("cwd") or "")
                if isinstance(req.context, dict)
                else ""
            )
            return self.run_background_task(
                goal_txt,
                project_root=ctx_root,
                emit_stdout=emit_stdout,
                conversation_id=convo_id,
            )

        if prompt_stripped.lower().startswith("remember:") and req.model_override is None:
            note = prompt_stripped.split(":", 1)[1].strip()
            if turn_mem_paused:
                msg = "Memory is currently paused (`ai.memory_paused=true`)."
                emit("chunk", text=msg + "\n")
                emit("done", provider="local", model="memory", text=msg)
                return {"ok": True, "provider": "local", "text": msg}
            mem_res = self.memory.add_memory(
                note,
                project_scope=project_scope,
                source="explicit_remember",
                reject_secrets=True,
                respect_pause=False,
            )
            self._emit_memory_outcome(emit, mem_res)
            if not mem_res.ok:
                err_txt = mem_res.reason or "Could not save memory."
                emit("error", message=err_txt)
                return {"ok": False, "provider": "local", "error": err_txt}
            assert mem_res.record is not None
            ack = f"Saved memory [{mem_res.record.category}]: {mem_res.record.content}"
            if mem_res.warning:
                ack += f"\nWarning: {mem_res.warning}"
            if convo_id:
                self.conversations.append_message(
                    convo_id, "assistant", ack, provider="local", model="memory"
                )
            emit("tool_call", tool="memory", summary=f"Saved [{mem_res.record.category}] to SQLite")
            emit("chunk", text=ack + "\n")
            emit("done", provider="local", model="memory", text=ack)
            return {
                "ok": True,
                "provider": "local",
                "model": "memory",
                "text": ack,
                "memory_result": mem_res.to_dict(),
            }

        # Check explicit local command/write intents when no live model override is injected
        pending_visual: VisualPayload | None = None
        if req.context and isinstance(req.context.get("visual"), dict):
            try:
                pending_visual = parse_visual_payload(req.context["visual"])
            except Exception:
                pending_visual = None

        intent = (
            None
            if req.model_override is not None
            else self._detect_local_action_intent(req.prompt)
        )
        if intent:
            tool_name, tool_args = intent
            if tool_name == "system_diagnostics":
                emit("tool_call", tool="system_diagnostics", summary="Inspect CPU, RAM, GPU & disk")
                diag_res = self.broker.execute_tool("system_diagnostics", {}, preapproved=True)
                raw_out = str(diag_res.get("output", "{}"))
                extra_ctx_lines.append("Diagnostics: " + raw_out)
                try:
                    diag_obj = (
                        diag_res.get("diagnostics")
                        if isinstance(diag_res.get("diagnostics"), dict)
                        else json.loads(raw_out)
                    )
                    if isinstance(diag_obj, dict):
                        pending_visual = build_diagnostics_visual(diag_obj)
                except Exception:
                    pass
            else:
                try:
                    tool_res = self.broker.execute_tool(
                        tool_name,
                        tool_args,
                        prompt_context=req.prompt,
                        conversation_id=convo_id,
                    )
                except PermissionError as exc:
                    emit("error", message=str(exc))
                    return {"ok": False, "error": str(exc)}

                if tool_res.get("deferred"):
                    d_req = tool_res["request"]
                    emit(
                        "approval_required",
                        request_id=d_req.request_id,
                        tier=d_req.tier,
                        tool=d_req.tool_name,
                        summary=d_req.summary,
                        diff_preview=d_req.diff_preview,
                    )
                    return {
                        "ok": True,
                        "deferred": True,
                        "request_id": d_req.request_id,
                        "tier": d_req.tier,
                        "summary": d_req.summary,
                    }

        task_req = classify_task(
            req.prompt,
            req.context,
            needs_tools=bool(req.requires_tools),
        )
        if req.requires_tools is not None:
            task_req.requires_tools = bool(req.requires_tools)
        if req.requires_vision is not None:
            task_req.requires_vision = bool(req.requires_vision)
        if req.task_type:
            task_req.task = req.task_type

        if req.model_override is not None:
            override_prov = req.provider if req.provider not in ("auto", "offline") else "openai"
            candidates = [
                ResolvedProvider(
                    provider=override_prov,
                    model=req.model or "test-model",
                )
            ]
            failover_flag = False
            retry_cap = 0
            active_slot = "default"
            active_effort: str | None = None
        else:
            pref_prov = req.provider
            pref_model = req.model
            active_slot = "default"
            active_effort = None
            if (pref_prov or "auto").strip().lower() == "auto" and not (pref_model or "").strip():
                slot_res, active_slot, active_effort = self.router.resolve_for_slot(
                    req.prompt,
                    req.context,
                    preferred_provider=pref_prov,
                    preferred_model=pref_model,
                    task_req=task_req,
                )
                if self.config.ai.hybrid_slots.get(active_slot):
                    pref_prov = slot_res.provider
                    pref_model = slot_res.model
            plan = self.router.plan_candidates(
                preferred_provider=pref_prov,
                preferred_model=pref_model,
                task_req=task_req,
                include_offline_fallback=True,
            )
            req_prov = (req.provider or "auto").strip().lower()
            if (
                req_prov not in ("auto", "offline")
                and plan.rejected.get(req_prov) == "blocked_by_local_only"
            ):
                msg = (
                    f"Blocked by safety.local_only policy: provider '{req_prov}' "
                    "or selected model requires external cloud access."
                )
                self.broker.append_audit(
                    {
                        "kind": "local_only_blocked",
                        "provider": req_prov,
                        "model": req.model,
                    }
                )
                emit(
                    "provider_status",
                    provider=req_prov,
                    model=req.model,
                    status="blocked",
                    reason="blocked_by_local_only",
                    is_local=False,
                )
                emit("error", message=msg)
                return {"ok": False, "provider": req_prov, "model": req.model, "error": msg}

            candidates = plan.candidates
            failover_flag = (
                bool(req.failover_enabled)
                if req.failover_enabled is not None
                else self.router.failover_enabled
            )
            retry_cap = (
                int(req.max_retries_per_provider)
                if req.max_retries_per_provider is not None
                else self.router.max_retries_per_provider
            )

        if not candidates:
            err_msg = f"No eligible provider satisfied request for '{req.provider}'."
            emit("error", message=err_msg)
            return {"ok": False, "provider": req.provider, "model": req.model, "error": err_msg}

        is_lite = (
            bool(req.lite_mode) if req.lite_mode is not None else bool(self.config.ai.lite_mode)
        )
        primary = candidates[0]
        primary_window = primary.resolved_capabilities().context_window
        if is_lite:
            primary_window = min(primary_window, 12000)
        assembled = self.context_assembler.assemble(
            prompt=req.prompt,
            context_window=primary_window,
            desktop_context=req.context,
            history=history_pairs,
            extra_context_lines=extra_ctx_lines,
            memory_paused=turn_mem_paused,
        )
        sys_prompt = assembled.system_prompt
        full_user_prompt = assembled.user_prompt

        emit(
            "thinking",
            provider=primary.provider,
            model=primary.model,
            pydantic_ai=HAS_PYDANTIC_AI,
            task=task_req.task,
            slot=active_slot,
            effort=active_effort,
            lite_mode=is_lite,
        )
        emit(
            "provider_status",
            provider=primary.provider,
            model=primary.model,
            status="active",
            is_local=primary.resolved_capabilities().is_local,
            task=task_req.task,
            slot=active_slot,
            effort=active_effort,
        )

        outcome = self.orchestrator.execute(
            candidates,
            lambda cand: self._run_single_candidate(
                cand,
                sys_prompt=sys_prompt,
                full_user_prompt=full_user_prompt,
                raw_prompt=req.prompt,
                convo_id=convo_id,
                emit=emit,
                model_override=req.model_override,
                cancel_check=req.cancel_check,
                assembled_window=primary_window,
                desktop_context=req.context,
                history_pairs=history_pairs,
                extra_context_lines=extra_ctx_lines,
                memory_paused=turn_mem_paused,
                lite_mode=is_lite,
                active_effort=active_effort,
            ),
            max_retries_per_provider=retry_cap,
            failover_enabled=failover_flag,
            emit=emit,
            cancel_check=req.cancel_check,
        )

        if not outcome.ok or outcome.selected is None:
            err_msg = outcome.error or "Provider turn failed."
            self.broker.append_audit(
                {
                    "kind": "provider_error",
                    "provider": candidates[-1].provider,
                    "model": candidates[-1].model,
                    "error": err_msg,
                    "cancelled": outcome.cancelled,
                }
            )
            emit("error", message=err_msg)
            return {
                "ok": False,
                "provider": candidates[-1].provider,
                "model": candidates[-1].model,
                "error": err_msg,
                "cancelled": outcome.cancelled,
                "failovers": outcome.failovers,
            }

        turn_res = outcome.result
        if turn_res.get("deferred"):
            return turn_res

        selected = outcome.selected
        full_text = str(turn_res.get("text", "")).strip()
        if not turn_mem_paused:
            if prompt_stripped.lower().startswith("remember:"):
                note = prompt_stripped.split(":", 1)[1].strip()
                mem_res = self.memory.add_memory(
                    note,
                    project_scope=assembled.project_scope,
                    source="explicit_remember",
                    reject_secrets=True,
                    respect_pause=False,
                )
                self._emit_memory_outcome(emit, mem_res)
                if mem_res.ok:
                    emit("tool_call", tool="memory", summary="Saved note to SQLite memory")
            else:
                extracted = self.memory.extract_from_turn(
                    req.prompt,
                    full_text,
                    project_scope=assembled.project_scope,
                )
                for ex_res in extracted:
                    self._emit_memory_outcome(emit, ex_res)
                from .memory.brain import PostTurnBrain

                PostTurnBrain(
                    memory_store=self.memory,
                    data_dir=getattr(self.memory, "data_dir", None),
                ).distill_turn(
                    prompt=req.prompt,
                    reply_text=full_text,
                    active_app=str((req.context or {}).get("active_window") or ""),
                )

        if convo_id and full_text and selected.provider != "offline":
            self.conversations.append_message(
                convo_id,
                "assistant",
                full_text,
                provider=selected.provider,
                model=selected.model,
            )

        # Parse optional ```sidr-visual ... ``` fenced JSON block if model returned one
        if pending_visual is None and "```sidr-visual" in full_text:
            try:
                block_body = full_text.split("```sidr-visual", 1)[1].split("```", 1)[0].strip()
                if block_body:
                    pending_visual = parse_visual_payload(block_body)
            except Exception:
                pending_visual = None

        emitted_vis: dict[str, Any] | None = None
        if pending_visual is not None:
            emitted_vis = self._emit_visual(emit, pending_visual)

        emit(
            "done",
            provider=selected.provider,
            model=selected.model,
            text=full_text,
            failover_count=len(outcome.failovers),
        )
        out_turn: dict[str, Any] = {
            "ok": True,
            "provider": selected.provider,
            "model": selected.model,
            "text": full_text,
            "failovers": outcome.failovers,
        }
        if emitted_vis is not None:
            out_turn["visual"] = emitted_vis
        return out_turn
