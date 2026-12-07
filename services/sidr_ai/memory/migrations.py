"""SQLite schema management, migrations, and legacy Markdown import/export parsers."""

from __future__ import annotations

import json
import re
import sqlite3
import time
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from ..security.redaction import redact_secrets

SCHEMA_VERSION = 1

MEMORY_CATEGORIES: tuple[str, ...] = (
    "preference",
    "profile",
    "project",
    "decision",
    "task",
    "event",
    "workflow",
    "summary",
)

_META_COMMENT_RE = re.compile(r"\s*<!--\s*sidr:\s*(\{.*?\})\s*-->\s*$")
_HEADING_RE = re.compile(r"^\s{0,3}(#{1,6})\s+(.+?)\s*$")
_BULLET_RE = re.compile(r"^\s*(?:[-*+]|\d+\.)\s+(.+?)\s*$")

_HEADING_CATEGORY_MAP: tuple[tuple[tuple[str, ...], str], ...] = (
    (("profile", "user profile", "about user", "identity"), "profile"),
    (("preference", "preferences", "style"), "preference"),
    (("project", "projects", "repo", "repository", "codebase"), "project"),
    (("decision", "decisions", "architecture"), "decision"),
    (("task", "tasks", "todo", "todos", "action item"), "task"),
    (("workflow", "workflows", "process", "runbook"), "workflow"),
    (("summary", "summaries", "recap"), "summary"),
    (("event", "events", "notes", "history"), "event"),
)


@dataclass(slots=True)
class LegacyMarkdownEntry:
    """Parsed entry from legacy USER.md / MEMORY.md or exported Markdown."""

    content: str
    category: str
    project_scope: str | None = None
    confidence: float = 0.8
    importance: float = 0.55
    source: str = "import"
    fact_key: str | None = None
    expires_at: float | None = None
    created_at: float | None = None
    updated_at: float | None = None


def normalize_category(category: str | None, *, default: str = "preference") -> str:
    """Normalize a memory category into one of `MEMORY_CATEGORIES`."""
    raw = (category or "").strip().lower()
    if raw in MEMORY_CATEGORIES:
        return raw
    aliases = {
        "pref": "preference",
        "preferences": "preference",
        "prefs": "preference",
        "user": "profile",
        "bio": "profile",
        "projects": "project",
        "decisions": "decision",
        "tasks": "task",
        "todo": "task",
        "todos": "task",
        "events": "event",
        "note": "event",
        "notes": "event",
        "workflows": "workflow",
        "summaries": "summary",
    }
    if raw in aliases:
        return aliases[raw]
    return default if default in MEMORY_CATEGORIES else "preference"


def supports_fts5(conn: sqlite3.Connection) -> bool:
    """Return True when the SQLite runtime supports FTS5 virtual tables."""
    try:
        rows = conn.execute("PRAGMA compile_options").fetchall()
        opts = {str(r[0]) for r in rows}
        return "ENABLE_FTS5" in opts
    except sqlite3.Error:
        return False


