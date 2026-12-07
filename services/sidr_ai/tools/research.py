"""Registered Web Research & Document Intelligence tools routed via SafetyBroker."""

from __future__ import annotations

import json
from typing import Any

from ai_shell.config import ActionTier, ResearchConfig

from ..documents import DocumentIndexStore
from ..research import (
    CitationTracker,
    FetchPolicyError,
    extract_readable_content,
    is_loopback_endpoint_url,
    safe_fetch_url,
    search_web,
)
from ..security.audit import EmergencyStopError
from .schemas import (
    FetchWebpageArgs,
    IndexDocumentsArgs,
    ResearchTopicArgs,
    SearchDocumentsArgs,
    ToolExecutionContext,
    ToolSpec,
    WebSearchArgs,
)


def _research_cfg(ctx: ToolExecutionContext) -> ResearchConfig:
    return ctx.research_config or ResearchConfig()


def _check_stop(ctx: ToolExecutionContext) -> CallableCheck:
    fn = ctx.is_emergency_stopped
    if fn is None:
        return lambda: None

    def _raise_if_stopped() -> None:
        if fn():
            raise EmergencyStopError("AI operations halted by persistent emergency-stop latch.")

    return _raise_if_stopped


CallableCheck = Any


def _handle_web_search(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cfg = _research_cfg(ctx)
    provider = str(args.get("provider") or cfg.search_provider or "auto").strip()
    resp = search_web(
        str(args["query"]),
        local_only=ctx.local_only,
        search_provider=provider,
        searxng_url=cfg.searxng_url,
        max_results=int(args.get("max_results", 6)),
        max_fetch_bytes=cfg.max_fetch_bytes,
        check_emergency_stop=_check_stop(ctx),
    )
    return {
        "ok": resp.ok,
        "output": json.dumps(resp.to_dict(), ensure_ascii=False),
        "result": resp.to_dict(),
    }


def _handle_fetch_webpage(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cfg = _research_cfg(ctx)
    url = str(args["url"])
    max_chars = int(args.get("max_chars", 12000))
    allowed_loopback = (
        (cfg.searxng_url,)
        if cfg.searxng_url and is_loopback_endpoint_url(cfg.searxng_url)
        else ()
    )
    try:
        fetched = safe_fetch_url(
            url,
            local_only=ctx.local_only,
            allowed_loopback_urls=allowed_loopback,
            max_bytes=cfg.max_fetch_bytes,
            check_emergency_stop=_check_stop(ctx),
        )
    except FetchPolicyError as exc:
        return {"ok": False, "output": f"BLOCKED: {exc}"}
    except Exception as exc:
        return {"ok": False, "output": f"Fetch failed: {exc}"}

    page = extract_readable_content(
        fetched.text,
        url=fetched.final_url,
        content_type=fetched.content_type,
        fetched_at=fetched.fetched_iso,
        max_chars=max_chars,
    )
    tagged = page.tagged_content(max_chars=max_chars)
    return {
        "ok": True,
        "output": tagged,
        "metadata": fetched.to_metadata_dict(),
        "title": page.title,
    }


def _handle_research_topic(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cfg = _research_cfg(ctx)
    topic = str(args["topic"]).strip()
    max_sources = int(args.get("max_sources", 4))
    include_local = bool(args.get("include_local_docs", True))
    collection = str(args.get("collection", "") or "")

    tracker = CitationTracker()
    findings: list[tuple[str, list[int]]] = []
    local_hits_out: list[dict[str, Any]] = []

    if include_local:
        store = DocumentIndexStore(data_dir=ctx.data_dir)
        hits = store.search(topic, collection=collection, limit=max_sources)
        for h in hits:
            local_hits_out.append(h.to_dict())
            src = tracker.add_source(
                f"file://{h.path}",
                title=f"{h.title} (local:{h.collection})",
                snippet=h.snippet,
                retrieved_at=h.indexed_at,
                provider="local_documents",
            )
            findings.append((f"[Local: {h.title}] {h.snippet[:200]}", [src.index]))

    web_resp = search_web(
        topic,
        local_only=ctx.local_only,
        search_provider=cfg.search_provider,
        searxng_url=cfg.searxng_url,
        max_results=max_sources,
        max_fetch_bytes=cfg.max_fetch_bytes,
        check_emergency_stop=_check_stop(ctx),
    )
    if web_resp.ok:
        for res in web_resp.results[:max_sources]:
            src = tracker.add_source(
                res.url,
                title=res.title,
                snippet=res.snippet,
                retrieved_at=res.retrieved_at,
                published_at=res.published_at,
                provider=res.provider,
            )
            findings.append((f"{res.title}: {res.snippet[:200]}", [src.index]))

    synthesis_bits: list[str] = []
    if web_resp.blocked:
        synthesis_bits.append(f"Web search skipped/blocked: {web_resp.error}")
    elif not web_resp.ok and web_resp.error:
        synthesis_bits.append(f"Web search warning: {web_resp.error}")
    synthesis_bits.append(
        f"Collected {len(tracker.sources)} deduplicated source(s) across "
        f"{'local documents + web' if include_local else 'web'}."
    )

    report = tracker.render_markdown_report(
        f"Research: {topic}",
        synthesis=" ".join(synthesis_bits),
        findings=findings,
    )
    if not tracker.sources and web_resp.blocked:
        return {"ok": False, "output": report, "blocked": True, "error": web_resp.error}
    return {
        "ok": True,
        "output": report,
        "sources": [s.to_dict() for s in tracker.sources],
        "local_hits": local_hits_out,
        "web_ok": web_resp.ok,
        "web_blocked": web_resp.blocked,
    }


def _handle_index_documents(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cfg = _research_cfg(ctx)
    store = DocumentIndexStore(data_dir=ctx.data_dir)
    res = store.index_path(
        str(args["path"]),
        collection=str(args.get("collection") or "default"),
        path_policy=ctx.path_policy,
        excluded_paths=cfg.excluded_paths,
        max_file_mb=cfg.max_index_file_mb,
        force=bool(args.get("force", False)),
    )
    return {
        "ok": bool(res.get("ok")),
        "output": json.dumps(res, ensure_ascii=False),
        "result": res,
    }


def _handle_search_documents(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    store = DocumentIndexStore(data_dir=ctx.data_dir)
    hits = store.search(
        str(args["query"]),
        collection=str(args.get("collection") or ""),
        limit=int(args.get("limit", 8)),
    )
    payload = {
        "ok": True,
        "query": str(args["query"]),
        "hits": [h.to_dict() for h in hits],
        "count": len(hits),
    }
    return {"ok": True, "output": json.dumps(payload, ensure_ascii=False), "result": payload}


RESEARCH_TOOLS: tuple[ToolSpec, ...] = (
    ToolSpec(
        name="web_search",
        description="Search the web via SearXNG/Brave/DuckDuckGo (respects safety.local_only).",
        category="research",
        parameters_model=WebSearchArgs,
        default_tier=ActionTier.READ_ONLY,
        handler=_handle_web_search,
        read_only=True,
    ),
    ToolSpec(
        name="fetch_webpage",
        description="Safely fetch a URL with SSRF protection & untrusted_external_content tagging.",
        category="research",
        parameters_model=FetchWebpageArgs,
        default_tier=ActionTier.READ_ONLY,
        handler=_handle_fetch_webpage,
        read_only=True,
    ),
    ToolSpec(
        name="research_topic",
        description=(
            "Gather deduplicated web & local document sources into a cited Markdown report."
        ),
        category="research",
        parameters_model=ResearchTopicArgs,
        default_tier=ActionTier.READ_ONLY,
        handler=_handle_research_topic,
        read_only=True,
    ),
    ToolSpec(
        name="index_documents",
        description=(
            "Index local files/directories into SQLite FTS5 enforcing PathPolicy & exclusions."
        ),
        category="documents",
        parameters_model=IndexDocumentsArgs,
        default_tier=ActionTier.REVERSIBLE,
        handler=_handle_index_documents,
        read_only=False,
    ),
    ToolSpec(
        name="search_documents",
        description="Search indexed local documents using hybrid FTS5 BM25 + TF-IDF ranking.",
        category="documents",
        parameters_model=SearchDocumentsArgs,
        default_tier=ActionTier.READ_ONLY,
        handler=_handle_search_documents,
        read_only=True,
    ),
)
