"""Phase 6 tests: Background agents, TaskManager SQLite persistence, recovery & scope isolation."""

from __future__ import annotations

import asyncio
import contextlib
import json
import os
import sqlite3
import time
from pathlib import Path
from typing import Any

import pytest
from sidr_ai import cli
from sidr_ai.agent import SidrAgentRunner
from sidr_ai.agents import (
    BackgroundAgentManager,
    CoderAgent,
    OrganizerAgent,
    ResearcherAgent,
    ScopedAgentBroker,
)
from sidr_ai.runtime import StepStatus, TaskManager, TaskState
from sidr_ai.security.audit import EmergencyStopError
from sidr_ai.security.broker import SafetyBroker

from ai_shell.config import ActionTier, AgentsConfig, ConfigValidationError, ShellConfig


def _make_config(
    *,
    max_concurrent: int = 2,
    max_steps: int = 12,
    require_plan_approval: bool = True,
    allowed_roots: list[str] | None = None,
) -> ShellConfig:
    cfg = ShellConfig()
    cfg.agents = AgentsConfig(
        enabled=True,
        max_concurrent=max_concurrent,
        max_steps_per_task=max_steps,
        require_plan_approval=require_plan_approval,
        allowed_project_roots=allowed_roots or [],
    )
    cfg.validate()
    return cfg


def test_multistep_plan_creation_approval_gate_and_execution(tmp_path: Path) -> None:
    """TaskPlanner decomposes multi-step goals, enforces approval gate, and streams events."""
    project_dir = tmp_path / "repo"
    project_dir.mkdir()
    src_file = project_dir / "notes.txt"
    src_file.write_text("alpha baseline\n", encoding="utf-8")

    data_dir = tmp_path / "sidr_data"
    cfg = _make_config(require_plan_approval=True, allowed_roots=[str(project_dir)])
    broker = SafetyBroker(
        data_dir=data_dir, config=cfg, working_dir=project_dir, sandbox_mode="process"
    )
    tm = TaskManager(data_dir=data_dir)
    events: list[dict[str, Any]] = []
    mgr = BackgroundAgentManager(
        broker=broker,
        task_manager=tm,
        config=cfg,
        emit_fn=lambda et, **kw: events.append({"type": et, **kw}) or {"type": et, **kw},
    )

    explicit_steps = [
        {
            "title": "Read baseline notes",
            "specialist": "researcher",
            "tool_hint": "read_file",
            "args": {"path": str(src_file)},
            "destructive": False,
        },
        {
            "title": "Update baseline notes",
            "specialist": "coder",
            "tool_hint": "edit_file",
            "args": {
                "path": str(src_file),
                "target": "alpha baseline",
                "replacement": "beta updated",
            },
            "destructive": True,
            "risk_tier": int(ActionTier.IMPACTFUL),
        },
        {
            "title": "Verify updated notes",
            "specialist": "researcher",
            "tool_hint": "read_file",
            "args": {"path": str(src_file)},
            "destructive": False,
        },
    ]

    task, plan = mgr.plan_task(
        "Read notes then update notes then verify",
        project_root=str(project_dir),
        explicit_steps=explicit_steps,
    )
    assert len(plan.steps) == 3
    assert task.status == TaskState.AWAITING_PLAN_APPROVAL.value
    assert task.requires_plan_approval is True
    assert any(e["type"] == "agent.plan.created" and e["requires_approval"] for e in events)

    # Attempting execution before approval stays gated and does NOT mutate the file
    gated = asyncio.run(mgr.execute_task(task.task_id))
    assert gated.status == TaskState.AWAITING_PLAN_APPROVAL.value
    assert src_file.read_text(encoding="utf-8") == "alpha baseline\n"

    tm.approve_plan(task.task_id)
    done = asyncio.run(mgr.execute_task(task.task_id))
    assert done.status == TaskState.COMPLETED.value
    assert done.completed_steps_count == 3
    assert "beta updated" in src_file.read_text(encoding="utf-8")
    ev_types = [e["type"] for e in events]
    assert "agent.progress" in ev_types
    assert "agent.completed" in ev_types


