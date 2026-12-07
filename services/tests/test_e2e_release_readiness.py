"""Phase 12 end-to-end release readiness & cross-subsystem integration tests."""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.agent import AgentRequest, SidrAgentRunner
from sidr_ai.automation import AutomationScheduler, RoutineExecutor
from sidr_ai.broker import SafetyBroker
from sidr_ai.cli import main as cli_main
from sidr_ai.documents import DocumentIndexStore
from sidr_ai.memory import MemoryStore
from sidr_ai.observability import collect_runtime_health
from sidr_ai.runtime.task_manager import TaskManager, TaskState

from ai_shell.config import ShellConfig, load_config


def test_config_store_qml_schema_with_profile_and_updates_loads_strictly(
    tmp_path: Path,
) -> None:
    cfg_path = tmp_path / "config.json"
    # Matches keys written by shell/config/ConfigStore.qml and SettingsWindow.qml Profile tab
    qml_payload: dict[str, Any] = {
        "schema_version": 1,
        "ai_enabled": True,
        "profile": {
            "displayName": "Sidr Tester",
            "bio": "Wayland workstation profile",
            "avatarPath": str(tmp_path / "avatar.png"),
        },
        "updates": {
            "auto_check": True,
            "auto_reload": False,
            "sync_config": True,
        },
        "theme": {
            "preset": "nord-slate",
            "reduced_motion": True,
            "potato_mode": False,
        },
        "panel": {
            "height": 42,
            "weather_location": "Udaipur",
            "notification_sound_enabled": False,
            "pinned_apps": ["kitty", "zen"],
        },
        "ai": {
            "provider": "auto",
            "provider_priority": ["ollama", "openai", "offline"],
            "failover_enabled": True,
            "max_retries_per_provider": 1,
        },
        "safety": {
            "local_only": True,
            "max_autonomous_tier": 1,
            "require_confirmation_from_tier": 2,
            "audit_log_enabled": True,
        },
    }
    cfg_path.write_text(json.dumps(qml_payload, indent=2), encoding="utf-8")

    cfg = load_config(cfg_path, fallback_on_error=False)
    assert cfg.ai_enabled is True
    assert cfg.theme.preset == "nord-slate"
    assert cfg.theme.reduced_motion is True
    assert cfg.panel.height == 42
    assert cfg.panel.notification_sound_enabled is False
    assert cfg.profile.displayName == "Sidr Tester"
    assert cfg.profile.bio == "Wayland workstation profile"
    assert cfg.updates.auto_reload is False
    assert cfg.updates.sync_config is True

    roundtrip = ShellConfig.from_dict(cfg.to_dict())
    assert roundtrip.profile.displayName == "Sidr Tester"
    assert roundtrip.updates.auto_check is True
    assert roundtrip.panel.notification_sound_enabled is False


def test_provider_failover_local_only_hmac_approval_and_emergency_stop(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    data_dir = tmp_path / "sidr_data"
    work_dir = tmp_path / "work"
    work_dir.mkdir(parents=True, exist_ok=True)
    secrets = tmp_path / "secrets.env"
    secrets.write_text("OPENAI_API_KEY=sk-test-e2e-secret-key-99999\n", encoding="utf-8")

    class _FakeResp:
        def __init__(self, payload: str) -> None:
            self._payload = payload

        def read(self) -> bytes:
            return self._payload.encode("utf-8")

        def __enter__(self) -> _FakeResp:
            return self

        def __exit__(self, *_a: object) -> None:
            return None

    probe_calls = {"omniroute": 0}

    def fake_urlopen(req: urllib.request.Request, timeout: float = 0) -> _FakeResp:
        del timeout
        url = req.full_url
        if "20128/v1/models" in url:
            probe_calls["omniroute"] += 1
            raise urllib.error.HTTPError(url, 429, "rate limited", {}, None)  # type: ignore[arg-type]
        if "11434/api/tags" in url:
            return _FakeResp(json.dumps({"models": [{"name": "qwen2.5:7b"}]}))
        raise OSError("network offline")

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen)

    cfg = ShellConfig()
    cfg.safety.local_only = True
    cfg.ai.provider_priority = ["openai", "omniroute", "ollama", "offline"]
    cfg.ai.failover_enabled = True

    runner = SidrAgentRunner(
        data_dir=data_dir,
        working_dir=work_dir,
        secrets_path=secrets,
        config=cfg,
    )

    # Cloud provider must remain strictly blocked when local_only=True
    cloud_res = runner.run_turn(AgentRequest(prompt="hi", provider="openai"), emit_stdout=False)
    assert cloud_res["ok"] is False
    assert "local_only" in str(cloud_res.get("error", ""))

    # Local failover chain reaches offline diagnostics cleanly when local models aren't active
    offline_res = runner.run_turn(
        AgentRequest(prompt="system health", provider="offline"), emit_stdout=False
    )
    assert offline_res["ok"] is True
    assert offline_res["provider"] == "offline"

    # Tier 2 write triggers HMAC-signed deferred approval without writing before consent
    broker = runner.broker
    target_file = work_dir / "release-note.txt"
    deferred = broker.execute_tool(
        "write_file",
        {"path": str(target_file), "content": "Phase 12 ready"},
        prompt_context="e2e release write",
    )
    assert deferred["deferred"] is True
    assert not target_file.exists()
    req = deferred["request"]
    assert broker.verify_request_integrity(req) is True

    # Approve once -> executes cleanly and maintains audit integrity
    resolved = broker.resolve_approval(req.request_id, True)
    assert resolved["ok"] is True
    assert resolved["approved"] is True
    assert target_file.read_text(encoding="utf-8") == "Phase 12 ready"
    audit_ok, audit_errs = broker.verify_audit_log()
    assert audit_ok is True, audit_errs

    # EmergencyStopLatch immediately blocks subsequent tool calls until cleared
    broker.trigger_emergency_stop(reason="E2E kill switch check", triggered_by="pytest")
    with pytest.raises(PermissionError):
        broker.execute_tool("system_diagnostics", {})
    broker.clear_emergency_stop(cleared_by="pytest")
    diag_after = broker.execute_tool("system_diagnostics", {})
    assert diag_after["ok"] is True


