"""Token-budgeted prompt assembly, project scope detection, and structured compaction."""

from __future__ import annotations

import json
import re
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..memory.brain import read_live_state
from ..memory.retrieval import MemoryRecord, ScoredMemory
from ..memory.store import MemoryStore
from ..providers.base import collect_offline_diagnostics
from ..skills import SkillLoader

_DECISION_HINT_RE = re.compile(
    r"\b(?:decided|decision|use|using|chose|chosen|agreed|prefer|architecture|switch(?:ed)? to)\b",
    re.I,
)
_TASK_HINT_RE = re.compile(
    r"\b(?:todo|task|next|implement|fix|verify|remember to|action item|remaining|need to)\b",
    re.I,
)


def estimate_tokens(text: str) -> int:
    """Fast zero-dependency token estimator (~4 chars/token bounded above by word count)."""
    if not text:
        return 0
    char_est = (len(text) + 3) // 4
    word_est = int(len(text.split()) * 1.25)
    return max(1, char_est, word_est)


def _truncate_to_tokens(text: str, max_tokens: int) -> str:
    if max_tokens <= 0 or not text:
        return ""
    if estimate_tokens(text) <= max_tokens:
        return text
    char_cap = max(24, int(max_tokens * 3.4))
    if len(text) <= char_cap:
        return text
    trimmed = text[: max(0, char_cap - 12)].rstrip()
    return f"{trimmed}\n...[trimmed]" if "\n" in trimmed else f"{trimmed}..."


@dataclass(slots=True)
class ContextBudget:
    """Token allocations derived from the active model's `ModelCapabilities.context_window`."""

    context_window: int
    response_reserve: int
    input_budget: int
    system_budget: int
    memory_budget: int
    history_budget: int


