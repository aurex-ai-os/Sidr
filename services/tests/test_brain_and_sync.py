"""Tests for PostTurnBrain, <live-state> sig dedup, AES-256-GCM sync & doctor --bundle."""

from __future__ import annotations

import json
import tarfile
from pathlib import Path

import pytest
from cryptography.exceptions import InvalidTag
from sidr_ai import cli as sidr_cli
from sidr_ai.memory import (
    MemoryStore,
    PostTurnBrain,
    decrypt_sync_blob,
    encrypt_sync_blob,
    export_encrypted_sync,
    import_encrypted_sync,
)
from sidr_ai.observability import create_diagnostic_bundle
from sidr_ai.runtime.context import ContextAssembler
from sidr_ai.skills import SkillLoader


def test_post_turn_brain_and_live_state_dedup(tmp_path: Path) -> None:
    store = MemoryStore(data_dir=tmp_path)
    brain = PostTurnBrain(memory_store=store, data_dir=tmp_path)
    secret = "sk-proj-secret1234567890abcdef"

    dist = brain.distill_turn(
        prompt=f"I prefer dark themes and concise answers. Always use {secret}",
        reply_text="Root cause was a missing WAL checkpoint handler.",
        active_app="Alacritty",
        recent_tools=["read_file", "grep"],
    )
    assert dist.skipped_secrets >= 1
    assert len(dist.stored_memories) >= 1
    assert dist.live_state_sig

    mems = store.list_memories()
    assert all(secret not in m.content for m in mems)

    assembler = ContextAssembler(memory=store, skills=SkillLoader([]), working_dir=tmp_path)
    c1 = assembler.assemble(prompt="hello")
    assert "<live-state " in c1.user_prompt
    # Second turn with identical live-state sig omits duplicate XML tag
    c2 = assembler.assemble(prompt="hello again")
    assert "<live-state " not in c2.user_prompt

    # Updating state changes signature -> reinjected once
    brain.distill_turn(prompt="Next task", reply_text="Done.", active_app="ZenBrowser")
    c3 = assembler.assemble(prompt="now?")
    assert "<live-state " in c3.user_prompt and "ZenBrowser" in c3.user_prompt


def test_encrypted_sync_export_import_and_tamper_detection(tmp_path: Path) -> None:
    src_dir = tmp_path / "src_data"
    dst_dir = tmp_path / "dst_data"
    sync_dir = tmp_path / "sync"

    src_mem = MemoryStore(data_dir=src_dir)
    src_mem.remember("User uses Hyprland on Arch Linux.", category="fact")
    src_mem.remember("Always run ruff before committing.", category="preference")

    enc_bytes = encrypt_sync_blob(b"hello-sidr", "correct horse")
    assert decrypt_sync_blob(enc_bytes, "correct horse") == b"hello-sidr"
    with pytest.raises(InvalidTag):
        decrypt_sync_blob(enc_bytes, "wrong password")

    exp = export_encrypted_sync(
        sync_dir=sync_dir, passphrase="my-sync-passphrase", data_dir=src_dir
    )
    assert exp["ok"] is True and exp["exported_memories"] == 2
    enc_file = Path(exp["path"])
    assert (enc_file.stat().st_mode & 0o777) == 0o600

    imp = import_encrypted_sync(
        sync_file=enc_file, passphrase="my-sync-passphrase", data_dir=dst_dir
    )
    assert imp["ok"] is True and imp["imported_memories"] == 2
    # Idempotent second import adds 0 duplicates
    imp2 = import_encrypted_sync(
        sync_file=enc_file, passphrase="my-sync-passphrase", data_dir=dst_dir
    )
    assert imp2["imported_memories"] == 0


def test_diagnostic_bundle_redacts_secrets_and_cli_works(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    secret_tok = "sk-proj-secret1234567890abcdef"
    data_dir = tmp_path / "data"
    data_dir.mkdir()
    (data_dir / "audit.jsonl").write_text(
        json.dumps({"kind": "turn", "note": f"leaked {secret_tok}"}) + "\n",
        encoding="utf-8",
    )
    cfg_file = tmp_path / "config.json"
    cfg_file.write_text(
        json.dumps({"ai": {"provider": "auto"}, "comment": secret_tok}),
        encoding="utf-8",
    )
    out_tgz = tmp_path / "bundle.tar.gz"

    packed = create_diagnostic_bundle(out_tgz, config_path=cfg_file, data_dir=data_dir)
    assert packed.is_file()
    with tarfile.open(packed, "r:gz") as tf:
        names = tf.getnames()
        assert {"doctor.json", "config.json", "audit-tail.jsonl"}.issubset(set(names))
        for nm in names:
            member = tf.extractfile(nm)
            assert member is not None
            body = member.read().decode("utf-8")
            assert secret_tok not in body

    out_cli = tmp_path / "cli_bundle.tar.gz"
    rc = sidr_cli.main(
        [
            "doctor",
            "--config",
            str(cfg_file),
            "--data-dir",
            str(data_dir),
            "--bundle",
            str(out_cli),
        ]
    )
    assert rc == 0
    res = json.loads(capsys.readouterr().out.strip())
    assert res["ok"] is True and out_cli.is_file()
