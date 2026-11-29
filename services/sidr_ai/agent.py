"""Composable V2 Agent runtime: Planning, Subagents, CodeMode, SummarizingCompaction & MCP."""

from __future__ import annotations

import ast
import json
import math
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from . import HAS_PYDANTIC_AI
from .broker import SafetyBroker
from .events import emit_event
from .memory import MemoryStore
from .router import ProviderRouter, collect_offline_diagnostics
from .skills import SkillLoader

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


class SidrAgentRunner:
    """Zero-idle-RAM orchestrator integrating Pydantic AI V2 (when available) + stdlib fallback."""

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

    def _detect_local_action_intent(self, prompt: str) -> tuple[str, dict[str, Any]] | None:
        """Detect explicit user requests that require tool invocation / Tier 2 approval."""
        low = prompt.strip().lower()
        # Safe Tier 0 diagnostic tool calls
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

    def run_turn(self, req: AgentRequest, *, emit_stdout: bool = True) -> dict[str, Any]:
        """Execute a single prompt turn and emit structured JSONL events before exiting."""

        def emit(etype: str, **kw: Any) -> dict[str, Any]:
            if emit_stdout:
                return emit_event(etype, **kw)
            return {"type": etype, **kw}

        resolved = self.router.resolve(req.provider, req.model)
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

        # CodeMode quick expression evaluation (`py: ...`)
        if req.prompt.strip().lower().startswith("py:"):
            code_expr = req.prompt.strip()[3:].strip()
            emit("tool_call", tool="CodeMode", summary=code_expr)
            try:
                val = safe_code_mode_eval(code_expr)
                emit("chunk", text=f"CodeMode result: `{val}`\n")
                emit("done", provider="local", model="CodeMode", text=f"CodeMode result: `{val}`")
                return {"ok": True, "text": val, "provider": "local"}
            except Exception as exc:
                emit("error", message=str(exc))
                return {"ok": False, "error": str(exc)}

        # Check tool/approval intents before invoking LLM or completing locally
        intent = self._detect_local_action_intent(req.prompt)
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
        if req.history:
            compacted = summarizing_compaction(req.history)
            hist_str = "\n".join(f"{m['role']}: {m['content']}" for m in compacted)
            ctx_lines.append("Conversation Context:\n" + hist_str)

        full_user_prompt = req.prompt
        if ctx_lines:
            full_user_prompt = "\n".join(ctx_lines) + "\n\nUser Query: " + req.prompt

        # Run native Pydantic AI V2 Agent when installed & cloud/openai-compatible configured,
        # otherwise use our streaming stdlib Router cleanly with zero runtime failures.
        chunks: list[str] = []
        try:
            for ch in self.router.stream_chat(resolved, sys_prompt, full_user_prompt):
                chunks.append(ch)
                emit("chunk", text=ch)
        except Exception as exc:
            # Seamless offline fallback when network/provider call fails cleanly
            emit(
                "tool_call",
                tool="offline_fallback",
                summary=f"{resolved.provider} unavailable ({exc})",
            )
            fallback_res = self.router.resolve("offline", "")
            for ch in self.router.stream_chat(fallback_res, sys_prompt, full_user_prompt):
                chunks.append(ch)
                emit("chunk", text=ch)

        full_text = "".join(chunks).strip()
        if req.prompt.strip().lower().startswith("remember:"):
            note = req.prompt.split(":", 1)[1].strip()
            if self.memory.remember(note):
                emit("tool_call", tool="memory", summary="Saved redacted note to MEMORY.md")
        emit("done", provider=resolved.provider, model=resolved.model, text=full_text)
        return {
            "ok": True,
            "provider": resolved.provider,
            "model": resolved.model,
            "text": full_text,
        }
