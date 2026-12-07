"""Hybrid SQLite FTS5 + TF-IDF + recency/scope memory retrieval pipeline."""

from __future__ import annotations

import sqlite3
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any

from .migrations import normalize_category, supports_fts5
from .ranking import RankedCandidate, RankingWeights, score_candidates, tokenize


@dataclass(slots=True)
class MemoryRecord:
    """Structured persistent memory stored in SQLite (`memories`)."""

    id: str
    content: str
    category: str
    project_scope: str | None
    fact_key: str | None
    confidence: float
    importance: float
    source: str
    reinforcements: int
    contradicts_id: str | None
    created_at: float
    updated_at: float
    expires_at: float | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "content": self.content,
            "category": self.category,
            "project_scope": self.project_scope,
            "fact_key": self.fact_key,
            "confidence": self.confidence,
            "importance": self.importance,
            "source": self.source,
            "reinforcements": self.reinforcements,
            "contradicts_id": self.contradicts_id,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
            "expires_at": self.expires_at,
        }


@dataclass(slots=True)
class ScoredMemory:
    """Retrieved memory paired with relevance score and feature breakdown."""

    memory: MemoryRecord
    score: float
    breakdown: dict[str, float] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        data = self.memory.to_dict()
        data["score"] = self.score
        data["breakdown"] = dict(self.breakdown)
        return data


def row_to_record(row: sqlite3.Row | tuple[Any, ...]) -> MemoryRecord:
    return MemoryRecord(
        id=str(row[0]),
        content=str(row[1]),
        category=str(row[2]),
        project_scope=str(row[3]) if row[3] else None,
        fact_key=str(row[4]) if row[4] else None,
        confidence=float(row[5]),
        importance=float(row[6]),
        source=str(row[7]),
        reinforcements=int(row[8]),
        contradicts_id=str(row[9]) if row[9] else None,
        created_at=float(row[10]),
        updated_at=float(row[11]),
        expires_at=float(row[12]) if row[12] is not None else None,
    )


def _fts_or_query(raw_query: str) -> str:
    tokens = tokenize(raw_query)
    if not tokens:
        return ""
    # Quote every token so FTS5 operators/punctuation never raise OperationalError
    quoted = [f'"{t.replace(chr(34), "")}"' for t in tokens[:12]]
    return " OR ".join(quoted)


_MEMORY_COLS = (
    "m.id, m.content, m.category, m.project_scope, m.fact_key, "
    "m.confidence, m.importance, m.source, m.reinforcements, "
    "m.contradicts_id, m.created_at, m.updated_at, m.expires_at"
)


def retrieve_memories(
    conn: sqlite3.Connection,
    query: str,
    *,
    now: float,
    project_scope: str | None = None,
    categories: Sequence[str] | None = None,
    limit: int = 10,
    include_expired: bool = False,
    weights: RankingWeights | None = None,
) -> list[ScoredMemory]:
    """Gather FTS5 + top contextual candidates and rank them deterministically."""
    if limit <= 0:
        return []

    where_clauses: list[str] = []
    params: list[Any] = []

    if not include_expired:
        where_clauses.append("(m.expires_at IS NULL OR m.expires_at > ?)")
        params.append(now)

    if categories:
        norm_cats = [normalize_category(c) for c in categories]
        placeholders = ",".join("?" for _ in norm_cats)
        where_clauses.append(f"m.category IN ({placeholders})")
        params.extend(norm_cats)

    where_sql = (" WHERE " + " AND ".join(where_clauses)) if where_clauses else ""

    records_by_id: dict[str, MemoryRecord] = {}
    bm25_by_id: dict[str, float] = {}

    fts_expr = _fts_or_query(query)
    if fts_expr and supports_fts5(conn):
        fts_where = (
            " WHERE memories_fts MATCH ? "
            + (" AND " + " AND ".join(where_clauses) if where_clauses else "")
        )
        fts_sql = (
            f"SELECT {_MEMORY_COLS}, bm25(memories_fts) AS rank "
            "FROM memories_fts JOIN memories m ON memories_fts.rowid = m.rowid"
            f"{fts_where} "
            "ORDER BY rank ASC LIMIT ?"
        )
        try:
            for row in conn.execute(fts_sql, [fts_expr, *params, max(30, limit * 5)]).fetchall():
                rec = row_to_record(row[:13])
                records_by_id[rec.id] = rec
                bm25_by_id[rec.id] = float(row[13])
        except sqlite3.Error:
            pass

    # Merge recent/high-importance & project-scoped baseline pool so TF-IDF and scope still work
    pool_sql = (
        f"SELECT {_MEMORY_COLS} FROM memories m{where_sql} "
        "ORDER BY (CASE WHEN lower(coalesce(m.project_scope,'')) = lower(?) THEN 0 ELSE 1 END), "
        "m.importance DESC, m.updated_at DESC LIMIT ?"
    )
    pool_limit = max(60, limit * 8)
    for row in conn.execute(
        pool_sql, [*params, (project_scope or "").strip(), pool_limit]
    ).fetchall():
        rec = row_to_record(row)
        records_by_id.setdefault(rec.id, rec)

    if not records_by_id:
        return []

    ranked_inputs = [
        RankedCandidate(
            memory_id=rec.id,
            content=rec.content,
            category=rec.category,
            project_scope=rec.project_scope,
            confidence=rec.confidence,
            importance=rec.importance,
            updated_at=rec.updated_at,
            fts_rank=bm25_by_id.get(rec.id),
        )
        for rec in records_by_id.values()
    ]
    ranked = score_candidates(
        query,
        ranked_inputs,
        now=now,
        active_project=project_scope,
        weights=weights,
    )

    out: list[ScoredMemory] = []
    for item in ranked[:limit]:
        out.append(
            ScoredMemory(
                memory=records_by_id[item.memory_id],
                score=item.score,
                breakdown=item.breakdown,
            )
        )
    return out
