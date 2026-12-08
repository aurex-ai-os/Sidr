"""Tests for scripts/sidr-updater.py GitHub updater backend."""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
from pathlib import Path
from types import ModuleType

import pytest

SCRIPT_PATH = Path(__file__).resolve().parents[2] / "scripts" / "sidr-updater.py"


def _load_updater() -> ModuleType:
    spec = importlib.util.spec_from_file_location("sidr_updater", SCRIPT_PATH)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    sys.modules["sidr_updater"] = mod
    spec.loader.exec_module(mod)
    return mod


def _git(cwd: Path, *args: str) -> str:
    res = subprocess.run(
        ["git", "-C", str(cwd), *args],
        check=True,
        capture_output=True,
        text=True,
    )
    return res.stdout.strip()


def _init_repo_pair(tmp_path: Path) -> tuple[Path, Path, Path]:
    bare = tmp_path / "origin.git"
    bare.mkdir()
    _git(bare, "init", "--bare", "-b", "main")

    seed = tmp_path / "seed"
    subprocess.run(
        ["git", "clone", str(bare), str(seed)], check=True, capture_output=True, text=True
    )
    _git(seed, "config", "user.email", "test@sidr.local")
    _git(seed, "config", "user.name", "Sidr Test")
    (seed / "README.md").write_text("v1\n", encoding="utf-8")
    _git(seed, "add", "README.md")
    _git(seed, "commit", "-m", "initial commit")
    _git(seed, "push", "-u", "origin", "main")

    clone = tmp_path / "local"
    subprocess.run(
        ["git", "clone", str(bare), str(clone)], check=True, capture_output=True, text=True
    )
    _git(clone, "config", "user.email", "test@sidr.local")
    _git(clone, "config", "user.name", "Sidr Test")
    return bare, seed, clone


def test_parse_github_slug() -> None:
    mod = _load_updater()
    assert mod.parse_github_slug("https://github.com/aurex-ai-os/Sidr.git") == "aurex-ai-os/Sidr"
    assert mod.parse_github_slug("git@github.com:aurex-ai-os/Sidr.git") == "aurex-ai-os/Sidr"
    assert mod.parse_github_slug("https://github.com/aurex-ai-os/Sidr") == "aurex-ai-os/Sidr"
    assert mod.parse_github_slug("https://example.com/other/repo.git") == ""


def test_updater_check_install_and_rollback(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    mod = _load_updater()
    _bare, seed, clone = _init_repo_pair(tmp_path)

    cache_dir = tmp_path / "cache"
    monkeypatch.setattr(mod, "REPO_ROOT", clone)
    monkeypatch.setattr(mod, "CACHE_DIR", cache_dir)
    monkeypatch.setattr(mod, "STATE_PATH", cache_dir / "update-state.json")

    # Initially up to date
    initial = mod.build_status_payload(fetch_remote=True)
    assert initial["ok"] is True
    assert initial["updateAvailable"] is False
    assert initial["behindCount"] == 0

    # Push a new commit + tag from seed repo
    (seed / "README.md").write_text("v2\n", encoding="utf-8")
    _git(seed, "add", "README.md")
    _git(seed, "commit", "-m", "feat: add awesome v2 update")
    _git(seed, "tag", "v0.2.0")
    _git(seed, "push", "origin", "main", "--tags")

    checked = mod.build_status_payload(fetch_remote=True)
    assert checked["ok"] is True
    assert checked["updateAvailable"] is True
    assert checked["behindCount"] == 1
    assert checked["commits"][0]["subject"] == "feat: add awesome v2 update"
    assert checked["isNewUnnotifiedUpdate"] is True
    assert checked["updateKey"] != ""
    assert checked["recommendedTarget"] == "origin/main"

    # Marking the update key notified suppresses duplicate alerts until a newer update arrives
    rc_mark = mod.main(["mark-notified", "--key", checked["updateKey"]])
    assert rc_mark == 0
    rechecked = mod.build_status_payload(fetch_remote=False)
    assert rechecked["isNewUnnotifiedUpdate"] is False
    assert rechecked["lastNotifiedKey"] == checked["updateKey"]

    # Dirty tree refuses without auto-stash
    (clone / "local-note.txt").write_text("unsaved edit", encoding="utf-8")
    refused = mod.install_update("origin/main", stash_dirty=False, sync_config=False)
    assert refused["ok"] is False
    assert refused.get("needsStash") is True

    # Auto-stash allows update cleanly
    installed = mod.install_update("origin/main", stash_dirty=True, sync_config=False)
    assert installed["ok"] is True
    assert installed["updated"] is True
    assert (clone / "README.md").read_text(encoding="utf-8") == "v2\n"
    assert installed["status"]["updateAvailable"] is False
    assert installed["status"]["lastUpdatePreviousSha"] == initial["localSha"]

    # Rollback restores v1 commit
    rolled_back = mod.rollback_update(stash_dirty=False)
    assert rolled_back["ok"] is True
    assert (clone / "README.md").read_text(encoding="utf-8") == "v1\n"


def test_updater_cli_status_json(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    mod = _load_updater()
    _bare, _seed, clone = _init_repo_pair(tmp_path)
    monkeypatch.setattr(mod, "REPO_ROOT", clone)
    monkeypatch.setattr(mod, "CACHE_DIR", tmp_path / "cache")
    monkeypatch.setattr(mod, "STATE_PATH", tmp_path / "cache" / "update-state.json")

    rc = mod.main(["status"])
    assert rc == 0
    out = json.loads(capsys.readouterr().out)
    assert out["isGitRepo"] is True
    assert out["branch"] == "main"