def test_sqlite_memory_docs_task_recovery_and_routine_policy_recheck(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    data_dir = tmp_path / "sidr_data"
    work_dir = tmp_path / "workspace"
    docs_dir = work_dir / "notes"
    docs_dir.mkdir(parents=True, exist_ok=True)
    doc_file = docs_dir / "architecture.md"
    doc_file.write_text(
        "# Sidr Architecture\nSafetyBroker enforces 4-tier approvals and SQLite WAL persistence.\n",
        encoding="utf-8",
    )

    # 1. Persistent Memory (memory.db) + Secret rejection
    mem_store = MemoryStore(data_dir=data_dir)
    assert mem_store.remember(
        "Use Wayland click-through overlays for non-blocking pointers",
        category="decision",
    )
    assert (
        mem_store.remember(
            "sk-live-secret-token-should-never-persist-12345",
            reject_secrets=True,
        )
        is False
    )
    mem_hits = mem_store.search("Wayland click-through overlays", limit=5)
    assert len(mem_hits) >= 1

    # 2. Document Intelligence FTS5 Index (documents.db)
    doc_store = DocumentIndexStore(data_dir=data_dir)
    idx_res = doc_store.index_path(docs_dir)
    assert idx_res["indexed_count"] == 1
    doc_hits = doc_store.search("SafetyBroker SQLite WAL")
    assert len(doc_hits) >= 1

    # 3. Background Task Recovery (tasks.db) simulating interrupted RUNNING state
    task_mgr = TaskManager(data_dir=data_dir)
    created = task_mgr.create_task(
        "Verify release documentation",
        specialist="coder",
        project_root=str(work_dir),
        steps=[
            {"title": "Inspect notes", "tool_hint": "read_file", "status": "running"},
            {"title": "Summarize findings", "tool_hint": "code_eval", "status": "pending"},
        ],
        status=TaskState.RUNNING,
    )
    recovered = task_mgr.recover_interrupted_tasks()
    assert [t.task_id for t in recovered] == [created.task_id]
    assert recovered[0].status == TaskState.PAUSED

    # 4. Automation Scheduler + execution-time policy recheck (automation.db)
    t0 = 1_796_200_000.0
    sched = AutomationScheduler(data_dir=data_dir, clock=lambda: t0)
    cfg = ShellConfig()
    cfg.safety.local_only = False
    cfg.research.search_provider = "duckduckgo"

    called_network = [False]
    monkeypatch.setattr(
        "sidr_ai.tools.research.search_web",
        lambda *_a, **_kw: called_network.__setitem__(0, True) or {"ok": True, "results": []},
    )

    routine = sched.add_routine(
        "release-research",
        kind="scheduled_research",
        schedule_type="daily",
        schedule_expr="09:00",
        timezone="UTC",
        prompt="wayland overlay benchmarks",
        now=t0,
    )

    # Flip local_only=True BEFORE execution -> executor must recheck at runtime and block web search
    cfg.safety.local_only = True
    events: list[tuple[str, dict[str, Any]]] = []
    executor = RoutineExecutor(
        sched,
        config_loader=lambda: cfg,
        broker_factory=lambda c: SafetyBroker(data_dir=data_dir, working_dir=work_dir, config=c),
        emit_fn=lambda et, **kw: events.append((et, kw)) or {"type": et, **kw},
        send_notifications=False,
    )
    res = executor.execute_routine(routine.routine_id, now=t0 + 60.0)
    assert res.ok is False
    assert res.blocked_by_policy is True
    assert called_network[0] is False
    assert any(et == "automation.failed" for et, _ in events)


def test_visual_payload_screen_annotation_ipc_and_sidr_doctor_health(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    data_dir = tmp_path / "sidr_data"
    cfg_path = tmp_path / "config.json"
    cfg_path.write_text(
        json.dumps(
            {
                "schema_version": 1,
                "ai_enabled": True,
                "profile": {"displayName": "Release QA", "bio": "", "avatarPath": ""},
                "updates": {"auto_check": True, "auto_reload": True, "sync_config": False},
                "panel": {"notification_sound_enabled": True},
            }
        ),
        encoding="utf-8",
    )

    # Initialize all 4 DBs cleanly + create HMAC audit baseline
    mem = MemoryStore(data_dir=data_dir)
    mem.remember("Phase 12 baseline check", category="project")
    docs = DocumentIndexStore(data_dir=data_dir)
    note = tmp_path / "readme.md"
    note.write_text("# Sidr\nDesktop release verification notes.\n", encoding="utf-8")
    docs.index_path(note)
    tasks = TaskManager(data_dir=data_dir)
    tasks.create_task("Sanity check", status=TaskState.COMPLETED)
    sched = AutomationScheduler(data_dir=data_dir)
    sched.add_routine(
        "daily-health",
        kind="morning_briefing",
        schedule_type="daily",
        schedule_expr="08:00",
    )

    dispatched_ipc: list[dict[str, Any]] = []
    monkeypatch.setattr(
        "sidr_ai.cli._dispatch_quickshell_event",
        lambda payload: dispatched_ipc.append(payload) or True,
    )

    # 1. Visual payload emission via sidr visual render --preset diagnostics --emit
    rc_vis = cli_main(
        [
            "visual",
            "--config",
            str(cfg_path),
            "--data-dir",
            str(data_dir),
            "render",
            "--preset",
            "diagnostics",
            "--emit",
        ]
    )
    assert rc_vis == 0
    vis_out = json.loads(capsys.readouterr().out.strip())
    assert vis_out["type"] == "visual.rendered"
    assert vis_out["fallback_markdown"]
    assert any(p.get("type") == "visual.rendered" for p in dispatched_ipc)

    # 2. Live screen annotation IPC payload generation (and secret redaction!)
    rc_ann = cli_main(
        [
            "desktop",
            "annotate",
            "--config",
            str(cfg_path),
            "--data-dir",
            str(data_dir),
            "--x",
            "320",
            "--y",
            "180",
            "--kind",
            "pointer",
            "--label",
            "Inspect token sk-ant-secret-key-should-redact-0001",
            "--ttl-ms",
            "3500",
        ]
    )
    assert rc_ann == 0
    ann_out = json.loads(capsys.readouterr().out.strip())
    assert ann_out["ok"] is True
    assert ann_out["type"] == "screen.annotate"
    assert ann_out["x"] == 320.0
    assert ann_out["y"] == 180.0
    assert "sk-ant-" not in ann_out["label"]
    assert any(p.get("type") == "screen.annotate" for p in dispatched_ipc)

    # Clear annotation explicitly + verify EmergencyStop clears & blocks new annotations
    rc_clr = cli_main(
        [
            "desktop",
            "annotate",
            "--config",
            str(cfg_path),
            "--data-dir",
            str(data_dir),
            "--clear",
        ]
    )
    assert rc_clr == 0
    clr_out = json.loads(capsys.readouterr().out.strip())
    assert clr_out["ok"] is True
    assert clr_out["type"] == "screen.clear"

    broker = SafetyBroker(config=load_config(cfg_path), data_dir=data_dir)
    broker.trigger_emergency_stop(reason="halt overlay test")
    rc_blocked = cli_main(
        [
            "desktop",
            "annotate",
            "--config",
            str(cfg_path),
            "--data-dir",
            str(data_dir),
            "--x",
            "100",
            "--y",
            "100",
            "--label",
            "Should block",
        ]
    )
    assert rc_blocked == 1
    blk_out = json.loads(capsys.readouterr().out.strip())
    assert blk_out["stopped"] is True
    broker.clear_emergency_stop()

    # 3. sidr doctor health check verifies all 4 SQLite DBs, ShellConfig, Security & subsystems
    rc_doc = cli_main(
        ["doctor", "--config", str(cfg_path), "--data-dir", str(data_dir)]
    )
    assert rc_doc == 0
    doc_out = json.loads(capsys.readouterr().out.strip())
    assert doc_out["ok"] is True
    assert doc_out["status"] == "healthy"
    assert doc_out["config"]["valid"] is True
    for db_name in ("memory.db", "tasks.db", "documents.db", "automation.db"):
        assert doc_out["databases"][db_name]["exists"] is True
        assert doc_out["databases"][db_name]["ok"] is True
        assert doc_out["databases"][db_name]["journal_mode"] == "wal"

    direct_health = collect_runtime_health(config_path=cfg_path, data_dir=data_dir)
    assert direct_health["ok"] is True
    assert direct_health["total_db_bytes"] > 0


def test_standalone_tool_registry_import_has_no_circular_import() -> None:
    import subprocess
    import sys

    services_root = Path(__file__).resolve().parents[1]
    res = subprocess.run(
        [
            sys.executable,
            "-c",
            "from sidr_ai.tools.registry import create_default_registry; "
            "r = create_default_registry(); assert len(r.list_tools()) >= 20",
        ],
        cwd=str(services_root),
        capture_output=True,
        text=True,
        check=False,
    )
    assert res.returncode == 0, res.stderr
