"""Structured SQLite Memory & Hybrid Retrieval subsystem for Sidr AI."""

from __future__ import annotations

from ..security.redaction import redact_secrets
from .brain import BrainDistillation, PostTurnBrain, read_live_state, write_live_state
from .extraction import (
    MemoryCandidate,
    classify_category,
    contains_secret,
    detect_contradiction,
    extract_candidates_from_text,
    extract_fact_key,
    is_near_duplicate,
    normalize_content,
    text_similarity,
)
from .migrations import (
    MEMORY_CATEGORIES,
    SCHEMA_VERSION,
    LegacyMarkdownEntry,
    ensure_schema,
    normalize_category,
    parse_markdown_entries,
)
from .ranking import (
    RankedCandidate,
    RankingWeights,
    compute_tfidf_similarities,
    recency_decay,
    score_candidates,
    tokenize,
)
from .retrieval import MemoryRecord, ScoredMemory, retrieve_memories
from .store import DEFAULT_DATA_DIR, MemoryStore, MemoryWriteResult
from .sync import (
    decrypt_sync_blob,
    encrypt_sync_blob,
    export_encrypted_sync,
    import_encrypted_sync,
)

__all__ = [
    "DEFAULT_DATA_DIR",
    "MEMORY_CATEGORIES",
    "SCHEMA_VERSION",
    "BrainDistillation",
    "LegacyMarkdownEntry",
    "MemoryCandidate",
    "MemoryRecord",
    "MemoryStore",
    "MemoryWriteResult",
    "PostTurnBrain",
    "RankedCandidate",
    "RankingWeights",
    "ScoredMemory",
    "classify_category",
    "compute_tfidf_similarities",
    "contains_secret",
    "decrypt_sync_blob",
    "detect_contradiction",
    "encrypt_sync_blob",
    "ensure_schema",
    "export_encrypted_sync",
    "extract_candidates_from_text",
    "extract_fact_key",
    "import_encrypted_sync",
    "is_near_duplicate",
    "normalize_category",
    "normalize_content",
    "parse_markdown_entries",
    "read_live_state",
    "recency_decay",
    "redact_secrets",
    "write_live_state",
    "retrieve_memories",
    "score_candidates",
    "text_similarity",
    "tokenize",
]
