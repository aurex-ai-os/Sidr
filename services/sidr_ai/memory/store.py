"""SQLite-backed MemoryStore with Markdown migration, secret guardrails, and conflict tracking."""

from __future__ import annotations

import json
import os
import sqlite3
import time
import uuid
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from ..security.redaction import redact_secrets
from .extraction import (
    classify_category,
    contains_secret,
    detect_contradiction,
    extract_candidates_from_text,
    extract_fact_key,
    is_near_duplicate,
    normalize_content,
)
from .migrations import (
    MEMORY_CATEGORIES,
    ensure_schema,
    get_meta,
    normalize_category,
    parse_markdown_entries,
    set_meta,
)
from .retrieval import MemoryRecord, ScoredMemory, retrieve_memories, row_to_record

DEFAULT_DATA_DIR = Path.home() / ".local" / "share" / "sidr"


@dataclass(slots=True)
class MemoryWriteResult:
    """Outcome of attempting to persist a memory candidate."""

    ok: bool
    action: str  # "added" | "merged" | "contradiction" | "rejected_secret" | "paused" | "empty"
    record: MemoryRecord | None = None
    contradicts: MemoryRecord | None = None
    warning: str = ""
    reason: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "action": self.action,
            "record": self.record.to_dict() if self.record is not None else None,
            "contradicts": self.contradicts.to_dict() if self.contradicts is not None else None,
            "warning": self.warning,
            "reason": self.reason,
        }


