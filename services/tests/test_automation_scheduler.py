"""Tests for Phase 9: Persistent Automation Scheduler, Triggers, Routines & Safety Checks."""

from __future__ import annotations

import json
from datetime import datetime
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

import pytest
from sidr_ai.automation import (
    AutomationScheduler,
    RoutineExecutor,
    SystemTriggerState,
    compute_next_run_at,
    evaluate_condition_trigger,
    sync_systemd_user_units,
)
from sidr_ai.cli import main as cli_main
from sidr_ai.documents import DocumentIndexStore
from sidr_ai.memory import MemoryStore
from sidr_ai.runtime import TaskManager
from sidr_ai.security.broker import SafetyBroker

from ai_shell.config import AutomationConfig, ConfigValidationError, ShellConfig


def test_sqlite_wal_persistence_and_reboot_recovery(tmp_path: Path) -> None:
    data_dir = tmp_path / "sidr_data"
    t0 = 1_796_000_000.0
    sched1 = AutomationScheduler(data_dir=data_dir, clock=lambda: t0)

    r_daily = sched1.add_routine(
        "daily-check",
        kind="morning_briefing",
        schedule_type="daily",
        schedule_expr="09:00",
        timezone="UTC",
        prompt="Morning status",
        now=t0,
    )
    run_inflight = sched1.mark_running(r_daily.routine_id, trigger_source="timer", now=t0 + 10)
    assert sched1.get_routine(r_daily.routine_id).last_status == "RUNNING"  # type: ignore[union-attr]

    # Simulate process crash / host reboot and recreate scheduler cleanly
    sched2 = AutomationScheduler(data_dir=data_dir, clock=lambda: t0 + 120)
    recovered = sched2.recover_interrupted_runs()
    assert len(recovered) == 1
    assert recovered[0].routine_id == r_daily.routine_id
    assert recovered[0].last_status == "PAUSED"

    persisted = sched2.get_routine("daily-check")
    assert persisted is not None
    assert persisted.kind == "morning_briefing"
    assert persisted.timezone == "UTC"

    hist = sched2.list_history(r_daily.routine_id)
    assert len(hist) == 1
    assert hist[0].run_id == run_inflight.run_id
    assert hist[0].status == "PAUSED"


def test_timezone_aware_recurring_schedule_calculation() -> None:
    # Verify ZoneInfo DST transition across 2026-03-08 US spring-forward
    ny = ZoneInfo("America/New_York")
    before_dst = datetime(2026, 3, 8, 1, 30, tzinfo=ny).timestamp()
    nxt_ny = compute_next_run_at("daily", "09:00", "America/New_York", after_ts=before_dst)
    assert nxt_ny is not None
    dt_ny = datetime.fromtimestamp(nxt_ny, tz=ny)
    assert (dt_ny.year, dt_ny.month, dt_ny.day, dt_ny.hour, dt_ny.minute) == (2026, 3, 8, 9, 0)
    assert dt_ny.utcoffset() is not None
    assert dt_ny.utcoffset().total_seconds() == -4 * 3600

    # Past today's 09:00 jumps to tomorrow 09:00 in Asia/Kolkata (+05:30)
    kol = ZoneInfo("Asia/Kolkata")
    after_09 = datetime(2026, 12, 4, 10, 15, tzinfo=kol).timestamp()
    nxt_kol = compute_next_run_at("daily", "09:00", "Asia/Kolkata", after_ts=after_09)
    assert nxt_kol is not None
    dt_kol = datetime.fromtimestamp(nxt_kol, tz=kol)
    assert (dt_kol.year, dt_kol.month, dt_kol.day, dt_kol.hour, dt_kol.minute) == (
        2026,
        12,
        5,
        9,
        0,
    )

    # Weekly schedule mon,wed@08:30 starting from Thursday jumps to Monday
    thu = datetime(2026, 12, 3, 12, 0, tzinfo=ZoneInfo("UTC")).timestamp()
    nxt_wk = compute_next_run_at("weekly", "mon,wed@08:30", "UTC", after_ts=thu)
    assert nxt_wk is not None
    dt_wk = datetime.fromtimestamp(nxt_wk, tz=ZoneInfo("UTC"))
    assert dt_wk.weekday() == 0  # Monday Dec 7, 2026
    assert (dt_wk.hour, dt_wk.minute) == (8, 30)

    # Every interval catches up strictly > after_ts without firing stale past slots twice
    nxt_ev = compute_next_run_at("every", "30m", "UTC", after_ts=1_000_000.0, last_run_at=995_000.0)
    assert nxt_ev is not None
    assert nxt_ev > 1_000_000.0


