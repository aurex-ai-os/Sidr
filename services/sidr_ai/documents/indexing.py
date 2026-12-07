"""Lightweight SQLite FTS5 + hybrid BM25/TF-IDF local document intelligence index."""

from __future__ import annotations

import hashlib
import json
import math
import re
import sqlite3
import time
from collections import Counter
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ..security.paths import PathPolicy
from .ingestion import (
    DEFAULT_CHUNK_CHARS,
    DEFAULT_CHUNK_OVERLAP_CHARS,
    DEFAULT_EXCLUDED_GLOBS,
    chunk_document,
    discover_documents_for_ingestion,
)
from .parsers import parse_document

_TOKEN_RE = re.compile(r"[a-zA-Z0-9_]{2,}")


def default_documents_db_path(data_dir: Path | None = None) -> Path:
    base = (data_dir or (Path.home() / ".local" / "share" / "sidr")).expanduser()
    return base / "documents.db"


def _fts5_query(raw_query: str) -> str:
    tokens = _TOKEN_RE.findall((raw_query or "").lower())
    seen: list[str] = []
    for tok in tokens:
        if tok not in seen:
            seen.append(tok)
        if len(seen) >= 12:
            break
    if not seen:
        return ""
    return " OR ".join(f'"{tok}"' for tok in seen)


def _tfidf_cosine(
    query_terms: Counter[str],
    doc_terms: Counter[str],
    df: dict[str, int],
    total_docs: int,
) -> float:
    if not query_terms or not doc_terms:
        return 0.0
    n_docs = max(1, total_docs)
    dot = 0.0
    norm_q = 0.0
    norm_d = 0.0
    for term, q_tf in query_terms.items():
        idf = math.log(1.0 + (n_docs / (1.0 + df.get(term, 0))))
        qw = (1.0 + math.log(q_tf)) * idf
        norm_q += qw * qw
        if term in doc_terms:
            dw = (1.0 + math.log(doc_terms[term])) * idf
            dot += qw * dw
    for term, d_tf in doc_terms.items():
        idf = math.log(1.0 + (n_docs / (1.0 + df.get(term, 0))))
        dw = (1.0 + math.log(d_tf)) * idf
        norm_d += dw * dw
    denom = math.sqrt(norm_q) * math.sqrt(norm_d)
    if denom <= 0.0:
        return 0.0
    return dot / denom


@dataclass(slots=True)
class IndexedDocumentRecord:
    """Metadata row stored for an indexed local document."""

    doc_id: str
    path: str
    canonical_path: str
    collection: str
    title: str
    doc_type: str
    sha256: str
    size_bytes: int
    mtime: float
    chunk_count: int
    indexed_at: float
    metadata: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "doc_id": self.doc_id,
            "path": self.path,
            "canonical_path": self.canonical_path,
            "collection": self.collection,
            "title": self.title,
            "doc_type": self.doc_type,
            "sha256": self.sha256,
            "size_bytes": self.size_bytes,
            "mtime": self.mtime,
            "chunk_count": self.chunk_count,
            "indexed_at": self.indexed_at,
            "metadata": dict(self.metadata),
        }


@dataclass(slots=True)
class DocumentSearchHit:
    """Ranked chunk search result from local FTS5 + TF-IDF index."""

    doc_id: str
    path: str
    collection: str
    title: str
    doc_type: str
    chunk_index: int
    snippet: str
    score: float
    indexed_at: float

    def to_dict(self) -> dict[str, Any]:
        return {
            "doc_id": self.doc_id,
            "path": self.path,
            "collection": self.collection,
            "title": self.title,
            "doc_type": self.doc_type,
            "chunk_index": self.chunk_index,
            "snippet": self.snippet,
            "score": round(self.score, 4),
            "indexed_at": self.indexed_at,
        }


