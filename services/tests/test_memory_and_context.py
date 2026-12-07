"""Tests for Phase 3 SQLite memory, ranking, guardrails & context assembly."""

from __future__ import annotations

import json
import sqlite3
from pathlib import Path
from typing import Any

from pydantic_ai.messages import ModelMessage, ModelResponse, TextPart
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sidr_ai import cli
from sidr_ai.agent import AgentRequest, SidrAgentRunner
from sidr_ai.memory import (
    MEMORY_CATEGORIES,
    SCHEMA_VERSION,
    MemoryStore,
)
from sidr_ai.runtime.context import (
    ContextAssembler,
    allocate_context_budget,
    compact_conversation_history,
    estimate_tokens,
)
from sidr_ai.skills import SkillLoader


def test_sqlite_schema_and_legacy_markdown_migration_cross_session(tmp_path: Path) -> None:
    (tmp_path / "USER.md").write_text(
        "# Sidr User Profile\n\n- Shell: Sidr Wayland\n- Editor: Neovim\n",
        encoding="utf-8",
    )
    (tmp_path / "MEMORY.md").write_text(
        "# Sidr Persistent Memory\n\n"
        "- We decided to keep SQLite local\n"
        "- Todo: benchmark cold startup time\n",
        encoding="utf-8",
    )

    store1 = MemoryStore(data_dir=tmp_path)
    items1 = store1.list_memories()
    assert len(items1) == 4
    assert store1.db_path.is_file()

    stats = store1.stats()
    assert stats["schema_version"] == SCHEMA_VERSION
    assert stats["total"] == 4
    assert all(m.category in MEMORY_CATEGORIES for m in items1)

    # Second session re-opens DB idempotently without re-importing duplicates
    store2 = MemoryStore(data_dir=tmp_path)
    items2 = store2.list_memories()
    assert len(items2) == 4
    assert {m.id for m in items1} == {m.id for m in items2}

    # Deleting a migrated item must stay deleted across restarts (no resurrection)
    target_id = items2[0].id
    assert store2.delete_memory(target_id) is True
    store3 = MemoryStore(data_dir=tmp_path)
    assert len(store3.list_memories()) == 3


def test_category_and_project_scoped_ranking_with_recency(tmp_path: Path) -> None:
    now = 1_700_000_000.0
    t = now
    store = MemoryStore(data_dir=tmp_path, clock=lambda: t)

    store.add_memory(
        "Use PostgreSQL for database persistence",
        category="decision",
        project_scope="billing-api",
        importance=0.9,
        confidence=0.95,
    )
    # Older global mention of database
    t = now - 45 * 86400.0
    store.add_memory(
        "SQLite is great for lightweight prototypes and database utilities",
        category="preference",
        project_scope=None,
        importance=0.4,
        confidence=0.6,
    )
    # Active matching project should outrank both older/global and unrelated project
    t = now
    store.add_memory(
        "Use SQLite FTS5 with WAL mode for zero-idle-RAM database storage",
        category="decision",
        project_scope="ai-native-shell",
        importance=0.9,
        confidence=0.95,
    )
    # Expired memory must be excluded
    store.add_memory(
        "Temporary debug database flag enabled",
        category="task",
        project_scope="ai-native-shell",
        ttl_seconds=5.0,
    )
    t = now + 10.0

    results = store.search("database storage", project_scope="ai-native-shell", limit=10)
    assert len(results) == 3
    top = results[0].memory
    assert top.project_scope == "ai-native-shell"
    assert "FTS5" in top.content
    assert results[0].breakdown["scope_mult"] > 1.0
    assert all("Temporary debug database flag" not in r.memory.content for r in results)

    # Category filtering returns only matching categories
    decisions_only = store.search("database", categories=["decision"], limit=10)
    assert all(r.memory.category == "decision" for r in decisions_only)


def test_duplicate_merging_and_contradiction_flagging(tmp_path: Path) -> None:
    now = 1_700_000_000.0
    store = MemoryStore(data_dir=tmp_path, clock=lambda: now)

    r1 = store.add_memory(
        "I prefer dark theme in Sidr",
        category="preference",
        confidence=0.75,
        importance=0.6,
    )
    assert r1.ok is True and r1.action == "added"
    assert r1.record is not None

    # Near duplicate should merge & boost confidence/reinforcements without new row
    r_dup = store.add_memory(
        "Prefer dark themes in Sidr",
        category="preference",
        confidence=0.75,
        importance=0.8,
    )
    assert r_dup.ok is True and r_dup.action == "merged"
    assert r_dup.record is not None
    assert r_dup.record.id == r1.record.id
    assert r_dup.record.reinforcements == 2
    assert r_dup.record.confidence > 0.75
    assert r_dup.record.importance == 0.8
    assert len(store.list_memories()) == 1

    # Conflicting claim should keep older record intact and flag contradicts_id + warning
    r_conf = store.add_memory(
        "I prefer light theme in Sidr",
        category="preference",
        confidence=0.9,
        importance=0.8,
    )
    assert r_conf.ok is True and r_conf.action == "contradiction"
    assert r_conf.record is not None
    assert r_conf.contradicts is not None
    assert r_conf.record.contradicts_id == r1.record.id
    assert "conflicts with" in r_conf.warning.lower()
    assert len(store.list_memories()) == 2
    # Original memory was NOT overwritten
    orig = store.get_memory(r1.record.id)
    assert orig is not None and "dark theme" in orig.content