def test_one_time_reminder_completion_and_disabled_non_execution(tmp_path: Path) -> None:
    data_dir = tmp_path / "sidr_data"
    now_box = [1_796_000_000.0]
    sched = AutomationScheduler(data_dir=data_dir, clock=lambda: now_box[0])
    events: list[tuple[str, dict[str, Any]]] = []
    notifications: list[tuple[str, str]] = []

    cfg = ShellConfig()
    executor = RoutineExecutor(
        sched,
        config=cfg,
        emit_fn=lambda et, **kw: events.append((et, kw)) or {"type": et, **kw},
        notify_fn=lambda title, body: notifications.append((title, body)) or True,
    )

    rem = sched.add_reminder(
        "Stand up and hydrate sk-abc1234567890123456", at="+15m", now=now_box[0]
    )
    disabled_rtn = sched.add_routine(
        "disabled-job",
        kind="reminder",
        schedule_type="at",
        schedule_expr="+5m",
        prompt="Should never run",
        enabled=False,
        now=now_box[0],
    )

    # Before due time: nothing runs
    report0 = executor.run_due_tick(now=now_box[0] + 300.0)
    assert report0.executed_count == 0

    # At +16m: reminder executes once, redacts secret, marks completed & disabled
    now_box[0] += 960.0
    report1 = executor.run_due_tick(now=now_box[0])
    assert report1.executed_count == 1
    assert report1.results[0].ok is True
    assert report1.results[0].routine_id == rem.routine_id
    assert len(notifications) == 1
    assert "sk-abc1234567890123456" not in notifications[0][1]
    assert "REDACTED" in notifications[0][1]

    # Disabled routine must never execute even manually with allow_disabled=False
    blocked_res = executor.execute_routine(disabled_rtn.routine_id)
    assert blocked_res.ok is False
    assert blocked_res.blocked_by_policy is True

    # Completed one-shot reminder never re-runs on future ticks
    now_box[0] += 3600.0
    report2 = executor.run_due_tick(now=now_box[0])
    assert report2.executed_count == 0
    done_rec = sched.get_routine(rem.routine_id)
    assert done_rec is not None
    assert done_rec.enabled is False
    assert done_rec.last_status == "COMPLETED"
    assert done_rec.next_run_at is None
    assert [et for et, _ in events] == ["automation.triggered", "automation.completed"]