def _create_v1_schema(conn: sqlite3.Connection, *, now: float) -> None:
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS schema_migrations (
            version INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            applied_at REAL NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS memory_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS memories (
            id TEXT PRIMARY KEY,
            content TEXT NOT NULL,
            normalized_content TEXT NOT NULL,
            category TEXT NOT NULL CHECK (
                category IN (
                    'preference', 'profile', 'project', 'decision',
                    'task', 'event', 'workflow', 'summary'
                )
            ),
            project_scope TEXT,
            fact_key TEXT,
            confidence REAL NOT NULL DEFAULT 0.8,
            importance REAL NOT NULL DEFAULT 0.5,
            source TEXT NOT NULL DEFAULT 'manual',
            reinforcements INTEGER NOT NULL DEFAULT 1,
            contradicts_id TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            expires_at REAL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_memories_category ON memories(category)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_memories_project ON memories(project_scope)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_memories_fact_key ON memories(fact_key)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_memories_updated ON memories(updated_at DESC)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_memories_expires ON memories(expires_at)")

    if supports_fts5(conn):
        conn.execute(
            """
            CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
                content,
                category,
                project_scope,
                fact_key,
                content='memories',
                content_rowid='rowid',
                tokenize='porter unicode61'
            )
            """
        )
        conn.execute(
            """
            CREATE TRIGGER IF NOT EXISTS memories_ai AFTER INSERT ON memories BEGIN
                INSERT INTO memories_fts(rowid, content, category, project_scope, fact_key)
                VALUES (
                    new.rowid,
                    new.content,
                    new.category,
                    coalesce(new.project_scope, ''),
                    coalesce(new.fact_key, '')
                );
            END
            """
        )
        conn.execute(
            """
            CREATE TRIGGER IF NOT EXISTS memories_ad AFTER DELETE ON memories BEGIN
                INSERT INTO memories_fts(
                    memories_fts, rowid, content, category, project_scope, fact_key
                )
                VALUES (
                    'delete',
                    old.rowid,
                    old.content,
                    old.category,
                    coalesce(old.project_scope, ''),
                    coalesce(old.fact_key, '')
                );
            END
            """
        )
        conn.execute(
            """
            CREATE TRIGGER IF NOT EXISTS memories_au AFTER UPDATE ON memories BEGIN
                INSERT INTO memories_fts(
                    memories_fts, rowid, content, category, project_scope, fact_key
                )
                VALUES (
                    'delete',
                    old.rowid,
                    old.content,
                    old.category,
                    coalesce(old.project_scope, ''),
                    coalesce(old.fact_key, '')
                );
                INSERT INTO memories_fts(rowid, content, category, project_scope, fact_key)
                VALUES (
                    new.rowid,
                    new.content,
                    new.category,
                    coalesce(new.project_scope, ''),
                    coalesce(new.fact_key, '')
                );
            END
            """
        )

    conn.execute(
        """
        INSERT OR IGNORE INTO schema_migrations (version, name, applied_at)
        VALUES (?, ?, ?)
        """,
        (1, "initial_sqlite_fts5_memory", now),
    )
    conn.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")


def ensure_schema(
    conn: sqlite3.Connection, *, clock: Callable[[], float] | None = None
) -> int:
    """Apply pending SQLite schema migrations idempotently and return active version."""
    now = (clock or time.time)()
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA foreign_keys=ON")
    conn.execute("PRAGMA busy_timeout=5000")

    row = conn.execute("PRAGMA user_version").fetchone()
    version = int(row[0]) if row else 0
    if version < 1:
        with conn:
            _create_v1_schema(conn, now=now)
        version = SCHEMA_VERSION
    return version


def _category_from_heading(heading: str, fallback: str) -> str:
    low = heading.strip().lower()
    for aliases, cat in _HEADING_CATEGORY_MAP:
        if any(alias in low for alias in aliases):
            return cat
    return fallback


def parse_markdown_entries(
    raw_text: str,
    *,
    default_category: str = "preference",
    source: str = "import",
) -> list[LegacyMarkdownEntry]:
    """Parse structured exported Markdown or legacy `USER.md`/`MEMORY.md` bullet lists."""
    entries: list[LegacyMarkdownEntry] = []
    current_category = normalize_category(default_category)
    in_code_block = False

    for raw_line in raw_text.splitlines():
        stripped = raw_line.strip()
        if stripped.startswith("```"):
            in_code_block = not in_code_block
            continue
        if in_code_block or not stripped:
            continue
        if stripped.startswith("<!--"):
            continue

        h_match = _HEADING_RE.match(raw_line)
        if h_match:
            current_category = _category_from_heading(h_match.group(2), current_category)
            continue

        b_match = _BULLET_RE.match(raw_line)
        if b_match:
            item_raw = b_match.group(1).strip()
        elif not stripped.startswith(("#", "---", "===")):
            item_raw = stripped
        else:
            continue

        meta: dict[str, Any] = {}
        m_match = _META_COMMENT_RE.search(item_raw)
        if m_match:
            try:
                parsed = json.loads(m_match.group(1))
                if isinstance(parsed, dict):
                    meta = parsed
            except json.JSONDecodeError:
                meta = {}
            item_raw = item_raw[: m_match.start()].strip()

        cleaned = redact_secrets(item_raw).strip()
        if not cleaned or len(cleaned) < 2:
            continue

        cat = normalize_category(
            str(meta.get("category") or current_category), default=current_category
        )
        scope_val = meta.get("project_scope")
        project_scope = (
            str(scope_val).strip() if isinstance(scope_val, str) and scope_val.strip() else None
        )
        conf_raw = meta.get("confidence", 0.8)
        imp_raw = meta.get("importance", 0.55)
        try:
            confidence = max(0.05, min(1.0, float(conf_raw)))
        except (TypeError, ValueError):
            confidence = 0.8
        try:
            importance = max(0.05, min(1.0, float(imp_raw)))
        except (TypeError, ValueError):
            importance = 0.55
        raw_fkey = meta.get("fact_key")
        fact_key = str(raw_fkey).strip() if isinstance(raw_fkey, str) and raw_fkey else None

        def _opt_float(val: Any) -> float | None:
            if val is None or val == "":
                return None
            try:
                return float(val)
            except (TypeError, ValueError):
                return None

        entries.append(
            LegacyMarkdownEntry(
                content=item_raw,
                category=cat,
                project_scope=project_scope,
                confidence=confidence,
                importance=importance,
                source=source,
                fact_key=fact_key,
                expires_at=_opt_float(meta.get("expires_at")),
                created_at=_opt_float(meta.get("created_at")),
                updated_at=_opt_float(meta.get("updated_at")),
            )
        )
    return entries


def get_meta(conn: sqlite3.Connection, key: str, default: str = "") -> str:
    row = conn.execute("SELECT value FROM memory_meta WHERE key = ?", (key,)).fetchone()
    return str(row[0]) if row else default


def set_meta(conn: sqlite3.Connection, key: str, value: str) -> None:
    with conn:
        conn.execute(
            """
            INSERT INTO memory_meta (key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """,
            (key, value),
        )