def test_sqlite_wal_persistence_and_service_restart_recovery(tmp_path: Path) -> None:
    """WAL SQLite tasks survive simulated crash and recover cleanly without repeating done steps."""
    data_dir = tmp_path / "sidr_data"
    proj = tmp_path / "workspace"
    proj.mkdir()
    target = proj / "checkpoint.txt"
    target.write_text("v1\n", encoding="utf-8")

    tm1 = TaskManager(data_dir=data_dir)
    with sqlite3.connect(str(tm1.db_path)) as conn:
        mode = conn.execute("PRAGMA journal_mode").fetchone()
        assert mode is not None and str(mode[0]).lower() == "wal"

    task = tm1.create_task(
        "Step 0 write then Step 1 inspect",
        project_root=str(proj),
        plan_approved=True,
        steps=[
            {
                "step_index": 0,
                "title": "Completed destructive step",
                "specialist": "coder",
                "tool_hint": "read_file",
                "args": {"path": str(target)},
                "destructive": True,
                "risk_tier": int(ActionTier.IMPACTFUL),
            },
            {
                "step_index": 1,
                "title": "In-flight step interrupted",
                "specialist": "researcher",
                "tool_hint": "system_diagnostics",
                "args": {},
                "destructive": False,
                "risk_tier": int(ActionTier.READ_ONLY),
            },
        ],
    )
    tm1.start_step(task.task_id, 0)
    tm1.complete_step(task.task_id, 0, "done step 0")
    tm1.start_step(task.task_id, 1)  # Leave step 1 RUNNING + task RUNNING (crash simulation)

    # Fresh TaskManager simulating service restart
    tm2 = TaskManager(data_dir=data_dir)
    recovered = tm2.recover_interrupted_tasks()
    assert len(recovered) == 1
    rec = recovered[0]
    assert rec.task_id == task.task_id
    assert rec.status == TaskState.PAUSED.value
    assert rec.current_step_index == 1
    assert rec.steps[0].status == StepStatus.COMPLETED.value
    assert rec.steps[1].status == StepStatus.PENDING.value
    assert rec.steps[0].attempts == 1

    # Resume with manager -> step 0 MUST NOT re-run; only step 1 runs
    cfg = _make_config(require_plan_approval=False)
    broker = SafetyBroker(data_dir=data_dir, config=cfg, working_dir=proj)
    mgr = BackgroundAgentManager(broker=broker, task_manager=tm2, config=cfg)
    completed = asyncio.run(mgr.execute_task(task.task_id))
    assert completed.status == TaskState.COMPLETED.value
    assert completed.steps[0].attempts == 1
    assert completed.steps[1].attempts == 2


def test_retry_failed_step_skips_already_completed_destructive_steps(tmp_path: Path) -> None:
    """retry_failed_step() retries only the failed step without repeating completed steps."""
    data_dir = tmp_path / "sidr_data"
    proj = tmp_path / "proj"
    proj.mkdir()
    marker = proj / "destructive.txt"
    marker.write_text("initial", encoding="utf-8")

    cfg = _make_config(require_plan_approval=False, allowed_roots=[str(proj)])
    broker = SafetyBroker(data_dir=data_dir, config=cfg, working_dir=proj, sandbox_mode="process")
    tm = TaskManager(data_dir=data_dir)
    mgr = BackgroundAgentManager(broker=broker, task_manager=tm, config=cfg)

    missing_file = proj / "does_not_exist_yet.txt"
    task, _ = mgr.plan_task(
        "Destructive write then read optional file",
        project_root=str(proj),
        auto_approve_plan=True,
        explicit_steps=[
            {
                "title": "Write marker file once",
                "specialist": "coder",
                "tool_hint": "write_file",
                "args": {"path": str(marker), "content": "written-once"},
                "destructive": True,
                "risk_tier": int(ActionTier.REVERSIBLE),
            },
            {
                "title": "Read file expected later",
                "specialist": "researcher",
                "tool_hint": "read_file",
                "args": {"path": str(missing_file)},
                "destructive": False,
            },
        ],
    )

    first_run = asyncio.run(mgr.execute_task(task.task_id))
    assert first_run.status == TaskState.FAILED.value
    assert first_run.steps[0].status == StepStatus.COMPLETED.value
    assert first_run.steps[0].attempts == 1
    assert first_run.steps[1].status == StepStatus.FAILED.value
    assert marker.read_text(encoding="utf-8") == "written-once"

    # Mutate marker externally to prove step 0 is NOT re-executed on retry
    marker.write_text("sentinel-do-not-overwrite", encoding="utf-8")
    missing_file.write_text("now available!", encoding="utf-8")

    with pytest.raises(ValueError, match="already COMPLETED"):
        tm.retry_failed_step(task.task_id, step_index=0)

    retried = tm.retry_failed_step(task.task_id)
    assert retried.status == TaskState.RETRYING.value
    assert retried.steps[0].status == StepStatus.COMPLETED.value
    assert retried.steps[1].status == StepStatus.PENDING.value

    second_run = asyncio.run(mgr.execute_task(task.task_id))
    assert second_run.status == TaskState.COMPLETED.value
    assert second_run.steps[0].attempts == 1
    assert second_run.steps[1].attempts == 2
    assert marker.read_text(encoding="utf-8") == "sentinel-do-not-overwrite"
    assert "now available!" in second_run.steps[1].result