def test_secret_rejection_and_memory_paused_enforcement(tmp_path: Path) -> None:
    # Seed legacy file before paused construction to verify paused does not read or migrate it
    (tmp_path / "MEMORY.md").write_text("- User likes Kitty terminal\n", encoding="utf-8")
    paused_store = MemoryStore(data_dir=tmp_path, paused=True)
    assert paused_store.read_context() == ""
    assert paused_store.search("Kitty") == []
    res_paused = paused_store.add_memory("User prefers Fish shell")
    assert res_paused.ok is False and res_paused.action == "paused"
    assert paused_store.extract_from_turn("I prefer Zsh shell") == []
    assert not paused_store.db_path.exists()

    # Active store with extra literal secret from secrets.env
    active = MemoryStore(
        data_dir=tmp_path, paused=False, extra_secrets=("super-literal-secret-99",)
    )
    for secret_payload in (
        "My OpenAI key is sk-proj-abcdefghijklmnopqrstuvwxyz1234",
        "Token: ghp_1234567890abcdefghijklmnopqr",
        "-----BEGIN OPENSSH PRIVATE KEY-----\nabc123\n-----END OPENSSH PRIVATE KEY-----",
        "Remember super-literal-secret-99 for deploy",
    ):
        rej = active.add_memory(secret_payload, reject_secrets=True)
        assert rej.ok is False
        assert rej.action == "rejected_secret"

    # Trigger schema/legacy migration and confirm none of the rejected secrets touched SQLite
    listed = active.list_memories()
    assert len(listed) == 1
    assert "Kitty" in listed[0].content
    conn = sqlite3.connect(str(active.db_path))
    rows = conn.execute("SELECT content FROM memories").fetchall()
    conn.close()
    joined = "\n".join(str(r[0]) for r in rows)
    assert "sk-proj-" not in joined
    assert "ghp_1234" not in joined
    assert "OPENSSH PRIVATE KEY" not in joined
    assert "super-literal-secret-99" not in joined


def test_markdown_export_and_import_roundtrip(tmp_path: Path) -> None:
    src = MemoryStore(data_dir=tmp_path / "src")
    src.add_memory(
        "Prefer uv and ruff for Python services",
        category="workflow",
        project_scope="ai-native-shell",
        confidence=0.92,
        importance=0.85,
    )
    src.add_memory(
        "System uses Arch/Garuda with Hyprland",
        category="profile",
        confidence=0.95,
        importance=0.9,
    )

    export_file = tmp_path / "export.md"
    md_text = src.export_markdown(path=export_file)
    assert export_file.is_file()
    assert "## Workflow" in md_text
    assert "## Profile" in md_text

    # Add a raw secret into imported Markdown manually and confirm importer rejects secret line
    tampered_md = md_text + "\n- Bearer secret token sk-abcdefghijklmnopqrstuvwxyz123456\n"
    dst = MemoryStore(data_dir=tmp_path / "dst")
    counts = dst.import_markdown(tampered_md)
    assert counts["added"] == 2
    assert counts["rejected_secrets"] == 1

    listed = dst.list_memories()
    assert len(listed) == 2
    wf = next(m for m in listed if m.category == "workflow")
    assert wf.project_scope == "ai-native-shell"
    assert abs(wf.confidence - 0.92) < 0.01
    assert abs(wf.importance - 0.85) < 0.01


