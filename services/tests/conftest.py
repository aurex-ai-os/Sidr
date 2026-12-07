"""Shared pytest fixtures isolating tests from live desktop Quickshell IPC and user state."""

from __future__ import annotations

from pathlib import Path

import pytest


@pytest.fixture(autouse=True)
def _isolate_live_desktop_ipc(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Prevent tests from dispatching approval cards or state writes to the live desktop."""
    import sidr_ai.cli as cli
    import sidr_ai.exe_heal as exe_heal

    monkeypatch.setattr(cli, "_dispatch_quickshell_event", lambda _payload: False)
    monkeypatch.setattr(cli, "AGENT_STATE_PATH", tmp_path / "agent-state.json")
    monkeypatch.setattr(exe_heal, "AGENT_STATE_PATH", tmp_path / "agent-state.json")
