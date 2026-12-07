# Sidr Memory & Context Intelligence (Phase 3)

> Zero-idle-RAM persistent SQLite memory, FTS5 + TF-IDF hybrid retrieval, secret guardrails, contradiction detection, and token-budgeted context assembly.

## 1. Architecture Overview (`services/sidr_ai/memory/` & `services/sidr_ai/runtime/`)

```text
User Turn / CLI / Settings UI
        │
        ▼
  MemoryStore (SQLite WAL + FTS5 @ ~/.local/share/sidr/memory.db)
   ├─ migrations.py   Schema v1 + automatic first-run USER.md / MEMORY.md migration
   ├─ extraction.py   Secret detection, category & fact-key extraction, dedup & conflict check
   ├─ ranking.py      BM25 + TF-IDF cosine + token overlap + recency decay + project scope boost
   └─ retrieval.py    SQLite FTS5 MATCH + baseline pool hybrid ranking
        │
        ▼
  ContextAssembler (services/sidr_ai/runtime/context.py)
   ├─ Uses ModelCapabilities.context_window (with response reserve)
   ├─ Budgets Base Prompt + Active Skills + Scoped Memories + Decisions/Tasks Compaction
   └─ Re-compacts automatically on cross-provider failover to smaller-window models
```

## 2. SQLite Schema & Categories

- **Database file**: `~/.local/share/sidr/memory.db` (`PRAGMA journal_mode=WAL`, `PRAGMA user_version=1`).
- **Schema categories**: `preference`, `profile`, `project`, `decision`, `task`, `event`, `workflow`, `summary`.
- **Metadata fields**: `id`, `content`, `category`, `project_scope`, `fact_key`, `confidence`, `importance`, `source`, `reinforcements`, `contradicts_id`, `created_at`, `updated_at`, `expires_at`.
- **Full-text search**: `memories_fts` (`USING fts5(..., tokenize='porter unicode61')`) synchronized atomically via SQLite `AFTER INSERT`/`DELETE`/`UPDATE` triggers.
- **First-run legacy migration**: On first unpaused access, existing bullet entries in `~/.local/share/sidr/USER.md` and `~/.local/share/sidr/MEMORY.md` are scrubbed and imported once (`memory_meta['legacy_markdown_migrated'] = '1'`), preventing resurrection after deletion.

## 3. Security, Privacy & Contradiction Guardrails

- **Privacy Pause (`ai.memory_paused` / `--memory-paused`)**: When paused, `MemoryStore.read_context()`, `search()`, `add_memory()`, `remember()`, `extract_from_turn()`, and automatic legacy migration are completely suppressed.
- **Secret Blocking (`contains_secret` + `redact_secrets`)**: Candidate memories pass through `sidr_ai.security.redaction`. Unredacted API keys, GitHub/GitLab/HF/Slack tokens, JWTs, bearer credentials, private keys, credential phrases, and loaded `secrets.env` values are blocked (`action="rejected_secret"`) by `add_memory()`, turn extraction, Markdown import, and `sidr memory add`.
- **Near-Duplicate Merging**: Semantically overlapping non-conflicting memories boost `confidence` and increment `reinforcements` on the existing record rather than duplicating rows.
- **Contradiction Flagging**: Mutually exclusive claims on the same topic/polarity (e.g., `dark theme` vs `light theme`) preserve both entries, link `contradicts_id`, return an explicit warning, and emit `memory_updated` (`action="contradiction"`).

## 4. Token-Budgeted Context Assembly & Compaction

- `ContextAssembler` computes explicit `system_budget`, `memory_budget`, and `history_budget` from the target model's `ModelCapabilities.context_window`.
- `compact_conversation_history()` summarizes older turns into **Key decisions**, **Active tasks**, and **Recent compacted turns** while strictly enforcing the history token budget.

## 5. CLI & Settings Hub Controls

- **CLI**: `sidr memory list|add|search|delete|export|import`
- **Settings Hub (`SettingsWindow.qml`)**: Search, add by category, delete single or all entries, export/import Markdown, and inspect conflict flags alongside `Pause AI Persistent Memory`.
- **Dock Pill (`AiDockPill.qml`)**: Handles `memory_updated` JSONL events during turns (logging memory saves and surfacing conflict/secret warnings as toasts).
