"""Pluggable web search providers with query expansion, deduplication & local_only gating."""

from __future__ import annotations

import json
import os
import re
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime
from html.parser import HTMLParser
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, unquote, urlparse

import httpx

from ..security.redaction import redact_secrets
from .citations import canonicalize_url
from .fetch import (
    DEFAULT_MAX_FETCH_BYTES,
    DnsResolver,
    FetchPolicyError,
    is_loopback_endpoint_url,
    safe_fetch_url,
)

DEFAULT_SECRETS_ENV_PATH = Path.home() / ".config" / "sidr" / "secrets.env"

DEFAULT_BRAVE_ENDPOINT = "https://api.search.brave.com/res/v1/web/search"
DEFAULT_DDG_HTML_ENDPOINT = "https://html.duckduckgo.com/html/"

_FILLER_WORDS = frozenset(
    {
        "what",
        "is",
        "are",
        "the",
        "how",
        "to",
        "why",
        "when",
        "where",
        "which",
        "who",
        "can",
        "you",
        "please",
        "explain",
        "tell",
        "me",
        "about",
        "find",
        "search",
        "latest",
    }
)


class SearchPolicyError(PermissionError):
    """Raised when a search provider is blocked by `safety.local_only` or config."""


@dataclass(slots=True)
class SearchResult:
    """Normalized single web search result."""

    title: str
    url: str
    canonical_url: str
    snippet: str
    provider: str
    score: float = 0.0
    published_at: str = ""
    retrieved_at: float = 0.0

    def to_dict(self) -> dict[str, Any]:
        return {
            "title": self.title,
            "url": self.url,
            "canonical_url": self.canonical_url,
            "snippet": self.snippet,
            "provider": self.provider,
            "score": round(self.score, 4),
            "published_at": self.published_at,
            "retrieved_at": self.retrieved_at,
        }


@dataclass(slots=True)
class SearchResponse:
    """Aggregated web search output across expanded queries."""

    ok: bool
    query: str
    expanded_queries: list[str]
    provider: str
    results: list[SearchResult] = field(default_factory=list)
    blocked: bool = False
    error: str = ""
    warnings: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "query": self.query,
            "expanded_queries": list(self.expanded_queries),
            "provider": self.provider,
            "results": [r.to_dict() for r in self.results],
            "blocked": self.blocked,
            "error": self.error,
            "warnings": list(self.warnings),
        }


def load_brave_api_key(secrets_path: Path | None = None) -> str:
    """Read `BRAVE_API_KEY` from process environment or `~/.config/sidr/secrets.env`."""
    env_val = os.environ.get("BRAVE_API_KEY", "").strip()
    if env_val:
        return env_val
    path = (secrets_path or DEFAULT_SECRETS_ENV_PATH).expanduser()
    if not path.is_file():
        return ""
    try:
        for raw_line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, val = line.split("=", 1)
            if key.strip() == "BRAVE_API_KEY":
                return val.strip().strip('"').strip("'")
    except OSError:
        return ""
    return ""


def expand_search_queries(query: str, *, max_queries: int = 3) -> list[str]:
    """Generate up to `max_queries` focused search variants deterministically."""
    cleaned = " ".join((query or "").split()).strip()
    if not cleaned:
        return []
    cap = max(1, int(max_queries))
    variants: list[str] = [cleaned]
    if cap == 1:
        return variants

    words = re.findall(r"[a-zA-Z0-9._-]+", cleaned)
    keywords = [w for w in words if w.lower() not in _FILLER_WORDS]
    if keywords and len(keywords) < len(words):
        kw_query = " ".join(keywords)
        if kw_query.lower() != cleaned.lower():
            variants.append(kw_query)

    if len(variants) < cap and len(keywords) >= 4:
        compact = f'"{keywords[0]} {keywords[1]}" ' + " ".join(keywords[2:5])
        if compact.lower() not in {v.lower() for v in variants}:
            variants.append(compact)

    return variants[:cap]