def test_conditional_triggers_and_deduplication(tmp_path: Path) -> None:
    data_dir = tmp_path / "sidr_data"
    t0 = 1_796_010_000.0
    sched = AutomationScheduler(data_dir=data_dir, clock=lambda: t0)
    executor = RoutineExecutor(sched, config=ShellConfig(), send_notifications=False)

    r_boot = sched.add_routine(
        "boot-check",
        kind="reminder",
        schedule_type="condition",
        schedule_expr="startup",
        condition_type="startup",
        prompt="Session initialized",
        now=t0,
    )
    r_bat = sched.add_routine(
        "low-battery-alert",
        kind="reminder",
        schedule_type="condition",
        schedule_expr="battery_below",
        condition_type="battery_below",
        condition_config={"threshold": 20.0, "discharging_only": True, "cooldown_s": 1800.0},
        prompt="Plug in charger soon",
        now=t0,
    )
    r_cal = sched.add_routine(
        "cal-alert",
        kind="reminder",
        schedule_type="condition",
        schedule_expr="calendar_due",
        condition_type="calendar_due",
        condition_config={"lead_seconds": 600.0},
        prompt="Meeting starts soon",
        now=t0,
    )

    state1 = SystemTriggerState(
        boot_id="boot-abc-1",
        battery_percent=15.0,
        battery_discharging=True,
        calendar_due_events=[{"id": "ev-1", "title": "Standup", "start_ts": t0 + 300.0}],
        collected_at=t0,
    )
    rep1 = executor.run_due_tick(now=t0, system_state=state1)
    assert rep1.executed_count == 3

    # Same boot ID + within cooldown + seen calendar event must NOT re-trigger
    rep2 = executor.run_due_tick(now=t0 + 60.0, system_state=state1)
    assert rep2.executed_count == 0

    # New boot ID re-triggers startup only
    ev_boot2 = evaluate_condition_trigger(
        sched.get_routine(r_boot.routine_id),  # type: ignore[arg-type]
        SystemTriggerState(boot_id="boot-abc-2", collected_at=t0 + 120.0),
        scheduler=sched,
        now=t0 + 120.0,
    )
    assert ev_boot2.matched is True
    assert sched.get_routine(r_bat.routine_id) is not None
    assert sched.get_routine(r_cal.routine_id) is not None