class MemoryStore:
    """Structured SQLite memory source-of-truth with Markdown migration & secret guardrails."""

    def __init__(
        self,
        data_dir: Path | None = None,
        paused: bool = False,
        *,
        extra_secrets: Iterable[str] = (),
        clock: Callable[[], float] | None = None,
        auto_migrate: bool = True,
    ) -> None:
        self.data_dir = (data_dir or DEFAULT_DATA_DIR).expanduser()
        self.user_path = self.data_dir / "USER.md"
        self.memory_path = self.data_dir / "MEMORY.md"
        self.db_path = self.data_dir / "memory.db"
        self.paused = paused
        self.extra_secrets = tuple(s for s in extra_secrets if s)
        self._clock = clock or time.time
        self._auto_migrate = auto_migrate

    def _connect(self) -> sqlite3.Connection:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(self.db_path), timeout=5.0)
        ensure_schema(conn, clock=self._clock)
        return conn

    def _migrate_legacy_if_needed(self, conn: sqlite3.Connection) -> int:
        if not self._auto_migrate or self.paused:
            return 0
        if get_meta(conn, "legacy_markdown_migrated") == "1":
            return 0

        imported = 0
        for path, default_cat, src in (
            (self.user_path, "profile", "migration:USER.md"),
            (self.memory_path, "event", "migration:MEMORY.md"),
        ):
            if not path.is_file():
                continue
            try:
                raw = path.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            entries = parse_markdown_entries(raw, default_category=default_cat, source=src)
            for entry in entries:
                scrubbed = redact_secrets(entry.content, extra_secrets=self.extra_secrets).strip()
                if not scrubbed:
                    continue
                res = self._insert_or_merge_conn(
                    conn,
                    content=scrubbed,
                    category=entry.category,
                    project_scope=entry.project_scope,
                    confidence=entry.confidence,
                    importance=entry.importance,
                    source=src,
                    fact_key=entry.fact_key,
                    expires_at=entry.expires_at,
                    created_at=entry.created_at,
                    updated_at=entry.updated_at,
                )
                if res.ok and res.action in ("added", "contradiction"):
                    imported += 1

        set_meta(conn, "legacy_markdown_migrated", "1")
        return imported

    def ensure_initialized(self) -> None:
        """Initialize SQLite schema (+ migrate existing USER.md/MEMORY.md if unpaused)."""
        if self.paused:
            return
        with self._connect() as conn:
            self._migrate_legacy_if_needed(conn)
        if not self.user_path.exists():
            self.user_path.write_text(
                "# Sidr User Profile\n\n- Shell: Sidr (Wayland / Hyprland + Quickshell)\n",
                encoding="utf-8",
            )
        if not self.memory_path.exists():
            self.memory_path.write_text(
                "# Sidr Persistent Memory\n\n",
                encoding="utf-8",
            )

    def _find_similar_or_conflicting(
        self,
        conn: sqlite3.Connection,
        *,
        content: str,
        category: str,
        project_scope: str | None,
        fact_key: str | None,
        now: float,
    ) -> tuple[MemoryRecord | None, MemoryRecord | None]:
        """Return `(duplicate_record, contradicting_record)` among active memories."""
        scope_norm = (project_scope or "").strip().lower()
        rows = conn.execute(
            """
            SELECT id, content, category, project_scope, fact_key,
                   confidence, importance, source, reinforcements,
                   contradicts_id, created_at, updated_at, expires_at
            FROM memories
            WHERE (expires_at IS NULL OR expires_at > ?)
            ORDER BY updated_at DESC
            LIMIT 250
            """,
            (now,),
        ).fetchall()

        duplicate: MemoryRecord | None = None
        contradiction: MemoryRecord | None = None

        for row in rows:
            rec = row_to_record(row)
            rec_scope = (rec.project_scope or "").strip().lower()
            # Contradictions/duplicates match within same scope or global vs scoped
            if scope_norm and rec_scope and scope_norm != rec_scope:
                continue

            if detect_contradiction(content, fact_key, rec.content, rec.fact_key):
                if contradiction is None:
                    contradiction = rec
                continue

            same_norm = normalize_content(content) == normalize_content(rec.content)
            near_dup = (
                rec.category == category or bool(fact_key and rec.fact_key == fact_key)
            ) and is_near_duplicate(content, rec.content)
            if (same_norm or near_dup) and duplicate is None:
                duplicate = rec

        return duplicate, contradiction

    def _insert_or_merge_conn(
        self,
        conn: sqlite3.Connection,
        *,
        content: str,
        category: str,
        project_scope: str | None,
        confidence: float,
        importance: float,
        source: str,
        fact_key: str | None,
        expires_at: float | None,
        created_at: float | None = None,
        updated_at: float | None = None,
    ) -> MemoryWriteResult:
        now = self._clock()
        c_at = float(created_at) if created_at is not None else now
        u_at = float(updated_at) if updated_at is not None else now
        cat = normalize_category(category)
        scope = project_scope.strip() if project_scope and project_scope.strip() else None
        fkey = fact_key or extract_fact_key(content, cat)

        dup, conflict = self._find_similar_or_conflicting(
            conn,
            content=content,
            category=cat,
            project_scope=scope,
            fact_key=fkey,
            now=now,
        )

        if dup is not None and conflict is None:
            new_conf = min(0.99, max(dup.confidence, confidence) + 0.05)
            new_imp = max(dup.importance, importance)
            new_reinf = dup.reinforcements + 1
            new_scope = dup.project_scope or scope
            with conn:
                conn.execute(
                    """
                    UPDATE memories
                    SET confidence = ?, importance = ?, reinforcements = ?,
                        project_scope = ?, updated_at = ?
                    WHERE id = ?
                    """,
                    (new_conf, new_imp, new_reinf, new_scope, now, dup.id),
                )
            updated_row = conn.execute(
                """
                SELECT id, content, category, project_scope, fact_key,
                       confidence, importance, source, reinforcements,
                       contradicts_id, created_at, updated_at, expires_at
                FROM memories WHERE id = ?
                """,
                (dup.id,),
            ).fetchone()
            assert updated_row is not None
            return MemoryWriteResult(
                ok=True,
                action="merged",
                record=row_to_record(updated_row),
            )

        mem_id = f"mem-{uuid.uuid4().hex[:10]}"
        contradicts_id = conflict.id if conflict is not None else None
        with conn:
            conn.execute(
                """
                INSERT INTO memories (
                    id, content, normalized_content, category, project_scope,
                    fact_key, confidence, importance, source, reinforcements,
                    contradicts_id, created_at, updated_at, expires_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    mem_id,
                    content,
                    normalize_content(content),
                    cat,
                    scope,
                    fkey,
                    max(0.05, min(1.0, float(confidence))),
                    max(0.05, min(1.0, float(importance))),
                    source,
                    1,
                    contradicts_id,
                    c_at,
                    u_at,
                    expires_at,
                ),
            )
        inserted_row = conn.execute(
            """
            SELECT id, content, category, project_scope, fact_key,
                   confidence, importance, source, reinforcements,
                   contradicts_id, created_at, updated_at, expires_at
            FROM memories WHERE id = ?
            """,
            (mem_id,),
        ).fetchone()
        assert inserted_row is not None
        rec = row_to_record(inserted_row)
        if conflict is not None:
            return MemoryWriteResult(
                ok=True,
                action="contradiction",
                record=rec,
                contradicts=conflict,
                warning=(
                    f"Memory '{rec.content}' conflicts with existing [{conflict.id}] "
                    f"'{conflict.content}'. Kept both for review."
                ),
            )
        return MemoryWriteResult(ok=True, action="added", record=rec)

    def add_memory(
        self,
        content: str,
        *,
        category: str | None = None,
        project_scope: str | None = None,
        confidence: float = 0.85,
        importance: float = 0.6,
        source: str = "manual",
        fact_key: str | None = None,
        expires_at: float | None = None,
        ttl_seconds: float | None = None,
        reject_secrets: bool = True,
        respect_pause: bool = True,
    ) -> MemoryWriteResult:
        """Validate, reject secrets, deduplicate/flag conflicts, and persist to SQLite."""
        if respect_pause and self.paused:
            return MemoryWriteResult(ok=False, action="paused", reason="Memory is paused.")

        raw = (content or "").strip()
        if not raw:
            return MemoryWriteResult(ok=False, action="empty", reason="Empty memory content.")

        if reject_secrets and contains_secret(raw, extra_secrets=self.extra_secrets):
            return MemoryWriteResult(
                ok=False,
                action="rejected_secret",
                reason="Blocked memory persistence: detected secret, token, or private credential.",
            )

        cleaned = redact_secrets(raw, extra_secrets=self.extra_secrets).strip()
        if not cleaned:
            return MemoryWriteResult(
                ok=False, action="empty", reason="Empty memory after scrubbing."
            )

        exp = expires_at
        if exp is None and ttl_seconds is not None:
            exp = self._clock() + max(1.0, float(ttl_seconds))

        cat = normalize_category(category) if category else classify_category(cleaned)
        with self._connect() as conn:
            self._migrate_legacy_if_needed(conn)
            return self._insert_or_merge_conn(
                conn,
                content=cleaned,
                category=cat,
                project_scope=project_scope,
                confidence=confidence,
                importance=importance,
                source=source,
                fact_key=fact_key,
                expires_at=exp,
            )

    def remember(
        self,
        note: str,
        target: str = "memory",
        *,
        category: str | None = None,
        project_scope: str | None = None,
        reject_secrets: bool = False,
    ) -> bool:
        """Backward-compatible helper writing scrubbed note to SQLite (and Markdown target)."""
        if self.paused:
            return False
        raw = (note or "").strip()
        if not raw:
            return False
        if reject_secrets and contains_secret(raw, extra_secrets=self.extra_secrets):
            return False

        cleaned = redact_secrets(raw, extra_secrets=self.extra_secrets).strip()
        if not cleaned:
            return False

        cat = category or ("profile" if target == "user" else classify_category(cleaned, "event"))
        res = self.add_memory(
            cleaned,
            category=cat,
            project_scope=project_scope,
            confidence=0.85,
            importance=0.65,
            source=f"remember:{target}",
            reject_secrets=False,
            respect_pause=True,
        )
        if not res.ok:
            return False

        # Preserve companion Markdown mirror for legacy callers inspecting MEMORY.md / USER.md
        dest = self.user_path if target == "user" else self.memory_path
        existing = dest.read_text(encoding="utf-8") if dest.is_file() else ""
        if not existing.endswith("\n") and existing != "":
            existing += "\n"
        updated = existing + f"- {cleaned}\n"
        tmp = dest.with_suffix(".md.tmp")
        tmp.write_text(updated, encoding="utf-8")
        os.replace(tmp, dest)
        return True

    def search(
        self,
        query: str,
        *,
        project_scope: str | None = None,
        categories: Sequence[str] | None = None,
        limit: int = 10,
        include_expired: bool = False,
        respect_pause: bool = True,
    ) -> list[ScoredMemory]:
        """Hybrid search across SQLite memories ordered by relevance, recency, and scope."""
        if respect_pause and self.paused:
            return []
        has_sources = (
            self.db_path.is_file() or self.user_path.is_file() or self.memory_path.is_file()
        )
        if not has_sources:
            return []
        with self._connect() as conn:
            self._migrate_legacy_if_needed(conn)
            return retrieve_memories(
                conn,
                query,
                now=self._clock(),
                project_scope=project_scope,
                categories=categories,
                limit=limit,
                include_expired=include_expired,
            )

    def list_memories(
        self,
        *,
        category: str | None = None,
        project_scope: str | None = None,
        include_expired: bool = False,
        limit: int = 100,
    ) -> list[MemoryRecord]:
        """List stored SQLite memories for CLI / Settings UI inspection."""
        if limit <= 0:
            return []
        has_sources = (
            self.db_path.is_file() or self.user_path.is_file() or self.memory_path.is_file()
        )
        if not has_sources:
            return []
        now = self._clock()
        clauses: list[str] = []
        params: list[Any] = []
        if not include_expired:
            clauses.append("(expires_at IS NULL OR expires_at > ?)")
            params.append(now)
        if category:
            clauses.append("category = ?")
            params.append(normalize_category(category))
        if project_scope:
            clauses.append("lower(coalesce(project_scope, '')) = lower(?)")
            params.append(project_scope.strip())

        where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
        sql = (
            "SELECT id, content, category, project_scope, fact_key, "
            "confidence, importance, source, reinforcements, "
            "contradicts_id, created_at, updated_at, expires_at "
            f"FROM memories{where} ORDER BY updated_at DESC LIMIT ?"
        )
        with self._connect() as conn:
            self._migrate_legacy_if_needed(conn)
            rows = conn.execute(sql, [*params, limit]).fetchall()
            return [row_to_record(r) for r in rows]

    def get_memory(self, memory_id: str) -> MemoryRecord | None:
        if not self.db_path.is_file():
            return None
        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT id, content, category, project_scope, fact_key,
                       confidence, importance, source, reinforcements,
                       contradicts_id, created_at, updated_at, expires_at
                FROM memories WHERE id = ?
                """,
                (memory_id,),
            ).fetchone()
            return row_to_record(row) if row else None

    def delete_memory(self, memory_id: str) -> bool:
        """Delete a single memory by ID cleanly."""
        if not self.db_path.is_file():
            return False
        with self._connect() as conn, conn:
            conn.execute(
                "UPDATE memories SET contradicts_id = NULL WHERE contradicts_id = ?",
                (memory_id,),
            )
            cur = conn.execute("DELETE FROM memories WHERE id = ?", (memory_id,))
            return cur.rowcount > 0

    def forget(
        self,
        memory_id: str | None = None,
        *,
        query: str | None = None,
        project_scope: str | None = None,
    ) -> int:
        """Delete a specific memory ID or all memories matching `query`."""
        if memory_id:
            return 1 if self.delete_memory(memory_id) else 0
        if not query or not query.strip():
            return 0
        matches = self.search(
            query, project_scope=project_scope, limit=25, respect_pause=False
        )
        q_low = query.strip().lower()
        removed = 0
        for item in matches:
            if (
                item.score >= 0.35 or q_low in item.memory.content.lower()
            ) and self.delete_memory(item.memory.id):
                removed += 1
        return removed

    def clear_memories(
        self, *, project_scope: str | None = None, category: str | None = None
    ) -> int:
        """Delete all memories (or filtered slice) from SQLite."""
        if not self.db_path.is_file():
            return 0
        clauses: list[str] = []
        params: list[Any] = []
        if project_scope:
            clauses.append("lower(coalesce(project_scope, '')) = lower(?)")
            params.append(project_scope.strip())
        if category:
            clauses.append("category = ?")
            params.append(normalize_category(category))
        where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
        with self._connect() as conn, conn:
            set_meta(conn, "legacy_markdown_migrated", "1")
            cur = conn.execute(f"DELETE FROM memories{where}", params)
            return int(cur.rowcount)

    def extract_from_turn(
        self,
        user_text: str,
        assistant_text: str = "",
        *,
        project_scope: str | None = None,
    ) -> list[MemoryWriteResult]:
        """Extract & persist structured memories from a conversation turn (unless paused)."""
        if self.paused:
            return []
        candidates = extract_candidates_from_text(
            user_text, assistant_text, project_scope=project_scope
        )
        results: list[MemoryWriteResult] = []
        for cand in candidates:
            res = self.add_memory(
                cand.content,
                category=cand.category,
                project_scope=cand.project_scope,
                confidence=cand.confidence,
                importance=cand.importance,
                source=cand.source,
                fact_key=cand.fact_key,
                expires_at=cand.expires_at,
                reject_secrets=True,
                respect_pause=True,
            )
            results.append(res)
        return results

    def read_context(
        self,
        max_chars: int = 2400,
        *,
        query: str = "",
        project_scope: str | None = None,
        limit: int = 12,
    ) -> str:
        """Load scrubbed, ranked memory snippets for prompts (empty when privacy-paused)."""
        if self.paused:
            return ""
        scored = self.search(
            query, project_scope=project_scope, limit=limit, respect_pause=True
        )
        if not scored:
            # Backward-compatible fallback if only raw legacy files exist before migration
            chunks: list[str] = []
            for label, path in (
                ("User Profile", self.user_path),
                ("Notes & Memory", self.memory_path),
            ):
                if path.is_file():
                    try:
                        raw = path.read_text(encoding="utf-8", errors="ignore").strip()
                        if raw:
                            chunks.append(f"## {label}\n{redact_secrets(raw)[: max_chars // 2]}")
                    except OSError:
                        continue
            return "\n\n".join(chunks)[:max_chars]

        lines = ["## Persistent Memory"]
        warnings: list[str] = []
        id_map: dict[str, str] = {}
        for item in scored:
            m = item.memory
            id_map[m.id] = m.content
            scope_tag = f" [project:{m.project_scope}]" if m.project_scope else ""
            safe_txt = redact_secrets(m.content, extra_secrets=self.extra_secrets)
            lines.append(f"- [{m.category}]{scope_tag} {safe_txt}")
            if m.contradicts_id:
                other = self.get_memory(m.contradicts_id)
                other_txt = other.content if other else m.contradicts_id
                warnings.append(
                    f"- Conflict ({m.id} vs {m.contradicts_id}): '{safe_txt}' vs '{other_txt}'"
                )

        if warnings:
            lines.append("\n### Contradiction Warnings (verify with user)")
            lines.extend(warnings[:4])

        return "\n".join(lines)[:max_chars]

    def export_markdown(
        self, path: Path | None = None, *, include_metadata: bool = True
    ) -> str:
        """Render all non-expired SQLite memories to clean Markdown (optionally writing to disk)."""
        records = self.list_memories(limit=1000)
        lines: list[str] = ["# Sidr Persistent Memory", ""]

        by_cat: dict[str, list[MemoryRecord]] = {}
        for rec in records:
            by_cat.setdefault(rec.category, []).append(rec)

        for cat in MEMORY_CATEGORIES:
            items = by_cat.get(cat, [])
            if not items:
                continue
            lines.append(f"## {cat.capitalize()}")
            for rec in items:
                safe_content = redact_secrets(rec.content, extra_secrets=self.extra_secrets)
                if include_metadata:
                    meta = {
                        "category": rec.category,
                        "project_scope": rec.project_scope,
                        "confidence": round(rec.confidence, 3),
                        "importance": round(rec.importance, 3),
                        "fact_key": rec.fact_key,
                        "created_at": rec.created_at,
                        "updated_at": rec.updated_at,
                        "expires_at": rec.expires_at,
                    }
                    meta_clean = {k: v for k, v in meta.items() if v is not None}
                    meta_json = json.dumps(meta_clean, ensure_ascii=False)
                    lines.append(f"- {safe_content} <!-- sidr: {meta_json} -->")
                else:
                    lines.append(f"- {safe_content}")
            lines.append("")

        text = "\n".join(lines).rstrip() + "\n"
        if path is not None:
            out_path = path.expanduser()
            out_path.parent.mkdir(parents=True, exist_ok=True)
            tmp = out_path.with_suffix(".md.tmp")
            tmp.write_text(text, encoding="utf-8")
            os.replace(tmp, out_path)
        return text

    def import_markdown(
        self,
        markdown_or_path: str | Path,
        *,
        source: str = "import",
        reject_secrets: bool = True,
        default_category: str = "preference",
    ) -> dict[str, int]:
        """Import structured or legacy Markdown entries into SQLite with secret & dedup checks."""
        if isinstance(markdown_or_path, Path):
            raw = markdown_or_path.expanduser().read_text(encoding="utf-8")
        else:
            raw = markdown_or_path

        entries = parse_markdown_entries(
            raw, default_category=default_category, source=source
        )
        counts = {
            "total": len(entries),
            "added": 0,
            "merged": 0,
            "contradictions": 0,
            "rejected_secrets": 0,
        }
        for entry in entries:
            res = self.add_memory(
                entry.content,
                category=entry.category,
                project_scope=entry.project_scope,
                confidence=entry.confidence,
                importance=entry.importance,
                source=source,
                fact_key=entry.fact_key,
                expires_at=entry.expires_at,
                reject_secrets=reject_secrets,
                respect_pause=False,
            )
            if res.action == "added":
                counts["added"] += 1
            elif res.action == "merged":
                counts["merged"] += 1
            elif res.action == "contradiction":
                counts["contradictions"] += 1
            elif res.action == "rejected_secret":
                counts["rejected_secrets"] += 1
        return counts

    def stats(self) -> dict[str, Any]:
        """Return summary statistics for stored memories and schema status."""
        if not self.db_path.is_file():
            return {
                "db_path": str(self.db_path),
                "schema_version": 0,
                "total": 0,
                "contradictions": 0,
                "by_category": {},
                "paused": self.paused,
            }
        now = self._clock()
        with self._connect() as conn:
            self._migrate_legacy_if_needed(conn)
            ver = int(conn.execute("PRAGMA user_version").fetchone()[0])
            total = int(
                conn.execute(
                    "SELECT COUNT(*) FROM memories WHERE expires_at IS NULL OR expires_at > ?",
                    (now,),
                ).fetchone()[0]
            )
            contradictions = int(
                conn.execute(
                    "SELECT COUNT(*) FROM memories WHERE contradicts_id IS NOT NULL "
                    "AND (expires_at IS NULL OR expires_at > ?)",
                    (now,),
                ).fetchone()[0]
            )
            cat_rows = conn.execute(
                "SELECT category, COUNT(*) FROM memories "
                "WHERE expires_at IS NULL OR expires_at > ? GROUP BY category",
                (now,),
            ).fetchall()
        return {
            "db_path": str(self.db_path),
            "schema_version": ver,
            "total": total,
            "contradictions": contradictions,
            "by_category": {str(r[0]): int(r[1]) for r in cat_rows},
            "paused": self.paused,
        }
