"""Composable V2 Agent runtime: Planning, Subagents, CodeMode, SummarizingCompaction & MCP."""

from __future__ import annotations

import ast
import asyncio
import json
import math
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from . import HAS_PYDANTIC_AI
from .broker import SafetyBroker, build_unified_diff
from .conversations import ConversationStore
from .events import emit_event
from .memory import MemoryStore
from .router import ProviderRouter, ResolvedProvider, collect_offline_diagnostics
from .skills import SkillLoader

if HAS_PYDANTIC_AI:
    from pydantic_ai import RunContext
else:  # pragma: no cover - stdlib-only fallback environments
    RunContext = Any  # type: ignore[assignment,misc]

MCP_CONFIG_PATH = Path.home() / ".config" / "sidr" / "mcp.json"


def load_mcp_servers(path: Path | None = None) -> list[dict[str, Any]]:
    """Read MCP server metadata from ~/.config/sidr/mcp.json with 0 idle processes spawned."""
    cfg_path = (path or MCP_CONFIG_PATH).expanduser()
    if not cfg_path.is_file():
        return []
    try:
        raw = json.loads(cfg_path.read_text(encoding="utf-8"))
        servers = raw.get("mcpServers") or raw.get("servers") or {}
        if not isinstance(servers, dict):
            return []
        out: list[dict[str, Any]] = []
        for name, spec in servers.items():
            if isinstance(spec, dict):
                out.append(
                    {
                        "name": str(name),
                        "command": spec.get("command", ""),
                        "args": spec.get("args", []),
                    }
                )
        return out
    except Exception:
        return []