def test_token_budgeted_context_assembly_and_structured_compaction(tmp_path: Path) -> None:
    history = [
        {"role": "user", "content": "Architecture decision: we decided to use SQLite FTS5."},
        {"role": "assistant", "content": "Noted. SQLite FTS5 keeps idle RAM at zero."},
        {"role": "user", "content": "TODO: implement Phase 3 context compaction tests."},
        {"role": "assistant", "content": "Adding tests to test_memory_and_context.py."},
        {"role": "user", "content": "Filler message " * 90},
        {"role": "assistant", "content": "Filler reply " * 90},
        {"role": "user", "content": "Latest question about active project?"},
        {"role": "assistant", "content": "Latest answer referencing project settings."},
    ]
    comp = compact_conversation_history(history, max_tokens=240, keep_recent=2)
    assert comp.compacted_count > 0
    assert comp.estimated_tokens <= 240
    assert comp.decisions
    assert comp.active_tasks
    assert "Key decisions:" in comp.summary
    assert "Active tasks:" in comp.summary
    assert comp.messages[0]["role"] == "system"
    assert comp.messages[-1]["content"].startswith("Latest answer")

    # End-to-end ContextAssembler strictly respects small model context_window
    store = MemoryStore(data_dir=tmp_path)
    for i in range(12):
        store.add_memory(
            f"Project sidr preference #{i}: detail " + ("token " * 30),
            category="project",
            project_scope="sidr",
            importance=0.8,
        )
    skills = SkillLoader(search_dirs=[tmp_path / "no-skills"])
    assembler = ContextAssembler(memory=store, skills=skills)

    budget = allocate_context_budget(2048)
    assembled = assembler.assemble(
        prompt="How should sidr project memory handle context windows?",
        context_window=2048,
        desktop_context={"project_scope": "sidr", "active_window": "kitty"},
        history=history,
    )
    assert assembled.project_scope == "sidr"
    assert assembled.compaction_applied is True
    assert assembled.budget_report["total_input_tokens"] <= budget.input_budget
    assert (
        estimate_tokens(assembled.system_prompt) + estimate_tokens(assembled.user_prompt)
        <= budget.input_budget + 5
    )


def test_agent_memory_updated_events_and_cli_memory_commands(
    tmp_path: Path, capsys: Any
) -> None:
    captured_prompts: list[str] = []

    def model_fn(_messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        if info.instructions:
            captured_prompts.append(info.instructions)
        return ModelResponse(parts=[TextPart("Understood, keeping answers concise.")])

    fn_model = FunctionModel(model_fn)
    runner = SidrAgentRunner(data_dir=tmp_path, secrets_path=tmp_path / "missing.env")

    # Turn 1: explicit remember + automatic extraction + memory_updated event
    res1 = runner.run_turn(
        AgentRequest(
            prompt="remember: I prefer concise bullet responses",
            context={"project_scope": "sidr"},
        ),
        emit_stdout=True,
    )
    assert res1["ok"] is True
    lines1 = [
        json.loads(line)
        for line in capsys.readouterr().out.splitlines()
        if line.strip().startswith("{")
    ]
    assert any(
        ev.get("type") == "memory_updated" and ev.get("action") == "added" for ev in lines1
    )

    # Turn 2: injected model sees persisted memory in system prompt and extracts preference
    res2 = runner.run_turn(
        AgentRequest(
            prompt="I always use Wayland compositors on Linux",
            context={"project_scope": "sidr"},
            model_override=fn_model,
        ),
        emit_stdout=True,
    )
    assert res2["ok"] is True
    lines2 = [
        json.loads(line)
        for line in capsys.readouterr().out.splitlines()
        if line.strip().startswith("{")
    ]
    assert any(
        ev.get("type") == "memory_updated" and "Wayland" in ev.get("content", "")
        for ev in lines2
    )
    assert captured_prompts
    assert "concise bullet responses" in captured_prompts[0]

    # CLI subcommands: list, add (including secret block), search, export, import, delete
    dd = str(tmp_path)
    assert cli.main(["memory", "--data-dir", dd, "list"]) == 0
    list_out = json.loads(capsys.readouterr().out)
    assert list_out["ok"] is True
    assert len(list_out["memories"]) >= 2

    # CLI rejects secrets cleanly
    assert (
        cli.main(
            ["memory", "--data-dir", dd, "add", "Secret ghp_1234567890abcdefghijklmnopqr"]
        )
        == 1
    )
    rej_out = json.loads(capsys.readouterr().out)
    assert rej_out["action"] == "rejected_secret"

    assert (
        cli.main(
            [
                "memory",
                "--data-dir",
                dd,
                "add",
                "Project sidr uses Python 3.14",
                "--category",
                "project",
                "--project",
                "sidr",
            ]
        )
        == 0
    )
    added_out = json.loads(capsys.readouterr().out)
    assert added_out["ok"] is True
    mem_id = added_out["record"]["id"]

    assert cli.main(["memory", "--data-dir", dd, "search", "Python 3.14"]) == 0
    search_out = json.loads(capsys.readouterr().out)
    assert any("Python 3.14" in r["content"] for r in search_out["results"])

    exp_file = tmp_path / "cli-export.md"
    assert cli.main(["memory", "--data-dir", dd, "export", "--output", str(exp_file)]) == 0
    assert exp_file.is_file()
    capsys.readouterr()

    assert cli.main(["memory", "--data-dir", dd, "delete", mem_id]) == 0
    del_out = json.loads(capsys.readouterr().out)
    assert del_out["ok"] is True
    assert cli.main(["memory", "--data-dir", dd, "import", "--input", str(exp_file)]) == 0
    imp_out = json.loads(capsys.readouterr().out)
    assert imp_out["ok"] is True