def test_concurrency_limit_enforced_under_async_fanout(tmp_path: Path) -> None:
    """BackgroundAgentManager strictly respects AgentsConfig.max_concurrent."""
    data_dir = tmp_path / "sidr_data"
    cfg = _make_config(max_concurrent=2, require_plan_approval=False)
    broker = SafetyBroker(data_dir=data_dir, config=cfg, working_dir=tmp_path)
    tm = TaskManager(data_dir=data_dir)
    mgr = BackgroundAgentManager(broker=broker, task_manager=tm, config=cfg)

    task_ids: list[str] = []
    for i in range(5):
        t, _ = mgr.plan_task(
            f"Slow diagnostic batch {i}",
            explicit_steps=[
                {
                    "title": f"Async check {i}",
                    "specialist": "researcher",
                    "tool_hint": "system_diagnostics",
                    "args": {},
                }
            ],
        )
        task_ids.append(t.task_id)

    observed_concurrent = 0
    max_observed = 0
    orig_exec = ResearcherAgent.execute_step

    async def slow_step(self: ResearcherAgent, *args: Any, **kwargs: Any) -> Any:
        nonlocal observed_concurrent, max_observed
        observed_concurrent += 1
        max_observed = max(max_observed, observed_concurrent)
        try:
            await asyncio.sleep(0.05)
            return await orig_exec(self, *args, **kwargs)
        finally:
            observed_concurrent -= 1

    ResearcherAgent.execute_step = slow_step  # type: ignore[method-assign]
    try:
        results = asyncio.run(mgr.run_many(task_ids))
    finally:
        ResearcherAgent.execute_step = orig_exec  # type: ignore[method-assign]

    assert all(r.status == TaskState.COMPLETED.value for r in results)
    assert max_observed == 2
    assert mgr.peak_concurrent <= 2