def summarizing_compaction(
    history: list[dict[str, str]], keep_recent: int = 4, max_chars: int = 3500
) -> list[dict[str, str]]:
    """Compact older conversation turns into a crisp summary when context grows large."""
    total_chars = sum(len(m.get("content", "")) for m in history)
    if len(history) <= keep_recent or total_chars <= max_chars:
        return history
    older = history[:-keep_recent]
    recent = history[-keep_recent:]
    bullets: list[str] = []
    for item in older:
        role = item.get("role", "user")
        snippet = item.get("content", "").replace("\n", " ").strip()[:140]
        if snippet:
            bullets.append(f"[{role}] {snippet}")
    digest = "Earlier conversation summary:\n" + "\n".join(bullets[-8:])
    return [{"role": "system", "content": digest[: max_chars // 2]}] + recent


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
            # Comprehension variables are Load/Store names; validate Call targets separately
            continue
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and (
            not isinstance(node.func, ast.Name) or node.func.id not in allowed_funcs
        ):
            raise ValueError("Disallowed CodeMode function call")
    compiled = compile(tree, "<sidr-codemode>", "eval")
    result = eval(compiled, {"__builtins__": {}}, allowed_funcs)  # noqa: S307
    return repr(result)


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


def build_pydantic_model(resolved: ResolvedProvider) -> Any | None:
    """Construct a real Pydantic AI V2 Model instance for the resolved provider."""
    if not HAS_PYDANTIC_AI or resolved.provider == "offline":
        return None
    from pydantic_ai.models.anthropic import AnthropicModel
    from pydantic_ai.models.google import GoogleModel
    from pydantic_ai.models.openai import OpenAIChatModel
    from pydantic_ai.providers.anthropic import AnthropicProvider
    from pydantic_ai.providers.google import GoogleProvider
    from pydantic_ai.providers.openai import OpenAIProvider

    prov = resolved.provider
    if prov == "ollama":
        base = (resolved.endpoint or "http://127.0.0.1:11434").rstrip("/") + "/v1"
        return OpenAIChatModel(
            resolved.model,
            provider=OpenAIProvider(base_url=base, api_key="ollama"),
        )
    if prov == "llamacpp":
        base = (resolved.endpoint or "http://127.0.0.1:8080/v1").rstrip("/")
        return OpenAIChatModel(
            resolved.model or "local-model",
            provider=OpenAIProvider(base_url=base, api_key="llamacpp"),
        )
    if prov == "omniroute":
        base = (resolved.endpoint or "http://127.0.0.1:20128/v1").rstrip("/")
        if not base.endswith("/v1"):
            base = base + "/v1"
        return OpenAIChatModel(
            resolved.model or "auto",
            provider=OpenAIProvider(base_url=base, api_key=resolved.api_key or "auto"),
        )
    if prov == "openrouter":
        return OpenAIChatModel(
            resolved.model,
            provider=OpenAIProvider(
                base_url="https://openrouter.ai/api/v1",
                api_key=resolved.api_key or "missing",
            ),
        )
    if prov == "openai":
        return OpenAIChatModel(
            resolved.model,
            provider=OpenAIProvider(api_key=resolved.api_key or "missing"),
        )
    if prov == "anthropic":
        return AnthropicModel(
            resolved.model,
            provider=AnthropicProvider(api_key=resolved.api_key or "missing"),
        )
    if prov == "gemini":
        return GoogleModel(
            resolved.model,
            provider=GoogleProvider(api_key=resolved.api_key or "missing"),
        )
    return None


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
    return (f"{tool_name}: {json.dumps(args, ensure_ascii=False)[:180]}", "")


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
    ) -> None:
        self.broker = SafetyBroker(data_dir=data_dir, strictness=strictness)
        self.memory = MemoryStore(data_dir=data_dir, paused=memory_paused)
        self.conversations = ConversationStore(data_dir=data_dir)
        self.skills = SkillLoader(search_dirs=skills_dirs)
        self.router = ProviderRouter(secrets_path=secrets_path)
        self.mcp_servers = load_mcp_servers(mcp_path)

    def build_system_prompt(self, query: str) -> str:
        """Assemble <1,000-token base prompt + matched skill bodies + redacted memory."""
        parts = [
            (
                "You are Sidr AI, an ultra-fast Wayland desktop assistant operating under "
                "strict 4-tier safety."
            ),
            self.skills.build_index_prompt(),
        ]
        if self.mcp_servers:
            names = ", ".join(s["name"] for s in self.mcp_servers[:8])
            parts.append(f"Configured MCP servers (lazy): {names}")
        for s_name, s_body in self.skills.load_matched_bodies(query):
            parts.append(f"## Active Skill: {s_name}\n{s_body}")
        mem = self.memory.read_context()
        if mem:
            parts.append(mem)
        return "\n\n".join(parts)

    def build_pydantic_agent(self, model: Any, system_prompt: str) -> Any:
        """Instantiate a Pydantic AI V2 Agent with 4-tier HITL tools."""
        from pydantic_ai import (
            Agent,
            ApprovalRequired,
            DeferredToolRequests,
        )

        agent: Agent[SafetyBroker, str | DeferredToolRequests] = Agent(
            model=model,
            output_type=[str, DeferredToolRequests],
            instructions=system_prompt,
            deps_type=SafetyBroker,
            name="sidr-ai",
        )

        @agent.tool
        def system_diagnostics(ctx: RunContext[SafetyBroker]) -> str:
            """Collect Tier-0 CPU, memory, uptime, disk, GPU and Hyprland telemetry."""
            ctx.deps.append_audit({"kind": "tool_exec", "tool": "system_diagnostics"})
            return json.dumps(collect_offline_diagnostics(), ensure_ascii=False)

        @agent.tool
        def read_file(ctx: RunContext[SafetyBroker], path: str) -> str:
            """Read a UTF-8 file up to 16 KB (Tier 0)."""
            res = ctx.deps.execute_tool("read_file", {"path": path}, preapproved=True)
            return str(res.get("output", ""))

        @agent.tool
        def code_eval(ctx: RunContext[SafetyBroker], expression: str) -> str:
            """Evaluate a safe pure-Python math/list expression (Tier 0)."""
            ctx.deps.append_audit({"kind": "tool_exec", "tool": "code_eval", "expr": expression})
            return safe_code_mode_eval(expression)

        @agent.tool
        def write_file(ctx: RunContext[SafetyBroker], path: str, content: str) -> str:
            """Write content to a file with atomic backup snapshot (Tier 2/3 enforced)."""
            args = {"path": path, "content": content}
            tier = ctx.deps.classify_tool("write_file", args)
            if int(tier) >= 3:
                return "BLOCKED (Tier 3): privileged/system file writes are forbidden."
            if not ctx.tool_call_approved and ctx.deps.requires_approval(tier):
                raise ApprovalRequired(metadata={"tool": "write_file", "path": path})
            res = ctx.deps.execute_tool("write_file", args, preapproved=True)
            return str(res.get("output", ""))

        @agent.tool
        def edit_file(
            ctx: RunContext[SafetyBroker], path: str, target: str, replacement: str
        ) -> str:
            """Replace a target substring in a file with atomic backup snapshot."""
            args = {"path": path, "target": target, "replacement": replacement}
            tier = ctx.deps.classify_tool("edit_file", args)
            if int(tier) >= 3:
                return "BLOCKED (Tier 3): privileged/system file edits are forbidden."
            if not ctx.tool_call_approved and ctx.deps.requires_approval(tier):
                raise ApprovalRequired(metadata={"tool": "edit_file", "path": path})
            res = ctx.deps.execute_tool("edit_file", args, preapproved=True)
            return str(res.get("output", ""))

        @agent.tool
        def run_shell(ctx: RunContext[SafetyBroker], command: str) -> str:
            """Execute a shell command subject to 4-tier safety classification."""
            blocked = ctx.deps.is_tier3_blocked(command)
            if blocked:
                ctx.deps.append_audit(
                    {"kind": "blocked", "tool": "run_shell", "command": command}
                )
                return f"BLOCKED ({blocked})"
            tier = ctx.deps.classify_tool("run_shell", {"command": command})
            if not ctx.tool_call_approved and ctx.deps.requires_approval(tier):
                raise ApprovalRequired(metadata={"tool": "run_shell", "command": command})
            res = ctx.deps.execute_tool("run_shell", {"command": command}, preapproved=True)
            return str(res.get("output", ""))

        return agent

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
    ) -> dict[str, Any]:
        from pydantic_ai import AgentRunResultEvent, DeferredToolRequests
        from pydantic_ai.messages import (
            FunctionToolCallEvent,
            PartDeltaEvent,
            PartStartEvent,
            TextPart,
            TextPartDelta,
        )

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

        if use_non_stream:
            final_result = await agent.run(user_prompt, **run_kwargs)
        else:
            async with agent.run_stream_events(user_prompt, **run_kwargs) as events:
                async for ev in events:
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

        req = self.broker.load_request(request_id)
        if req is None or req.status != "pending":
            return self.broker.resolve_approval(request_id, approve=approve)
        if approve and not self.broker.verify_request_integrity(req):
            return self.broker.resolve_approval(request_id, approve=True)

        if req.pydantic_messages_json and req.tool_call_id and HAS_PYDANTIC_AI:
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
                try:
                    history = ModelMessagesTypeAdapter.validate_json(req.pydantic_messages_json)
                    results = DeferredToolResults()
                    results.approvals[req.tool_call_id] = (
                        ToolApproved()
                        if approve
                        else ToolDenied("Tool call denied by user in Sidr Dock Pill.")
                    )
                    agent = self.build_pydantic_agent(
                        p_model, self.build_system_prompt(req.prompt_context)
                    )
                    emit(
                        "tool_call",
                        tool=req.tool_name,
                        summary=("Approved: " if approve else "Denied: ") + req.request_id,
                    )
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
                        )
                    )
                    req.status = "executed" if approve else "denied"
                    self.broker._save_request(req)
                    self.broker.append_audit(
                        {
                            "kind": "approval_granted" if approve else "approval_denied",
                            "request_id": req.request_id,
                            "tool": req.tool_name,
                            "via": "pydantic_ai",
                        }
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
                    # Fall back cleanly to local deterministic execution if remote model fails
                    pass

        res_dict = self.broker.resolve_approval(request_id, approve=approve)
        if res_dict.get("ok"):
            out_txt = str(res_dict.get("output", ""))
            if req and req.conversation_id and out_txt:
                self.conversations.append_message(
                    req.conversation_id,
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

    def run_turn(self, req: AgentRequest, *, emit_stdout: bool = True) -> dict[str, Any]:
        """Execute a single prompt turn and emit structured JSONL events before exiting."""

        def emit(etype: str, **kw: Any) -> dict[str, Any]:
            if emit_stdout:
                return emit_event(etype, **kw)
            return {"type": etype, **kw}

        resolved = self.router.resolve(req.provider, req.model)
        if req.model_override is not None and resolved.provider == "offline":
            resolved = ResolvedProvider(provider="openai", model="test-model")
        emit(
            "thinking",
            provider=resolved.provider,
            model=resolved.model,
            pydantic_ai=HAS_PYDANTIC_AI,
        )

        # Build compact history & context cleanly
        ctx_lines: list[str] = []
        if req.context:
            if req.context.get("active_window"):
                ctx_lines.append(f"Active Window: {req.context['active_window']}")
            if req.context.get("clipboard"):
                ctx_lines.append(f"Clipboard: {str(req.context['clipboard'])[:600]}")
            if req.context.get("system_status"):
                diag = collect_offline_diagnostics()
                ctx_lines.append("System Telemetry: " + json.dumps(diag, ensure_ascii=False))

        convo_id = (req.conversation_id or "").strip()
        history_pairs = req.history
        if convo_id and history_pairs is None:
            history_pairs = self.conversations.get_history_pairs(convo_id)
        if convo_id and req.prompt.strip():
            self.conversations.append_message(convo_id, "user", req.prompt)

        # CodeMode quick expression evaluation (`py: ...`)
        if req.prompt.strip().lower().startswith("py:"):
            code_expr = req.prompt.strip()[3:].strip()
            emit("tool_call", tool="CodeMode", summary=code_expr)
            try:
                val = safe_code_mode_eval(code_expr)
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

        # Check explicit local command/write intents when no live model override is injected
        intent = (
            None
            if req.model_override is not None
            else self._detect_local_action_intent(req.prompt)
        )
        if intent:
            tool_name, tool_args = intent
            if tool_name == "system_diagnostics":
                emit("tool_call", tool="system_diagnostics", summary="Inspect CPU, RAM, GPU & disk")
                diag = collect_offline_diagnostics()
                ctx_lines.append("Diagnostics: " + json.dumps(diag, ensure_ascii=False))
            else:
                try:
                    tool_res = self.broker.execute_tool(
                        tool_name, tool_args, prompt_context=req.prompt
                    )
                except PermissionError as exc:
                    emit("error", message=str(exc))
                    return {"ok": False, "error": str(exc)}

                if tool_res.get("deferred"):
                    d_req = tool_res["request"]
                    if convo_id:
                        d_req.conversation_id = convo_id
                        self.broker._save_request(d_req)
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

        sys_prompt = self.build_system_prompt(req.prompt)
        if history_pairs:
            compacted = summarizing_compaction(history_pairs)
            hist_str = "\n".join(f"{m['role']}: {m['content']}" for m in compacted)
            ctx_lines.append("Conversation Context:\n" + hist_str)

        full_user_prompt = req.prompt
        if ctx_lines:
            full_user_prompt = "\n".join(ctx_lines) + "\n\nUser Query: " + req.prompt

        # Primary runtime: Real Pydantic AI V2 Agent whenever available & non-offline (or TestModel)
        pydantic_model = (
            req.model_override
            if req.model_override is not None
            else build_pydantic_model(resolved)
        )
        if pydantic_model is not None and HAS_PYDANTIC_AI:
            emitted_chunk = False

            def guarded_emit(etype: str, **kw: Any) -> dict[str, Any]:
                nonlocal emitted_chunk
                if etype == "chunk":
                    emitted_chunk = True
                return emit(etype, **kw)

            last_exc: Exception | None = None
            attempts = 2 if req.model_override is None else 1
            for attempt in range(attempts):
                try:
                    agent = self.build_pydantic_agent(pydantic_model, sys_prompt)
                    turn_res = asyncio.run(
                        self._run_pydantic_async(
                            agent,
                            full_user_prompt,
                            resolved,
                            guarded_emit,
                            conversation_id=convo_id,
                            prompt_context=full_user_prompt,
                        )
                    )
                    if turn_res.get("deferred"):
                        return turn_res
                    full_text = str(turn_res.get("text", "")).strip()
                    if req.prompt.strip().lower().startswith("remember:"):
                        note = req.prompt.split(":", 1)[1].strip()
                        if self.memory.remember(note):
                            emit(
                                "tool_call",
                                tool="memory",
                                summary="Saved redacted note to MEMORY.md",
                            )
                    if convo_id and full_text:
                        self.conversations.append_message(
                            convo_id,
                            "assistant",
                            full_text,
                            provider=resolved.provider,
                            model=resolved.model,
                        )
                    emit("done", provider=resolved.provider, model=resolved.model, text=full_text)
                    return turn_res
                except Exception as exc:
                    last_exc = exc
                    err_low = str(exc).lower()
                    transient = any(
                        tok in err_low
                        for tok in (
                            "502",
                            "503",
                            "504",
                            "429",
                            "timeout",
                            "timed out",
                            "eai_again",
                            "connection",
                            "reset",
                        )
                    )
                    if attempt == 0 and attempts > 1 and not emitted_chunk and transient:
                        time.sleep(0.8)
                        continue
                    break

            err_msg = f"{resolved.provider} ({resolved.model}) error: {last_exc}"
            self.broker.append_audit(
                {
                    "kind": "provider_error",
                    "provider": resolved.provider,
                    "model": resolved.model,
                    "error": str(last_exc),
                }
            )
            emit("error", message=err_msg)
            return {
                "ok": False,
                "provider": resolved.provider,
                "model": resolved.model,
                "error": err_msg,
            }

        # Pure-stdlib streaming Router / Offline Diagnostics fallback
        chunks: list[str] = []
        try:
            for ch in self.router.stream_chat(resolved, sys_prompt, full_user_prompt):
                chunks.append(ch)
                emit("chunk", text=ch)
        except Exception as exc:
            err_msg = f"{resolved.provider} ({resolved.model}) error: {exc}"
            self.broker.append_audit(
                {
                    "kind": "provider_error",
                    "provider": resolved.provider,
                    "model": resolved.model,
                    "error": str(exc),
                }
            )
            emit("error", message=err_msg)
            return {
                "ok": False,
                "provider": resolved.provider,
                "model": resolved.model,
                "error": err_msg,
            }

        full_text = "".join(chunks).strip()
        if req.prompt.strip().lower().startswith("remember:"):
            note = req.prompt.split(":", 1)[1].strip()
            if self.memory.remember(note):
                emit("tool_call", tool="memory", summary="Saved redacted note to MEMORY.md")
        if convo_id and full_text and resolved.provider != "offline":
            self.conversations.append_message(
                convo_id,
                "assistant",
                full_text,
                provider=resolved.provider,
                model=resolved.model,
            )
        emit("done", provider=resolved.provider, model=resolved.model, text=full_text)
        return {
            "ok": True,
            "provider": resolved.provider,
            "model": resolved.model,
            "text": full_text,
        }