class DocumentIndexStore:
    """On-demand SQLite WAL + FTS5 document index with hybrid BM25/TF-IDF retrieval."""

    def __init__(
        self,
        data_dir: Path | None = None,
        *,
        db_path: Path | None = None,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.data_dir = (data_dir or (Path.home() / ".local" / "share" / "sidr")).expanduser()
        self.db_path = (db_path or default_documents_db_path(self.data_dir)).expanduser()
        self.clock = clock or time.time

    def _connect(self) -> sqlite3.Connection:
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(self.db_path), timeout=4.0)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA synchronous=NORMAL")
        conn.execute("PRAGMA foreign_keys=ON")
        conn.execute("PRAGMA busy_timeout=4000")
        self._ensure_schema(conn)
        return conn

    def _ensure_schema(self, conn: sqlite3.Connection) -> None:
        conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS documents (
                doc_id TEXT PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                canonical_path TEXT NOT NULL,
                collection TEXT NOT NULL DEFAULT 'default',
                title TEXT NOT NULL,
                doc_type TEXT NOT NULL,
                sha256 TEXT NOT NULL,
                size_bytes INTEGER NOT NULL,
                mtime REAL NOT NULL,
                chunk_count INTEGER NOT NULL,
                indexed_at REAL NOT NULL,
                metadata_json TEXT NOT NULL DEFAULT '{}'
            );

            CREATE INDEX IF NOT EXISTS idx_documents_collection
                ON documents(collection, indexed_at DESC);

            CREATE TABLE IF NOT EXISTS doc_chunks (
                chunk_id INTEGER PRIMARY KEY AUTOINCREMENT,
                doc_id TEXT NOT NULL REFERENCES documents(doc_id) ON DELETE CASCADE,
                chunk_index INTEGER NOT NULL,
                collection TEXT NOT NULL,
                title TEXT NOT NULL,
                path TEXT NOT NULL,
                content TEXT NOT NULL,
                token_count INTEGER NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_doc_chunks_doc
                ON doc_chunks(doc_id, chunk_index);

            CREATE VIRTUAL TABLE IF NOT EXISTS doc_chunks_fts USING fts5(
                chunk_id UNINDEXED,
                doc_id UNINDEXED,
                collection UNINDEXED,
                title,
                path,
                content,
                tokenize='porter unicode61'
            );
            """
        )

    @staticmethod
    def _doc_id_for_path(canonical_path: Path) -> str:
        return hashlib.sha256(str(canonical_path).encode("utf-8")).hexdigest()[:16]

    def index_path(
        self,
        target: Path | str,
        *,
        collection: str = "default",
        path_policy: PathPolicy | None = None,
        excluded_paths: Iterable[str] = (),
        excluded_globs: Iterable[str] = DEFAULT_EXCLUDED_GLOBS,
        max_file_mb: int = 20,
        chunk_chars: int = DEFAULT_CHUNK_CHARS,
        overlap_chars: int = DEFAULT_CHUNK_OVERLAP_CHARS,
        force: bool = False,
    ) -> dict[str, Any]:
        """Scan `target` with PathPolicy/exclusions, parse files, and index into SQLite FTS5."""
        policy = path_policy or PathPolicy()
        col_name = (collection or "default").strip() or "default"
        scan = discover_documents_for_ingestion(
            Path(target),
            path_policy=policy,
            excluded_paths=excluded_paths,
            excluded_globs=excluded_globs,
            max_file_mb=max_file_mb,
        )

        indexed_docs: list[dict[str, Any]] = []
        unchanged_count = 0
        failed_docs: list[dict[str, str]] = []
        skipped = [{"path": s.path, "reason": s.reason} for s in scan.skipped]
        now_ts = self.clock()

        with self._connect() as conn:
            for file_path in scan.accepted:
                try:
                    stat = file_path.stat()
                    file_bytes = file_path.read_bytes()
                    digest = hashlib.sha256(file_bytes).hexdigest()
                except OSError as exc:
                    failed_docs.append({"path": str(file_path), "error": str(exc)})
                    continue

                canon_str = str(file_path)
                doc_id = self._doc_id_for_path(file_path)
                existing = conn.execute(
                    "SELECT doc_id, sha256, collection FROM documents WHERE path = ?",
                    (canon_str,),
                ).fetchone()

                if (
                    existing is not None
                    and not force
                    and existing["sha256"] == digest
                    and existing["collection"] == col_name
                ):
                    unchanged_count += 1
                    continue

                parsed = parse_document(file_path)
                if not parsed.ok or not parsed.text.strip():
                    failed_docs.append(
                        {
                            "path": canon_str,
                            "error": parsed.error or "No extractable text content",
                        }
                    )
                    continue

                chunks = chunk_document(
                    parsed.text,
                    chunk_chars=chunk_chars,
                    overlap_chars=overlap_chars,
                )
                if not chunks:
                    failed_docs.append({"path": canon_str, "error": "Document produced 0 chunks"})
                    continue

                if existing is not None:
                    old_id = str(existing["doc_id"])
                    conn.execute("DELETE FROM doc_chunks_fts WHERE doc_id = ?", (old_id,))
                    conn.execute("DELETE FROM documents WHERE doc_id = ?", (old_id,))

                meta = {
                    **parsed.metadata,
                    "parser": parsed.parser_used,
                    "page_count": parsed.page_count,
                    "warnings": parsed.warnings,
                }
                conn.execute(
                    """
                    INSERT INTO documents (
                        doc_id, path, canonical_path, collection, title, doc_type,
                        sha256, size_bytes, mtime, chunk_count, indexed_at, metadata_json
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        doc_id,
                        canon_str,
                        canon_str,
                        col_name,
                        parsed.title[:300],
                        parsed.doc_type,
                        digest,
                        stat.st_size,
                        stat.st_mtime,
                        len(chunks),
                        now_ts,
                        json.dumps(meta, ensure_ascii=False),
                    ),
                )

                for ch in chunks:
                    cur = conn.execute(
                        """
                        INSERT INTO doc_chunks (
                            doc_id, chunk_index, collection, title, path, content, token_count
                        ) VALUES (?, ?, ?, ?, ?, ?, ?)
                        """,
                        (
                            doc_id,
                            ch.chunk_index,
                            col_name,
                            parsed.title[:300],
                            canon_str,
                            ch.text,
                            ch.token_count,
                        ),
                    )
                    chunk_id = cur.lastrowid
                    conn.execute(
                        """
                        INSERT INTO doc_chunks_fts (
                            chunk_id, doc_id, collection, title, path, content
                        ) VALUES (?, ?, ?, ?, ?, ?)
                        """,
                        (chunk_id, doc_id, col_name, parsed.title[:300], canon_str, ch.text),
                    )

                indexed_docs.append(
                    {
                        "doc_id": doc_id,
                        "path": canon_str,
                        "title": parsed.title,
                        "doc_type": parsed.doc_type,
                        "collection": col_name,
                        "chunks": len(chunks),
                        "parser": parsed.parser_used,
                    }
                )
            conn.commit()

        return {
            "ok": True,
            "collection": col_name,
            "indexed": indexed_docs,
            "indexed_count": len(indexed_docs),
            "unchanged_count": unchanged_count,
            "skipped": skipped,
            "skipped_count": len(skipped),
            "failed": failed_docs,
            "failed_count": len(failed_docs),
        }

    def search(
        self,
        query: str,
        *,
        collection: str = "",
        limit: int = 8,
    ) -> list[DocumentSearchHit]:
        """Search indexed chunks using SQLite FTS5 BM25 + TF-IDF re-ranking."""
        cleaned = " ".join((query or "").split()).strip()
        if not cleaned or not self.db_path.is_file():
            return []

        cap = max(1, min(50, int(limit)))
        col_filter = collection.strip()
        fts_expr = _fts5_query(cleaned)
        candidates: list[dict[str, Any]] = []
        seen_chunk_ids: set[int] = set()

        with self._connect() as conn:
            if fts_expr:
                sql = """
                    SELECT
                        f.chunk_id,
                        f.doc_id,
                        c.chunk_index,
                        c.collection,
                        c.title,
                        c.path,
                        c.content,
                        d.doc_type,
                        d.indexed_at,
                        bm25(doc_chunks_fts, 0.0, 0.0, 0.0, 2.0, 0.8, 1.0) AS raw_bm25
                    FROM doc_chunks_fts AS f
                    JOIN doc_chunks AS c ON c.chunk_id = f.chunk_id
                    JOIN documents AS d ON d.doc_id = f.doc_id
                    WHERE doc_chunks_fts MATCH ?
                """
                params: list[Any] = [fts_expr]
                if col_filter:
                    sql += " AND c.collection = ?"
                    params.append(col_filter)
                sql += " ORDER BY raw_bm25 ASC LIMIT ?"
                params.append(max(24, cap * 4))
                for row in conn.execute(sql, params):
                    cid = int(row["chunk_id"])
                    seen_chunk_ids.add(cid)
                    candidates.append(dict(row))

            if len(candidates) < cap:
                # Lightweight substring fallback for exact code symbols/identifiers
                like_pat = f"%{cleaned.lower()}%"
                fb_sql = """
                    SELECT
                        c.chunk_id,
                        c.doc_id,
                        c.chunk_index,
                        c.collection,
                        c.title,
                        c.path,
                        c.content,
                        d.doc_type,
                        d.indexed_at,
                        0.0 AS raw_bm25
                    FROM doc_chunks AS c
                    JOIN documents AS d ON d.doc_id = c.doc_id
                    WHERE lower(c.content) LIKE ?
                """
                fb_params: list[Any] = [like_pat]
                if col_filter:
                    fb_sql += " AND c.collection = ?"
                    fb_params.append(col_filter)
                fb_sql += " LIMIT ?"
                fb_params.append(max(12, cap * 2))
                for row in conn.execute(fb_sql, fb_params):
                    cid = int(row["chunk_id"])
                    if cid not in seen_chunk_ids:
                        seen_chunk_ids.add(cid)
                        candidates.append(dict(row))

        if not candidates:
            return []

        q_tokens = Counter(_TOKEN_RE.findall(cleaned.lower()))
        doc_tokens_list = [
            Counter(_TOKEN_RE.findall((c["title"] + " " + c["content"]).lower()))
            for c in candidates
        ]
        df: dict[str, int] = {}
        for d_cnt in doc_tokens_list:
            for term in d_cnt:
                df[term] = df.get(term, 0) + 1

        q_lower = cleaned.lower()
        scored: list[DocumentSearchHit] = []
        for idx, cand in enumerate(candidates):
            # bm25() in SQLite returns negative values where more negative is better.
            bm25_mag = max(0.0, -float(cand["raw_bm25"]))
            bm25_norm = bm25_mag / (1.0 + bm25_mag) if bm25_mag > 0 else 0.0
            tfidf = _tfidf_cosine(q_tokens, doc_tokens_list[idx], df, len(candidates))
            phrase_bonus = 0.25 if q_lower in cand["content"].lower() else 0.0
            score = (0.55 * bm25_norm) + (0.45 * tfidf) + phrase_bonus
            snippet = " ".join(str(cand["content"]).split())[:480]
            scored.append(
                DocumentSearchHit(
                    doc_id=str(cand["doc_id"]),
                    path=str(cand["path"]),
                    collection=str(cand["collection"]),
                    title=str(cand["title"]),
                    doc_type=str(cand["doc_type"]),
                    chunk_index=int(cand["chunk_index"]),
                    snippet=snippet,
                    score=score,
                    indexed_at=float(cand["indexed_at"]),
                )
            )

        scored.sort(key=lambda h: h.score, reverse=True)
        return scored[:cap]

    def list_documents(
        self, *, collection: str = "", limit: int = 100
    ) -> list[IndexedDocumentRecord]:
        if not self.db_path.is_file():
            return []
        col_filter = collection.strip()
        sql = "SELECT * FROM documents"
        params: list[Any] = []
        if col_filter:
            sql += " WHERE collection = ?"
            params.append(col_filter)
        sql += " ORDER BY indexed_at DESC LIMIT ?"
        params.append(max(1, min(500, int(limit))))

        with self._connect() as conn:
            rows = conn.execute(sql, params).fetchall()
        out: list[IndexedDocumentRecord] = []
        for row in rows:
            try:
                meta = json.loads(row["metadata_json"] or "{}")
            except json.JSONDecodeError:
                meta = {}
            out.append(
                IndexedDocumentRecord(
                    doc_id=str(row["doc_id"]),
                    path=str(row["path"]),
                    canonical_path=str(row["canonical_path"]),
                    collection=str(row["collection"]),
                    title=str(row["title"]),
                    doc_type=str(row["doc_type"]),
                    sha256=str(row["sha256"]),
                    size_bytes=int(row["size_bytes"]),
                    mtime=float(row["mtime"]),
                    chunk_count=int(row["chunk_count"]),
                    indexed_at=float(row["indexed_at"]),
                    metadata=meta if isinstance(meta, dict) else {},
                )
            )
        return out

    def remove_document(self, target: str) -> dict[str, Any]:
        cleaned = (target or "").strip()
        if not cleaned:
            return {"ok": False, "error": "Document ID or path is required."}
        if not self.db_path.is_file():
            return {"ok": False, "error": "Document index database does not exist."}

        canon_candidate = ""
        try:
            canon_candidate = str(Path(cleaned).expanduser().resolve(strict=False))
        except OSError:
            canon_candidate = cleaned

        with self._connect() as conn:
            row = conn.execute(
                (
                    "SELECT doc_id, path FROM documents "
                    "WHERE doc_id = ? OR path = ? OR canonical_path = ?"
                ),
                (cleaned, cleaned, canon_candidate),
            ).fetchone()
            if row is None:
                return {"ok": False, "error": f"Document not found in index: {cleaned}"}
            doc_id = str(row["doc_id"])
            removed_path = str(row["path"])
            conn.execute("DELETE FROM doc_chunks_fts WHERE doc_id = ?", (doc_id,))
            conn.execute("DELETE FROM documents WHERE doc_id = ?", (doc_id,))
            conn.commit()
        return {"ok": True, "doc_id": doc_id, "path": removed_path}

    def stats(self) -> dict[str, Any]:
        if not self.db_path.is_file():
            return {"documents": 0, "chunks": 0, "collections": {}, "db_bytes": 0}
        with self._connect() as conn:
            doc_cnt = int(conn.execute("SELECT COUNT(*) FROM documents").fetchone()[0])
            chunk_cnt = int(conn.execute("SELECT COUNT(*) FROM doc_chunks").fetchone()[0])
            cols = {
                str(r[0]): int(r[1])
                for r in conn.execute(
                    "SELECT collection, COUNT(*) FROM documents GROUP BY collection"
                ).fetchall()
            }
        return {
            "documents": doc_cnt,
            "chunks": chunk_cnt,
            "collections": cols,
            "db_bytes": self.db_path.stat().st_size,
        }