def test_specialist_privilege_scope_and_minimal_context_isolation(tmp_path: Path) -> None:
    """Specialists cannot escalate privileges, escape project_root, or dump user memory."""
    allowed_root = tmp_path / "allowed_repo"
    outside_dir = tmp_path / "outside_secrets"
    allowed_root.mkdir()
    outside_dir.mkdir()
    outside_file = outside_dir / "private.txt"
    outside_file.write_text("top-secret-outside\n", encoding="utf-8")
    escape_link = allowed_root / "link_out.txt"
    escape_link.symlink_to(outside_file)

    data_dir = tmp_path / "sidr_data"
    cfg = _make_config(
        require_plan_approval=False,
        allowed_roots=[str(allowed_root)],
    )
    runner = SidrAgentRunner(
        data_dir=data_dir,
        config=cfg,
        working_dir=allowed_root,
        sandbox_mode="process",
    )
    # Seed unrelated memory to verify minimal specialist prompt excludes user memory dumps
    runner.memory.add_memory(
        "User prefers secret mango tea at 4pm", source="test", respect_pause=False
    )

    # 1. Researcher cannot execute write_file or run_shell
    r_task = runner.task_manager.create_task(
        "Researcher write attempt",
        project_root=str(allowed_root),
        plan_approved=True,
        steps=[
            {
                "step_index": 0,
                "title": "Attempt unauthorized write",
                "specialist": "researcher",
                "tool_hint": "write_file",
                "args": {"path": str(allowed_root / "x.txt"), "content": "hijack"},
            }
        ],
    )
    r_res = asyncio.run(runner.agent_manager.execute_task(r_task.task_id))
    assert r_res.status == TaskState.FAILED.value
    assert "cannot use tool 'write_file'" in r_res.error
    assert not (allowed_root / "x.txt").exists()

    # Check minimal context does not include unrelated user memory
    r_agent = ResearcherAgent()
    sys_p, user_p = r_agent.build_minimal_prompt(r_task, r_task.steps[0], [])
    assert "mango tea" not in sys_p + user_p
    assert "Do not request or rely on unrelated user memory" in sys_p

    # 2. Coder cannot escape project_root via symlink or ../ or outside allowed_project_roots
    coder_broker = ScopedAgentBroker(
        runner.broker,
        profile=CoderAgent.profile,
        task_id="t-scope",
        project_root=str(allowed_root),
        allowed_project_roots=(str(allowed_root),),
    )
    sym_res = coder_broker.execute_tool("read_file", {"path": str(escape_link)}, preapproved=True)
    assert sym_res["ok"] is False and sym_res.get("blocked") is True
    assert "escapes scoped project_root" in sym_res["output"]

    dot_res = coder_broker.execute_tool(
        "write_file",
        {"path": "../outside_secrets/pwn.txt", "content": "nope"},
        preapproved=True,
    )
    assert dot_res["ok"] is False and dot_res.get("blocked") is True
    assert not (outside_dir / "pwn.txt").exists()

    bad_root_broker = ScopedAgentBroker(
        runner.broker,
        profile=CoderAgent.profile,
        task_id="t-badroot",
        project_root=str(outside_dir),
        allowed_project_roots=(str(allowed_root),),
    )
    root_block = bad_root_broker.execute_tool(
        "read_file", {"path": str(outside_file)}, preapproved=True
    )
    assert root_block["ok"] is False and "allowed_project_roots" in root_block["output"]

    # 3. Organizer read-only inventory succeeds autonomously, while move/write requires approval
    org_broker = ScopedAgentBroker(
        runner.broker,
        profile=OrganizerAgent.profile,
        task_id="t-org",
        project_root=str(allowed_root),
        allowed_project_roots=(str(allowed_root),),
    )
    deferred = org_broker.execute_tool(
        "write_file",
        {"path": str(allowed_root / "sorted.txt"), "content": "manifest"},
        preapproved=False,
    )
    assert deferred.get("deferred") is True
    assert "request" in deferred


def test_task_cancellation_and_emergency_stop_kill_child_processes(tmp_path: Path) -> None:
    """Cancelling or triggering EmergencyStopLatch kills child processes cleanly."""
    data_dir = tmp_path / "sidr_data"
    proj = tmp_path / "proj"
    proj.mkdir()

    cfg = _make_config(require_plan_approval=False, allowed_roots=[str(proj)])
    broker = SafetyBroker(
        data_dir=data_dir, config=cfg, working_dir=proj, sandbox_mode="process"
    )
    tm = TaskManager(data_dir=data_dir)
    mgr = BackgroundAgentManager(broker=broker, task_manager=tm, config=cfg)

    task, _ = mgr.plan_task(
        "Run child command",
        project_root=str(proj),
        auto_approve_plan=True,
        explicit_steps=[
            {
                "title": "Long running sleep",
                "specialist": "coder",
                "tool_hint": "run_shell",
                "args": {"command": "sleep 30"},
                "destructive": True,
                "risk_tier": int(ActionTier.REVERSIBLE),
            }
        ],
    )

    async def _run_and_cancel() -> tuple[Any, int]:
        worker = asyncio.create_task(mgr.execute_task(task.task_id, step_timeout_s=20.0))
        mgr._active_workers[task.task_id] = worker
        deadline = time.monotonic() + 3.0
        pids: list[int] = []
        while time.monotonic() < deadline:
            pids = mgr.process_registry.active_pids(task.task_id)
            if pids:
                break
            await asyncio.sleep(0.03)
        assert pids, "Child subprocess did not register in time"
        child_pid = pids[0]
        cancelled = await mgr.cancel_task(task.task_id, reason="User clicked Cancel")
        with contextlib.suppress(asyncio.CancelledError):
            await worker
        return cancelled, child_pid

    cancelled_rec, child_pid = asyncio.run(_run_and_cancel())
    assert cancelled_rec.status == TaskState.CANCELLED.value
    assert mgr.process_registry.active_pids(task.task_id) == []
    time.sleep(0.1)
    with pytest.raises(OSError):
        os.kill(child_pid, 0)

    # EmergencyStopLatch immediately blocks and halts any new/active tasks
    broker.trigger_emergency_stop("Immediate kill switch test", triggered_by="pytest")
    with pytest.raises(EmergencyStopError):
        mgr.plan_task("Blocked after stop")

    pending_t = tm.create_task("Pending before stop", status=TaskState.PAUSED)
    aborted = mgr.abort_all_on_emergency_stop("Emergency stop engaged")
    assert any(
        a.task_id == pending_t.task_id and a.status == TaskState.CANCELLED.value
        for a in aborted
    )


