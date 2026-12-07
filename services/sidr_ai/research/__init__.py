"""Local-first Web Research subsystem (SSRF-safe fetch, extraction, search & citations)."""

from .citations import (
    CitationSource,
    CitationTracker,
    ConflictFlag,
    canonicalize_url,
    compute_freshness_label,
)
from .extraction import (
    ExtractedPage,
    extract_readable_content,
    wrap_untrusted_external_content,
)
from .fetch import (
    DEFAULT_FETCH_TIMEOUT_S,
    DEFAULT_MAX_FETCH_BYTES,
    FetchPolicyError,
    FetchResult,
    SSRFBlockedError,
    is_allowed_loopback_target,
    is_loopback_endpoint_url,
    is_loopback_host,
    safe_fetch_url,
    validate_url_target,
)
from .search import (
    SearchPolicyError,
    SearchResponse,
    SearchResult,
    expand_search_queries,
    load_brave_api_key,
    search_web,
)

__all__ = [
    "CitationSource",
    "CitationTracker",
    "ConflictFlag",
    "DEFAULT_FETCH_TIMEOUT_S",
    "DEFAULT_MAX_FETCH_BYTES",
    "ExtractedPage",
    "FetchPolicyError",
    "FetchResult",
    "SSRFBlockedError",
    "SearchPolicyError",
    "SearchResponse",
    "SearchResult",
    "canonicalize_url",
    "compute_freshness_label",
    "expand_search_queries",
    "extract_readable_content",
    "is_allowed_loopback_target",
    "is_loopback_endpoint_url",
    "is_loopback_host",
    "load_brave_api_key",
    "safe_fetch_url",
    "search_web",
    "validate_url_target",
    "wrap_untrusted_external_content",
]