def allocate_context_budget(
    context_window: int, *, response_reserve: int | None = None
) -> ContextBudget:
    """Compute bounded prompt budgets from a model's `context_window`."""
    total = max(512, int(context_window or 32768))
    reserve = (
        int(response_reserve)
        if response_reserve is not None
        else min(4096, max(128, total // 6))
    )
    reserve = min(reserve, max(64, total // 2))
    input_budget = max(256, total - reserve)

    # Cap system + memory so smaller models keep plenty of room for conversation history + query
    system_budget = min(max(160, int(input_budget * 0.42)), 6000)
    memory_budget = min(max(64, int(system_budget * 0.40)), 1800)
    history_budget = max(96, int(input_budget * 0.48))

    return ContextBudget(
        context_window=total,
        response_reserve=reserve,
        input_budget=input_budget,
        system_budget=system_budget,
        memory_budget=memory_budget,
        history_budget=history_budget,
    )


@dataclass(slots=True)
class StructuredCompactionResult:
    """Compacted conversation history preserving decisions, tasks, and recent turns."""

    messages: list[dict[str, str]]
    summary: str
    compacted_count: int
    decisions: list[str]
    active_tasks: list[str]
    estimated_tokens: int


def _summarize_older_turns(
    older: Sequence[dict[str, str]],
) -> tuple[str, list[str], list[str]]:
    decisions: list[str] = []
    active_tasks: list[str] = []
    timeline: list[str] = []

    for msg in older:
        role = str(msg.get("role") or "user").strip()
        snippet = " ".join(str(msg.get("content") or "").split()).strip()
        if not snippet:
            continue
        short = snippet[:150] + ("..." if len(snippet) > 150 else "")
        if _DECISION_HINT_RE.search(snippet) and len(decisions) < 4:
            decisions.append(f"[{role}] {short}")
        if _TASK_HINT_RE.search(snippet) and len(active_tasks) < 4:
            active_tasks.append(f"[{role}] {short}")
        timeline.append(f"[{role}] {short[:110]}")

    summary_lines: list[str] = ["Earlier conversation summary:"]
    if decisions:
        summary_lines.append("Key decisions:")
        summary_lines.extend(f"- {d}" for d in decisions)
    if active_tasks:
        summary_lines.append("Active tasks:")
        summary_lines.extend(f"- {t}" for t in active_tasks)
    if timeline:
        summary_lines.append("Recent compacted turns:")
        summary_lines.extend(f"- {tl}" for tl in timeline[-6:])

    return "\n".join(summary_lines), decisions, active_tasks


def compact_conversation_history(
    history: Sequence[dict[str, str]],
    *,
    max_tokens: int = 1200,
    keep_recent: int = 4,
    strict_token_cap: bool = True,
) -> StructuredCompactionResult:
    """Compact older turns into structured Decisions + Active Tasks + Timeline + recent turns."""
    clean_msgs: list[dict[str, str]] = []
    for item in history:
        role = str(item.get("role") or "user").strip()
        content = str(item.get("content") or "").strip()
        if content:
            clean_msgs.append({"role": role, "content": content})

    if not clean_msgs:
        return StructuredCompactionResult(
            messages=[],
            summary="",
            compacted_count=0,
            decisions=[],
            active_tasks=[],
            estimated_tokens=0,
        )

    total_toks = sum(estimate_tokens(f"{m['role']}: {m['content']}") for m in clean_msgs)
    if len(clean_msgs) <= keep_recent and (not strict_token_cap or total_toks <= max_tokens):
        return StructuredCompactionResult(
            messages=clean_msgs,
            summary="",
            compacted_count=0,
            decisions=[],
            active_tasks=[],
            estimated_tokens=total_toks,
        )

    if not strict_token_cap:
        recent = clean_msgs[-keep_recent:] if keep_recent > 0 else []
        recent_toks = sum(estimate_tokens(f"{m['role']}: {m['content']}") for m in recent)
    else:
        recent_budget = max(64, int(max_tokens * 0.65))
        recent_rev: list[dict[str, str]] = []
        recent_toks = 0
        for idx in range(len(clean_msgs) - 1, -1, -1):
            msg = clean_msgs[idx]
            msg_tok = estimate_tokens(f"{msg['role']}: {msg['content']}")
            within_cap = not recent_rev or (recent_toks + msg_tok <= recent_budget)
            if len(recent_rev) < keep_recent and within_cap:
                if msg_tok > recent_budget:
                    trimmed = _truncate_to_tokens(msg["content"], recent_budget)
                    recent_rev.append({"role": msg["role"], "content": trimmed})
                    recent_toks += estimate_tokens(f"{msg['role']}: {trimmed}")
                    break
                recent_rev.append(msg)
                recent_toks += msg_tok
            else:
                break
        recent = list(reversed(recent_rev))

    older_count = max(0, len(clean_msgs) - len(recent))
    if older_count == 0 and (not strict_token_cap or total_toks <= max_tokens):
        return StructuredCompactionResult(
            messages=recent,
            summary="",
            compacted_count=0,
            decisions=[],
            active_tasks=[],
            estimated_tokens=recent_toks,
        )

    older = clean_msgs[:older_count]
    summary_raw, decisions, active_tasks = _summarize_older_turns(older)

    if strict_token_cap:
        remaining_budget = max(48, max_tokens - recent_toks - 8)
        summary = _truncate_to_tokens(summary_raw, remaining_budget)
    else:
        summary = summary_raw[: max(120, max_tokens * 2)]

    compacted_msgs: list[dict[str, str]] = (
        [{"role": "system", "content": summary}] + recent if summary else recent
    )
    final_toks = sum(estimate_tokens(f"{m['role']}: {m['content']}") for m in compacted_msgs)

    return StructuredCompactionResult(
        messages=compacted_msgs,
        summary=summary,
        compacted_count=older_count,
        decisions=decisions,
        active_tasks=active_tasks,
        estimated_tokens=final_toks,
    )


def detect_project_scope(
    prompt: str,
    context: dict[str, Any] | None = None,
    working_dir: Path | None = None,
) -> str | None:
    """Resolve active project name from request context, prompt hints, or git/working dir."""
    ctx = context or {}
    for key in ("project_scope", "project", "repo"):
        val = ctx.get(key)
        if isinstance(val, str) and val.strip():
            return val.strip()

    cwd_val = ctx.get("cwd") or ctx.get("working_dir")
    candidate_dir: Path | None = None
    if isinstance(cwd_val, str) and cwd_val.strip():
        candidate_dir = Path(cwd_val).expanduser()
    elif working_dir is not None:
        candidate_dir = working_dir.expanduser()

    if candidate_dir is not None:
        resolved = candidate_dir.resolve(strict=False)
        home = Path.home().resolve(strict=False)
        if resolved != home and resolved.name and resolved != Path("/"):
            # Walk up briefly to detect git root directory name if inside a repo
            cur = resolved
            for _ in range(5):
                if (cur / ".git").exists():
                    return cur.name
                if cur.parent == cur or cur == home:
                    break
                cur = cur.parent
            return resolved.name

    m = re.search(r"\bproject[:\s]+([a-zA-Z0-9._-]{2,40})\b", prompt or "", re.I)
    if m:
        return m.group(1)
    return None


@dataclass(slots=True)
class AssembledContext:
    """Budgeted system prompt, user payload, retrieved memories, and token telemetry."""

    system_prompt: str
    user_prompt: str
    project_scope: str | None
    retrieved_memories: list[MemoryRecord] = field(default_factory=list)
    compacted_history: list[dict[str, str]] = field(default_factory=list)
    compaction_applied: bool = False
    contradiction_warnings: list[str] = field(default_factory=list)
    budget_report: dict[str, int] = field(default_factory=dict)


class ContextAssembler:
    """Assemble prompt, memories, skills, project & history within `context_window`."""

    def __init__(
        self,
        *,
        memory: MemoryStore,
        skills: SkillLoader,
        mcp_servers: list[dict[str, Any]] | None = None,
        working_dir: Path | None = None,
    ) -> None:
        self.memory = memory
        self.skills = skills
        self.mcp_servers = mcp_servers or []
        self.working_dir = working_dir
        self._last_live_state_sig = ""

    def _select_memories(
        self,
        scored: list[ScoredMemory],
        *,
        memory_budget_tokens: int,
    ) -> tuple[str, list[MemoryRecord], list[str]]:
        if not scored or memory_budget_tokens <= 16:
            return ("", [], [])

        lines = ["## Persistent Memory"]
        selected: list[MemoryRecord] = []
        warnings: list[str] = []
        used_tokens = estimate_tokens(lines[0])

        for item in scored:
            rec = item.memory
            scope_tag = f" [project:{rec.project_scope}]" if rec.project_scope else ""
            bullet = f"- [{rec.category}]{scope_tag} {rec.content}"
            b_tokens = estimate_tokens(bullet)
            if used_tokens + b_tokens > memory_budget_tokens:
                continue
            lines.append(bullet)
            used_tokens += b_tokens
            selected.append(rec)
            if rec.contradicts_id:
                other = self.memory.get_memory(rec.contradicts_id)
                other_txt = other.content if other else rec.contradicts_id
                warnings.append(
                    f"- Conflict ({rec.id} vs {rec.contradicts_id}): "
                    f"'{rec.content}' vs '{other_txt}'"
                )

        if not selected:
            return ("", [], [])

        if warnings:
            warn_block = "\n### Memory Contradiction Warnings\n" + "\n".join(warnings[:3])
            if used_tokens + estimate_tokens(warn_block) <= memory_budget_tokens + 60:
                lines.append(warn_block)

        return ("\n".join(lines), selected, warnings)

    def assemble(
        self,
        *,
        prompt: str,
        context_window: int = 32768,
        desktop_context: dict[str, Any] | None = None,
        history: Sequence[dict[str, str]] | None = None,
        extra_context_lines: Sequence[str] = (),
        memory_paused: bool = False,
        memory_limit: int = 12,
    ) -> AssembledContext:
        """Assemble prompts and history strictly within `context_window` token budgets."""
        budget = allocate_context_budget(context_window)
        project_scope = detect_project_scope(prompt, desktop_context, self.working_dir)

        base_intro = (
            "You are Sidr AI, an ultra-fast Wayland desktop assistant operating under "
            "strict 4-tier safety."
        )
        skill_index = self.skills.build_index_prompt()
        sys_parts: list[str] = [base_intro]
        used_sys_tokens = estimate_tokens(base_intro)

        if used_sys_tokens + estimate_tokens(skill_index) <= budget.system_budget:
            sys_parts.append(skill_index)
            used_sys_tokens += estimate_tokens(skill_index)

        if project_scope:
            proj_line = f"Active Project Scope: {project_scope}"
            p_toks = estimate_tokens(proj_line)
            if used_sys_tokens + p_toks <= budget.system_budget:
                sys_parts.append(proj_line)
                used_sys_tokens += p_toks

        if self.mcp_servers:
            mcp_line = "Configured MCP servers (lazy): " + ", ".join(
                str(s["name"]) for s in self.mcp_servers[:8]
            )
            m_toks = estimate_tokens(mcp_line)
            if used_sys_tokens + m_toks <= budget.system_budget:
                sys_parts.append(mcp_line)
                used_sys_tokens += m_toks

        # Active Skills matched by query
        matched_skills = self.skills.load_matched_bodies(prompt)
        remaining_for_skills = max(0, budget.system_budget - used_sys_tokens - budget.memory_budget)
        for s_name, s_body in matched_skills:
            if remaining_for_skills <= 32:
                break
            block = f"## Active Skill: {s_name}\n{s_body}"
            b_tok = estimate_tokens(block)
            if b_tok > remaining_for_skills:
                block = _truncate_to_tokens(block, remaining_for_skills)
                b_tok = estimate_tokens(block)
            sys_parts.append(block)
            used_sys_tokens += b_tok
            remaining_for_skills -= b_tok

        # Memory retrieval within memory_budget (empty if memory_paused)
        selected_memories: list[MemoryRecord] = []
        warnings: list[str] = []
        memory_tokens = 0
        if not memory_paused and not self.memory.paused:
            avail_mem = min(budget.memory_budget, max(0, budget.system_budget - used_sys_tokens))
            scored = self.memory.search(
                prompt,
                project_scope=project_scope,
                limit=memory_limit,
                respect_pause=True,
            )
            mem_block, selected_memories, warnings = self._select_memories(
                scored, memory_budget_tokens=avail_mem
            )
            if mem_block:
                sys_parts.append(mem_block)
                memory_tokens = estimate_tokens(mem_block)
                used_sys_tokens += memory_tokens

        system_prompt = "\n\n".join(p for p in sys_parts if p.strip())
        if estimate_tokens(system_prompt) > budget.system_budget:
            system_prompt = _truncate_to_tokens(system_prompt, budget.system_budget)
        system_tokens = estimate_tokens(system_prompt)

        # User query + desktop telemetry + extra context lines + history
        query_block_toks = estimate_tokens(prompt)
        ctx_lines: list[str] = []
        live_tag, new_sig = read_live_state(
            data_dir=getattr(self.memory, "data_dir", None),
            last_seen_sig=self._last_live_state_sig,
        )
        if live_tag:
            ctx_lines.append(live_tag)
            self._last_live_state_sig = new_sig
        if desktop_context:
            if desktop_context.get("active_window"):
                ctx_lines.append(f"Active Window: {desktop_context['active_window']}")
            if desktop_context.get("clipboard"):
                ctx_lines.append(f"Clipboard: {str(desktop_context['clipboard'])[:600]}")
            if desktop_context.get("system_status"):
                diag = collect_offline_diagnostics()
                ctx_lines.append("System Telemetry: " + json.dumps(diag, ensure_ascii=False))
        ctx_lines.extend(extra_context_lines)

        desktop_block = "\n".join(ctx_lines)
        desktop_toks = estimate_tokens(desktop_block)
        max_user_total = max(64, budget.input_budget - system_tokens)
        avail_for_history = min(
            budget.history_budget,
            max(0, max_user_total - query_block_toks - desktop_toks - 12),
        )

        compaction_applied = False
        compacted_history: list[dict[str, str]] = []
        history_tokens = 0
        if history and avail_for_history >= 32:
            comp = compact_conversation_history(history, max_tokens=avail_for_history)
            compacted_history = comp.messages
            compaction_applied = comp.compacted_count > 0 or len(comp.messages) < len(history)
            history_tokens = comp.estimated_tokens
            if compacted_history:
                hist_str = "\n".join(f"{m['role']}: {m['content']}" for m in compacted_history)
                ctx_lines.append("Conversation Context:\n" + hist_str)

        user_prompt = "\n".join(ctx_lines) + "\n\nUser Query: " + prompt if ctx_lines else prompt

        # Final safety clamp so combined input fits strictly inside input_budget
        if estimate_tokens(user_prompt) > max_user_total:
            tail = "\n\nUser Query: " + prompt
            tail_tok = estimate_tokens(tail)
            if tail_tok < max_user_total:
                prefix = _truncate_to_tokens("\n".join(ctx_lines), max_user_total - tail_tok)
                user_prompt = (prefix + tail) if prefix else prompt
            else:
                user_prompt = _truncate_to_tokens(user_prompt, max_user_total)

        total_input_tokens = system_tokens + estimate_tokens(user_prompt)
        return AssembledContext(
            system_prompt=system_prompt,
            user_prompt=user_prompt,
            project_scope=project_scope,
            retrieved_memories=selected_memories,
            compacted_history=compacted_history,
            compaction_applied=compaction_applied,
            contradiction_warnings=warnings,
            budget_report={
                "context_window": budget.context_window,
                "input_budget": budget.input_budget,
                "system_tokens": system_tokens,
                "memory_tokens": memory_tokens,
                "history_tokens": history_tokens,
                "query_tokens": query_block_toks,
                "total_input_tokens": total_input_tokens,
            },
        )