class _DuckDuckGoHtmlParser(HTMLParser):
    """Parse DuckDuckGo HTML/lite result links & snippets without external deps."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.items: list[dict[str, str]] = []
        self._cur_url = ""
        self._cur_title: list[str] = []
        self._cur_snippet: list[str] = []
        self._in_title = False
        self._in_snippet = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        attr_map = {k.lower(): (v or "") for k, v in attrs}
        cls_tokens = set(attr_map.get("class", "").split())

        if t == "a" and ("result__a" in cls_tokens or "result-link" in cls_tokens):
            raw_href = attr_map.get("href", "").strip()
            self._cur_url = _unwrap_ddg_url(raw_href)
            self._cur_title = []
            self._cur_snippet = []
            self._in_title = True
            return

        if t in ("a", "div", "span", "td") and (
            "result__snippet" in cls_tokens or "result-snippet" in cls_tokens
        ):
            self._in_snippet = True

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t == "a" and self._in_title:
            self._in_title = False
            title = " ".join("".join(self._cur_title).split()).strip()
            if self._cur_url and title:
                self.items.append(
                    {
                        "title": title,
                        "url": self._cur_url,
                        "snippet": "",
                    }
                )
            return

        if self._in_snippet and t in ("a", "div", "span", "td"):
            self._in_snippet = False
            snippet = " ".join("".join(self._cur_snippet).split()).strip()
            if self.items and snippet and not self.items[-1]["snippet"]:
                self.items[-1]["snippet"] = snippet

    def handle_data(self, data: str) -> None:
        if self._in_title:
            self._cur_title.append(data)
        elif self._in_snippet:
            self._cur_snippet.append(data)


def _unwrap_ddg_url(raw_href: str) -> str:
    if raw_href.startswith("//"):
        raw_href = "https:" + raw_href
    parsed = urlparse(raw_href)
    if "duckduckgo.com" in parsed.netloc.lower() and parsed.path.startswith("/l/"):
        uddg = parse_qs(parsed.query).get("uddg", [])
        if uddg:
            return unquote(uddg[0])
    return raw_href


def _resolve_provider(
    *,
    preferred: str,
    local_only: bool,
    searxng_url: str,
    brave_api_key: str,
) -> str:
    pref = (preferred or "auto").strip().lower()
    if pref not in ("auto", "searxng", "duckduckgo", "brave"):
        raise SearchPolicyError(f"Unsupported search_provider: {preferred!r}")

    if pref == "searxng":
        if not searxng_url.strip():
            raise SearchPolicyError("search_provider='searxng' requires research.searxng_url.")
        if local_only and not is_loopback_endpoint_url(searxng_url):
            raise SearchPolicyError(
                "Blocked non-loopback SearXNG URL while safety.local_only=True."
            )
        return "searxng"

    if pref == "brave":
        if local_only:
            raise SearchPolicyError(
                "Blocked external search provider 'brave' while safety.local_only=True."
            )
        if not brave_api_key:
            raise SearchPolicyError("Brave search selected but BRAVE_API_KEY is not configured.")
        return "brave"

    if pref == "duckduckgo":
        if local_only:
            raise SearchPolicyError(
                "Blocked external search provider 'duckduckgo' while safety.local_only=True."
            )
        return "duckduckgo"

    # auto resolution
    if searxng_url.strip() and (not local_only or is_loopback_endpoint_url(searxng_url)):
        return "searxng"
    if local_only:
        raise SearchPolicyError(
            "External web search is blocked while safety.local_only=True "
            "(configure a loopback research.searxng_url or disable safety.local_only)."
        )
    if brave_api_key:
        return "brave"
    return "duckduckgo"


def _query_searxng(
    query: str,
    *,
    searxng_url: str,
    local_only: bool,
    max_results: int,
    max_bytes: int,
    timeout_s: float,
    transport: httpx.BaseTransport | None,
    resolver: DnsResolver | None,
    check_emergency_stop: Callable[[], None] | None,
    clock: Callable[[], float] | None,
) -> list[SearchResult]:
    base = searxng_url.strip().rstrip("/")
    search_url = base if base.endswith("/search") else f"{base}/search"
    res = safe_fetch_url(
        search_url,
        local_only=local_only,
        allowed_loopback_urls=(base,) if is_loopback_endpoint_url(base) else (),
        max_bytes=max_bytes,
        timeout_s=timeout_s,
        params={"q": query, "format": "json"},
        headers={"Accept": "application/json"},
        transport=transport,
        resolver=resolver,
        check_emergency_stop=check_emergency_stop,
        clock=clock,
    )
    payload = json.loads(res.text or "{}")
    rows = payload.get("results", []) if isinstance(payload, dict) else []
    out: list[SearchResult] = []
    for idx, item in enumerate(rows[:max_results]):
        if not isinstance(item, dict):
            continue
        url = str(item.get("url") or "").strip()
        if not url:
            continue
        title = redact_secrets(str(item.get("title") or url).strip())
        snippet = redact_secrets(str(item.get("content") or item.get("snippet") or "").strip())
        pub = str(item.get("publishedDate") or item.get("published_at") or "").strip()
        raw_score = item.get("score")
        score = (
            float(raw_score)
            if isinstance(raw_score, (int, float))
            else max(0.1, 1.0 - idx * 0.05)
        )
        out.append(
            SearchResult(
                title=title,
                url=url,
                canonical_url=canonicalize_url(url),
                snippet=snippet,
                provider="searxng",
                score=score,
                published_at=pub,
                retrieved_at=res.fetched_at,
            )
        )
    return out


def _query_brave(
    query: str,
    *,
    api_key: str,
    local_only: bool,
    max_results: int,
    max_bytes: int,
    timeout_s: float,
    transport: httpx.BaseTransport | None,
    resolver: DnsResolver | None,
    check_emergency_stop: Callable[[], None] | None,
    clock: Callable[[], float] | None,
) -> list[SearchResult]:
    res = safe_fetch_url(
        DEFAULT_BRAVE_ENDPOINT,
        local_only=local_only,
        max_bytes=max_bytes,
        timeout_s=timeout_s,
        params={"q": query, "count": str(max_results)},
        headers={
            "Accept": "application/json",
            "X-Subscription-Token": api_key,
        },
        transport=transport,
        resolver=resolver,
        check_emergency_stop=check_emergency_stop,
        clock=clock,
    )
    payload = json.loads(res.text or "{}")
    web_sec = payload.get("web", {}) if isinstance(payload, dict) else {}
    rows = web_sec.get("results", []) if isinstance(web_sec, dict) else []
    out: list[SearchResult] = []
    for idx, item in enumerate(rows[:max_results]):
        if not isinstance(item, dict):
            continue
        url = str(item.get("url") or "").strip()
        if not url:
            continue
        title = redact_secrets(str(item.get("title") or url).strip())
        snippet = redact_secrets(str(item.get("description") or "").strip())
        pub = str(item.get("page_age") or item.get("age") or "").strip()
        out.append(
            SearchResult(
                title=title,
                url=url,
                canonical_url=canonicalize_url(url),
                snippet=snippet,
                provider="brave",
                score=max(0.1, 1.0 - idx * 0.06),
                published_at=pub,
                retrieved_at=res.fetched_at,
            )
        )
    return out


def _query_duckduckgo(
    query: str,
    *,
    local_only: bool,
    max_results: int,
    max_bytes: int,
    timeout_s: float,
    transport: httpx.BaseTransport | None,
    resolver: DnsResolver | None,
    check_emergency_stop: Callable[[], None] | None,
    clock: Callable[[], float] | None,
) -> list[SearchResult]:
    res = safe_fetch_url(
        DEFAULT_DDG_HTML_ENDPOINT,
        local_only=local_only,
        max_bytes=max_bytes,
        timeout_s=timeout_s,
        params={"q": query},
        transport=transport,
        resolver=resolver,
        check_emergency_stop=check_emergency_stop,
        clock=clock,
    )
    parser = _DuckDuckGoHtmlParser()
    parser.feed(res.text or "")
    parser.close()
    out: list[SearchResult] = []
    for idx, item in enumerate(parser.items[:max_results]):
        url = item["url"]
        if not url.startswith(("http://", "https://")):
            continue
        out.append(
            SearchResult(
                title=redact_secrets(item["title"]),
                url=url,
                canonical_url=canonicalize_url(url),
                snippet=redact_secrets(item["snippet"]),
                provider="duckduckgo",
                score=max(0.1, 1.0 - idx * 0.06),
                retrieved_at=res.fetched_at,
            )
        )
    return out


def search_web(
    query: str,
    *,
    local_only: bool = True,
    search_provider: str = "auto",
    searxng_url: str = "",
    brave_api_key: str | None = None,
    secrets_path: Path | None = None,
    max_results: int = 8,
    expand_queries: bool = True,
    max_queries: int = 3,
    max_fetch_bytes: int = DEFAULT_MAX_FETCH_BYTES,
    timeout_s: float = 10.0,
    transport: httpx.BaseTransport | None = None,
    resolver: DnsResolver | None = None,
    check_emergency_stop: Callable[[], None] | None = None,
    clock: Callable[[], float] | None = None,
) -> SearchResponse:
    """Execute query-expanded web search with deduplication & strict `local_only` policy."""
    if check_emergency_stop is not None:
        check_emergency_stop()

    cleaned_query = " ".join((query or "").split()).strip()
    if not cleaned_query:
        return SearchResponse(
            ok=False,
            query="",
            expanded_queries=[],
            provider=search_provider,
            error="Search query cannot be empty.",
        )

    api_key = brave_api_key if brave_api_key is not None else load_brave_api_key(secrets_path)
    try:
        chosen = _resolve_provider(
            preferred=search_provider,
            local_only=local_only,
            searxng_url=searxng_url,
            brave_api_key=api_key,
        )
    except SearchPolicyError as exc:
        return SearchResponse(
            ok=False,
            query=cleaned_query,
            expanded_queries=[cleaned_query],
            provider=search_provider,
            blocked=True,
            error=str(exc),
        )

    queries = (
        expand_search_queries(cleaned_query, max_queries=max_queries)
        if expand_queries
        else [cleaned_query]
    )
    query_terms = {w.lower() for w in re.findall(r"[a-zA-Z0-9_-]{2,}", cleaned_query)}

    deduped: dict[str, SearchResult] = {}
    warnings: list[str] = []

    for q_variant in queries:
        try:
            if chosen == "searxng":
                batch = _query_searxng(
                    q_variant,
                    searxng_url=searxng_url,
                    local_only=local_only,
                    max_results=max_results,
                    max_bytes=max_fetch_bytes,
                    timeout_s=timeout_s,
                    transport=transport,
                    resolver=resolver,
                    check_emergency_stop=check_emergency_stop,
                    clock=clock,
                )
            elif chosen == "brave":
                batch = _query_brave(
                    q_variant,
                    api_key=api_key,
                    local_only=local_only,
                    max_results=max_results,
                    max_bytes=max_fetch_bytes,
                    timeout_s=timeout_s,
                    transport=transport,
                    resolver=resolver,
                    check_emergency_stop=check_emergency_stop,
                    clock=clock,
                )
            else:
                batch = _query_duckduckgo(
                    q_variant,
                    local_only=local_only,
                    max_results=max_results,
                    max_bytes=max_fetch_bytes,
                    timeout_s=timeout_s,
                    transport=transport,
                    resolver=resolver,
                    check_emergency_stop=check_emergency_stop,
                    clock=clock,
                )
        except FetchPolicyError as exc:
            return SearchResponse(
                ok=False,
                query=cleaned_query,
                expanded_queries=queries,
                provider=chosen,
                blocked=True,
                error=str(exc),
            )
        except Exception as exc:
            warnings.append(f"{chosen} query '{q_variant}' failed: {exc}")
            continue

        for item in batch:
            key = item.canonical_url or item.url
            text_terms = {
                w.lower() for w in re.findall(r"[a-zA-Z0-9_-]{2,}", item.title + " " + item.snippet)
            }
            overlap_bonus = 0.08 * len(query_terms & text_terms)
            item.score = item.score + overlap_bonus
            existing = deduped.get(key)
            if existing is None:
                deduped[key] = item
            else:
                existing.score = max(existing.score, item.score) + 0.15
                if len(item.snippet) > len(existing.snippet):
                    existing.snippet = item.snippet
                if item.published_at and not existing.published_at:
                    existing.published_at = item.published_at

    if not deduped and warnings:
        return SearchResponse(
            ok=False,
            query=cleaned_query,
            expanded_queries=queries,
            provider=chosen,
            error="; ".join(warnings),
            warnings=warnings,
        )

    ranked = sorted(deduped.values(), key=lambda r: r.score, reverse=True)[: max(1, max_results)]
    ts_now = clock() if clock is not None else datetime.now(UTC).timestamp()
    for item in ranked:
        if item.retrieved_at <= 0:
            item.retrieved_at = ts_now

    return SearchResponse(
        ok=True,
        query=cleaned_query,
        expanded_queries=queries,
        provider=chosen,
        results=ranked,
        warnings=warnings,
    )