def test_agents_config_validation_and_cli_tasks_commands(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    """AgentsConfig validates bounds cleanly and `sidr tasks` CLI subcommands work end-to-end."""
    bad = _make_config()
    bad.agents.max_concurrent = 0
    with pytest.raises(ConfigValidationError):
        bad.validate()

    bad2 = _make_config()
    bad2.agents.max_steps_per_task = 999
    with pytest.raises(ConfigValidationError):
        bad2.validate()

    data_dir = tmp_path / "sidr_cli"
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setattr(cli, "_dispatch_quickshell_event", lambda _payload: False)

    # 1. `sidr tasks run` with read-only goal
    rc = cli.main(
        [
            "tasks",
            "--data-dir",
            str(data_dir),
            "run",
            "--goal",
            "check system status",
            "--specialist",
            "researcher",
        ]
    )
    assert rc == 0
    raw_out = capsys.readouterr().out.strip()
    run_lines = [json.loads(ln) for ln in raw_out.splitlines() if ln.strip()]
    final_run = run_lines[-1]
    assert final_run["ok"] is True
    tid = final_run["task"]["task_id"]
    assert final_run["task"]["status"] == TaskState.COMPLETED.value

    # 2. `sidr tasks list` & `show`
    assert cli.main(["tasks", "--data-dir", str(data_dir), "list"]) == 0
    list_obj = json.loads(capsys.readouterr().out.strip())
    assert len(list_obj["tasks"]) == 1

    assert cli.main(["tasks", "--data-dir", str(data_dir), "show", tid]) == 0
    show_obj = json.loads(capsys.readouterr().out.strip())
    assert show_obj["task"]["task_id"] == tid

    # 3. `sidr tasks run --plan-only`, then `pause`, `resume`, `recover`, `cancel`
    rc_plan = cli.main(
        [
            "tasks",
            "--data-dir",
            str(data_dir),
            "run",
            "--goal",
            "Edit code safely",
            "--specialist",
            "coder",
            "--project-root",
            str(tmp_path),
            "--plan-only",
        ]
    )
    assert rc_plan == 0
    plan_obj = json.loads(capsys.readouterr().out.strip().splitlines()[-1])
    tid2 = plan_obj["task"]["task_id"]
    assert plan_obj["task"]["status"] == TaskState.AWAITING_PLAN_APPROVAL.value

    assert cli.main(["tasks", "--data-dir", str(data_dir), "pause", tid2, "--reason", "wait"]) == 0
    pause_obj = json.loads(capsys.readouterr().out.strip())
    assert pause_obj["task"]["status"] == TaskState.PAUSED.value

    assert (
        cli.main(
            ["tasks", "--data-dir", str(data_dir), "resume", tid2, "--approve-plan", "--plan-only"]
        )
        == 0
    )
    resume_obj = json.loads(capsys.readouterr().out.strip())
    assert resume_obj["task"]["status"] == TaskState.RUNNING.value

    assert cli.main(["tasks", "--data-dir", str(data_dir), "recover"]) == 0
    rec_obj = json.loads(capsys.readouterr().out.strip())
    assert rec_obj["ok"] is True and rec_obj["recovered_count"] >= 1

    assert cli.main(["tasks", "--data-dir", str(data_dir), "cancel", tid2]) == 0
    cancel_obj = json.loads(capsys.readouterr().out.strip().splitlines()[-1])
    assert cancel_obj["task"]["status"] == TaskState.CANCELLED.value
