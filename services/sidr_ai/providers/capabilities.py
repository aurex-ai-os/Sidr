"""Model capability metadata, local/cloud classification, and task-aware matching."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any
from urllib.parse import urlparse

VALID_TASKS = ("quick", "chat", "reasoning", "coding", "vision", "summarization")
HYBRID_JOB_SLOTS: tuple[str, ...] = ("computer", "code", "agents", "draw", "web")
EFFORT_LADDER: tuple[str, ...] = ("low", "medium", "high", "xhigh", "max", "ultra")
_OMNIROUTE_LOCAL_PREFIXES = ("ollama/", "llamacpp/", "local/")
_LOCAL_HOSTS = frozenset({"127.0.0.1", "localhost", "::1", "0.0.0.0"})


@dataclass(slots=True)
class TaskRequirements:
    """Classified prompt intent and minimum model capabilities required to satisfy it."""

    task: str = "chat"
    requires_tools: bool = False
    requires_vision: bool = False
    requires_streaming: bool = True
    min_context_window: int = 0


@dataclass(slots=True)
class ModelCapabilities:
    """Capability descriptor for a provider + model pair."""

    supports_tools: bool = True
    supports_vision: bool = False
    supports_streaming: bool = True
    context_window: int = 32768
    is_local: bool = False
    cost_tier: str = "free"  # "free" | "low" | "medium" | "high"

    def satisfies(self, req: TaskRequirements | None) -> bool:
        """Return True when this model can handle all required task capabilities."""
        if req is None:
            return True
        if req.requires_tools and not self.supports_tools:
            return False
        if req.requires_vision and not self.supports_vision:
            return False
        if req.requires_streaming and not self.supports_streaming:
            return False
        return self.context_window >= req.min_context_window

    def missing_for(self, req: TaskRequirements | None) -> list[str]:
        """List human-readable capability gaps against `req`."""
        if req is None:
            return []
        gaps: list[str] = []
        if req.requires_tools and not self.supports_tools:
            gaps.append("tools")
        if req.requires_vision and not self.supports_vision:
            gaps.append("vision")
        if req.requires_streaming and not self.supports_streaming:
            gaps.append("streaming")
        if self.context_window < req.min_context_window:
            gaps.append(f"context_window>={req.min_context_window}")
        return gaps

    def to_dict(self) -> dict[str, Any]:
        return {
            "supports_tools": self.supports_tools,
            "supports_vision": self.supports_vision,
            "supports_streaming": self.supports_streaming,
            "context_window": self.context_window,
            "is_local": self.is_local,
            "cost_tier": self.cost_tier,
        }


def is_local_endpoint(endpoint: str) -> bool:
    """True when an endpoint URL resolves to a loopback/local host or is empty."""
    raw = endpoint.strip()
    if not raw:
        return True
    if "://" not in raw:
        raw = f"http://{raw}"
    parsed = urlparse(raw)
    host = (parsed.hostname or "").strip().lower()
    return host in _LOCAL_HOSTS


def is_omniroute_model_local(model: str, endpoint: str = "") -> bool:
    """True only when OmniRoute itself runs locally AND target model/combo is explicitly local."""
    if not is_local_endpoint(endpoint):
        return False
    low = model.strip().lower()
    return low == "sidr-local" or low.startswith(_OMNIROUTE_LOCAL_PREFIXES)


def classify_task(
    prompt: str,
    context: dict[str, Any] | None = None,
    *,
    needs_tools: bool = False,
) -> TaskRequirements:
    """Classify a prompt + desktop context into a TaskRequirements descriptor."""
    low = prompt.strip().lower()
    ctx = context or {}

    has_image_ctx = bool(
        ctx.get("image") or ctx.get("images") or ctx.get("image_path") or ctx.get("screenshot")
    )
    wants_vision = has_image_ctx or any(
        kw in low
        for kw in (
            "analyze image",
            "analyze this image",
            "describe image",
            "describe this image",
            "inspect image",
            "read screenshot",
            "analyze screenshot",
            "what is in this image",
            "ocr",
        )
    )
    wants_coding = any(
        kw in low
        for kw in (
            "refactor",
            "debug",
            "traceback",
            "stack trace",
            "pytest",
            "unit test",
            "fix bug",
            "git diff",
            "function ",
            "class ",
            ".py",
            ".qml",
            ".ts",
            ".rs",
        )
    )
    wants_reasoning = any(
        kw in low
        for kw in (
            "analyze",
            "compare",
            "tradeoff",
            "architecture",
            "root cause",
            "step by step",
            "why does",
            "plan ",
        )
    )
    wants_summary = any(
        kw in low for kw in ("summarize", "summary", "tl;dr", "tldr", "condense", "digest")
    )
    wants_tools = needs_tools or any(
        low.startswith(prefix)
        for prefix in ("run command:", "run shell:", "write note:", "save note:", "edit file:")
    )

    if wants_vision:
        task = "vision"
    elif wants_coding:
        task = "coding"
    elif wants_summary:
        task = "summarization"
    elif wants_reasoning:
        task = "reasoning"
    elif len(low) <= 60:
        task = "quick"
    else:
        task = "chat"

    return TaskRequirements(
        task=task,
        requires_tools=wants_tools,
        requires_vision=wants_vision,
        requires_streaming=(task != "quick"),
        min_context_window=0,
    )


def infer_model_capabilities(
    provider: str,
    model: str,
    *,
    endpoint: str = "",
    explicit: dict[str, Any] | None = None,
) -> ModelCapabilities:
    """Infer deterministic capability flags for a provider/model pair with optional overrides."""
    prov = provider.strip().lower()
    mod = model.strip().lower()

    if prov == "offline":
        base = ModelCapabilities(
            supports_tools=False,
            supports_vision=False,
            supports_streaming=False,
            context_window=4096,
            is_local=True,
            cost_tier="free",
        )
    elif prov == "gemini":
        cost = "low" if ("flash" in mod or "lite" in mod or not mod) else "medium"
        base = ModelCapabilities(
            supports_tools=True,
            supports_vision=True,
            supports_streaming=True,
            context_window=1048576,
            is_local=False,
            cost_tier=cost,
        )
    elif prov == "anthropic":
        cost = "low" if "haiku" in mod else ("high" if "opus" in mod else "medium")
        base = ModelCapabilities(
            supports_tools=True,
            supports_vision=True,
            supports_streaming=True,
            context_window=200000,
            is_local=False,
            cost_tier=cost,
        )
    elif prov == "openai":
        has_vision = any(k in mod for k in ("gpt-4o", "gpt-4.1", "gpt-5", "o3", "o4"))
        if "o1-mini" in mod or "gpt-3.5" in mod or mod.startswith("text-"):
            has_vision = False
        supports_tools = not mod.startswith("text-")
        cost = "low" if ("mini" in mod or "nano" in mod or not mod) else "medium"
        base = ModelCapabilities(
            supports_tools=supports_tools,
            supports_vision=has_vision or not mod,
            supports_streaming=True,
            context_window=128000,
            is_local=False,
            cost_tier=cost,
        )
    elif prov == "openrouter":
        has_vision = any(
            k in mod
            for k in ("gpt-4o", "claude-3", "claude-4", "claude-sonnet", "gemini", "vl", "pixtral")
        )
        supports_tools = "embed" not in mod and "instruct-legacy" not in mod
        cost = (
            "free"
            if ":free" in mod
            else ("low" if "mini" in mod or "flash" in mod else "medium")
        )
        base = ModelCapabilities(
            supports_tools=supports_tools,
            supports_vision=has_vision,
            supports_streaming=True,
            context_window=128000,
            is_local=False,
            cost_tier=cost,
        )
    elif prov == "omniroute":
        local_combo = is_omniroute_model_local(mod, endpoint)
        has_vision = (
            mod in ("sidr", "auto", "auto/smart", "auto/multimodal")
            or any(
                k in mod
                for k in (
                    "gpt-4o",
                    "claude",
                    "gemini",
                    "llava",
                    "vision",
                    "multimodal",
                    "qwen2.5vl",
                    "qwen3-vl",
                    "gemma3",
                )
            )
        )
        base = ModelCapabilities(
            supports_tools="embed" not in mod,
            supports_vision=has_vision,
            supports_streaming=True,
            context_window=32768 if local_combo else 128000,
            is_local=local_combo,
            cost_tier="free" if local_combo else "low",
        )
    elif prov in ("ollama", "llamacpp"):
        local_ep = is_local_endpoint(endpoint)
        has_vision = any(
            k in mod
            for k in (
                "llava",
                "bakllava",
                "moondream",
                "minicpm-v",
                "qwen2.5vl",
                "qwen2-vl",
                "qwen3-vl",
                "llama3.2-vision",
                "gemma3",
                "pixtral",
                "vision",
            )
        )
        non_tool = any(
            k in mod
            for k in (
                "tinyllama",
                "nomic-embed",
                "mxbai-embed",
                "all-minilm",
                "moondream",
                "bakllava",
                "llava",
            )
        )
        base = ModelCapabilities(
            supports_tools=not non_tool,
            supports_vision=has_vision,
            supports_streaming=True,
            context_window=32768,
            is_local=local_ep,
            cost_tier="free",
        )
    else:
        base = ModelCapabilities(is_local=is_local_endpoint(endpoint))

    if explicit:
        if isinstance(explicit.get("supports_tools"), bool):
            base.supports_tools = explicit["supports_tools"]
        if isinstance(explicit.get("supports_vision"), bool):
            base.supports_vision = explicit["supports_vision"]
        if isinstance(explicit.get("supports_streaming"), bool):
            base.supports_streaming = explicit["supports_streaming"]
        if isinstance(explicit.get("context_window"), int) and explicit["context_window"] > 0:
            base.context_window = explicit["context_window"]
        if isinstance(explicit.get("is_local"), bool):
            base.is_local = explicit["is_local"]
        if isinstance(explicit.get("cost_tier"), str) and explicit["cost_tier"]:
            base.cost_tier = explicit["cost_tier"]

    return base


def classify_hybrid_slot(
    prompt: str,
    context: dict[str, Any] | None = None,
) -> str:
    """Map a prompt/context into one of HYBRID_JOB_SLOTS or '' for default chat."""
    low = prompt.strip().lower()
    ctx = context or {}
    if ctx.get("screenshot") or ctx.get("image") or ctx.get("image_path"):
        return "computer"
    if any(
        kw in low
        for kw in (
            "click ",
            "open window",
            "screenshot",
            "look at the screen",
            "on my screen",
            "what's on my screen",
            "read window",
            "act in app",
            "focus window",
        )
    ):
        return "computer"
    if any(
        kw in low
        for kw in (
            "draw ",
            "diagram",
            "flowchart",
            "mindmap",
            "mind map",
            "3d model",
            "molecule",
            "geometry",
            "quiz me",
            "timeline",
            "annotate",
            "point at",
        )
    ):
        return "draw"
    if any(
        kw in low
        for kw in (
            "background agent",
            "in the background",
            "spawn agent",
            "delegate",
        )
    ):
        return "agents"
    if any(
        kw in low
        for kw in (
            "search the web",
            "web search",
            "look up online",
            "research ",
            "fetch url",
            "https://",
        )
    ):
        return "web"
    if any(
        kw in low
        for kw in (
            "refactor",
            "debug",
            "pytest",
            "unit test",
            "git diff",
            "git commit",
            "code review",
            ".py",
            ".qml",
            ".rs",
            ".ts",
        )
    ):
        return "code"
    return ""


def resolve_effort(
    slot: str,
    effort_levels: dict[str, str] | None = None,
    *,
    supported: tuple[str, ...] = EFFORT_LADDER,
    fallback: str = "low",
) -> str | None:
    """Resolve configured thinking effort for `slot` (`None` when explicitly `'off'`)."""
    levels = effort_levels or {}
    raw = (levels.get(slot) or levels.get("default") or "").strip().lower()
    if raw == "off":
        return None
    target = raw if raw else fallback
    if not supported:
        return target
    if target in supported:
        return target
    if target in EFFORT_LADDER:
        idx = EFFORT_LADDER.index(target)
        for cand in EFFORT_LADDER[idx:]:
            if cand in supported:
                return cand
        for cand in reversed(EFFORT_LADDER[:idx]):
            if cand in supported:
                return cand
    return supported[0]