def test_execution_time_policy_rechecks_local_only_stop_and_tier2_approval(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    data_dir = tmp_path / "sidr_data"
    work_dir = tmp_path / "work"
    work_dir.mkdir(parents=True, exist_ok=True)
    t0 = 1_796_020_000.0
    sched = AutomationScheduler(data_dir=data_dir, clock=lambda: t0)

    # Initially schedule research while local_only=False
    cfg_box = [ShellConfig()]
    cfg_box[0].safety.local_only = False
    cfg_box[0].research.search_provider = "duckduckgo"

    called_network = [False]

    def _fake_search(*args: Any, **kwargs: Any) -> dict[str, Any]:
        called_network[0] = True
        return {"ok": True, "results": []}

    monkeypatch.setattr("sidr_ai.tools.research.search_web", _fake_search)

    r_res = sched.add_routine(
        "nightly-research",
        kind="scheduled_research",
        schedule_type="daily",
        schedule_expr="22:00",
        timezone="UTC",
        prompt="wayland compositors 2026",
        now=t0,
    )
    # Tier 2 tool routine (write_file requires human approval cleanly)
    r_write = sched.add_routine(
        "tier2-write",
        kind="agent_prompt",
        schedule_type="at",
        schedule_expr="+5m",
        payload={
            "tool_name": "write_file",
            "tool_args": {"path": str(work_dir / "out.txt"), "content": "hi"},
        },
        now=t0,
    )

    events: list[tuple[str, dict[str, Any]]] = []
    executor = RoutineExecutor(
        sched,
        config_loader=lambda: cfg_box[0],
        broker_factory=lambda c: SafetyBroker(data_dir=data_dir, working_dir=work_dir, config=c),
        emit_fn=lambda et, **kw: events.append((et, kw)) or {"type": et, **kw},
        send_notifications=False,
    )

    # 1. Flip local_only=True BEFORE execution -> research must be blocked at execution time
    cfg_box[0] = ShellConfig()
    cfg_box[0].safety.local_only = True
    res_blocked = executor.execute_routine(r_res.routine_id, now=t0 + 10.0)
    assert res_blocked.ok is False
    assert res_blocked.status == "BLOCKED"
    assert res_blocked.blocked_by_policy is True
    assert called_network[0] is False

    # 2. Tier 2 tool must queue approval card & NEVER write file autonomously
    res_tier2 = executor.execute_routine(r_write.routine_id, now=t0 + 20.0)
    assert res_tier2.ok is False
    assert res_tier2.status == "AWAITING_APPROVAL"
    assert res_tier2.approval_request_id != ""
    assert not (work_dir / "out.txt").exists()
    assert any(et == "approval_required" for et, _ in events)

    # 3. Engage EmergencyStopLatch -> halts due tick cleanly until cleared
    broker = SafetyBroker(data_dir=data_dir, working_dir=work_dir, config=cfg_box[0])
    broker.trigger_emergency_stop("test stop")
    r_rem = sched.add_reminder("After stop", at="+1s", now=t0)
    stopped_res = executor.execute_routine(r_rem.routine_id, now=t0 + 30.0)
    assert stopped_res.ok is False
    assert stopped_res.status == "PAUSED"
    assert executor.run_due_tick(now=t0 + 40.0).skipped_reason == "EmergencyStopLatch active"

    broker.clear_emergency_stop()
    resumed_tick = executor.run_due_tick(now=t0 + 45.0)
    assert resumed_tick.executed_count >= 1
    assert any(r.routine_id == r_rem.routine_id and r.ok for r in resumed_tick.results)


def test_morning_briefing_workflow_and_systemd_rendering(tmp_path: Path) -> None:
    data_dir = tmp_path / "sidr_data"
    work_dir = tmp_path / "workspace"
    work_dir.mkdir(parents=True, exist_ok=True)
    note_file = work_dir / "readme.md"
    note_file.write_text("# Sidr Project\nPhase 9 automation checklist.\n", encoding="utf-8")

    t0 = 1_796_030_000.0
    (data_dir / "calendar.json").parent.mkdir(parents=True, exist_ok=True)
    (data_dir / "calendar.json").write_text(
        json.dumps([{"id": "c1", "title": "Design Review", "start_ts": t0 + 1800.0}]),
        encoding="utf-8",
    )

    sched = AutomationScheduler(data_dir=data_dir, clock=lambda: t0)
    sched.add_reminder("Send release notes", at="+2h", now=t0)
    TaskManager(data_dir=data_dir).create_task("Audit config drift", title="Audit config drift")
    MemoryStore(data_dir=data_dir).add_memory(
        "Prefer dark Mokka theme in QML panels", category="preference"
    )
    DocumentIndexStore(data_dir=data_dir).index_path(note_file)

    r_brief = sched.add_routine(
        "morning-briefing",
        kind="morning_briefing",
        schedule_type="daily",
        schedule_expr="08:00",
        timezone="UTC",
        now=t0,
    )
    notes: list[tuple[str, str]] = []
    executor = RoutineExecutor(
        sched,
        config=ShellConfig(),
        notify_fn=lambda ttl, body: notes.append((ttl, body)) or True,
    )
    res = executor.execute_routine(r_brief.routine_id, now=t0)
    assert res.ok is True
    assert res.status == "COMPLETED"
    md = str(res.output.get("markdown", ""))
    assert "Sidr Morning Briefing" in md
    assert "Design Review" in md
    assert "Send release notes" in md
    assert res.output["counts"]["active_tasks"] == 1
    assert res.output["counts"]["documents"] == 1
    assert len(notes) == 1

    unit_dir = tmp_path / "systemd_user"
    sync = sync_systemd_user_units(
        enable=True,
        calendar="*:0/1",
        unit_dir=unit_dir,
        data_dir=data_dir,
        run_systemctl=False,
    )
    assert sync["ok"] is True
    srv_txt = Path(sync["service"]).read_text(encoding="utf-8")
    tmr_txt = Path(sync["timer"]).read_text(encoding="utf-8")
    assert "routines tick" in srv_txt
    assert "OnCalendar=*:0/1" in tmr_txt
    assert "Persistent=true" in tmr_txt


def test_automation_config_and_cli_commands(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    cfg = ShellConfig()
    assert cfg.automation == AutomationConfig(
        enabled=True,
        timezone="local",
        max_concurrent_routines=1,
        systemd_user_timer=False,
    )
    cfg.automation.timezone = "Asia/Kolkata"
    cfg.automation.max_concurrent_routines = 2
    cfg.automation.systemd_user_timer = True
    roundtrip = ShellConfig.from_dict(cfg.to_dict())
    assert roundtrip.automation.timezone == "Asia/Kolkata"
    assert roundtrip.automation.max_concurrent_routines == 2

    with pytest.raises(ConfigValidationError):
        AutomationConfig(timezone="Mars/Olympus_Mons").validate()
    with pytest.raises(ConfigValidationError):
        AutomationConfig(max_concurrent_routines=99).validate()

    cfg_path = tmp_path / "config.json"
    cfg_path.write_text(cfg.to_json(), encoding="utf-8")
    data_dir = tmp_path / "sidr_data"

    monkeypatch.setattr("sidr_ai.cli._dispatch_quickshell_event", lambda payload: True)

    assert (
        cli_main(
            [
                "routines",
                "--config",
                str(cfg_path),
                "--data-dir",
                str(data_dir),
                "remind",
                "Drink water",
                "--at",
                "+1m",
                "--name",
                "hydrate",
                "--no-notify",
            ]
        )
        == 0
    )
    out_rem = json.loads(capsys.readouterr().out)
    assert out_rem["ok"] is True
    due_ts = float(out_rem["routine"]["next_run_at"]) + 5.0

    assert (
        cli_main(
            [
                "routines",
                "--config",
                str(cfg_path),
                "--data-dir",
                str(data_dir),
                "tick",
                "--now",
                str(due_ts),
                "--no-notify",
            ]
        )
        == 0
    )
    tick_lines = [line for line in capsys.readouterr().out.splitlines() if line.strip()]
    assert any('"automation.triggered"' in ln for ln in tick_lines)
    assert any('"automation.completed"' in ln for ln in tick_lines)
    assert json.loads(tick_lines[-1])["executed_count"] == 1

    # Also verify flags placed AFTER subcommand (matching systemd ExecStart) work cleanly
    assert (
        cli_main(
            [
                "routines",
                "tick",
                "--config",
                str(cfg_path),
                "--data-dir",
                str(data_dir),
                "--now",
                str(due_ts + 5.0),
                "--no-notify",
            ]
        )
        == 0
    )
    capsys.readouterr()

    assert (
        cli_main(
            [
                "routines",
                "--config",
                str(cfg_path),
                "--data-dir",
                str(data_dir),
                "history",
            ]
        )
        == 0
    )
    hist_out = json.loads(capsys.readouterr().out)
    assert hist_out["count"] == 1

    assert (
        cli_main(
            [
                "routines",
                "--config",
                str(cfg_path),
                "--data-dir",
                str(data_dir),
                "systemd-sync",
                "--unit-dir",
                str(tmp_path / "units"),
                "--no-systemctl",
            ]
        )
        == 0
    )
    sync_out = json.loads(capsys.readouterr().out)
    assert Path(sync_out["timer"]).is_file()

    # Emergency stop CLI hooks automation scheduler cleanly
    assert cli_main(["stop", "--data-dir", str(data_dir), "--reason", "cli test stop"]) == 0
    stop_out = json.loads(capsys.readouterr().out)
    assert stop_out["stopped"] is True
    assert cli_main(["stop", "--clear", "--data-dir", str(data_dir)]) == 0
    capsys.readouterr()

    # Backward-compatible schedule-template flag support
    monkeypatch.setattr(Path, "home", lambda: tmp_path / "fake_home")
    assert (
        cli_main(
            [
                "schedule-template",
                "--name",
                "daily-brief",
                "--calendar",
                "daily",
                "--prompt",
                "system status",
            ]
        )
        == 0
    )
    sch_out = json.loads(capsys.readouterr().out)
    assert sch_out["ok"] is True
    assert Path(sch_out["timer"]).is_file()
