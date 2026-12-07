"""Conditional triggers & zero-idle-RAM systemd --user timer synchronization."""

from __future__ import annotations

import json
import shlex
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .scheduler import AutomationScheduler, RoutineRecord

VALID_CONDITION_TYPES: tuple[str, ...] = (
    "",
    "startup",
    "battery_below",
    "battery_above",
    "calendar_due",
    "task_event",
)


@dataclass(slots=True)
class SystemTriggerState:
    """Snapshot of lightweight host/session signals used by conditional triggers."""

    boot_id: str = ""
    battery_percent: float | None = None
    battery_discharging: bool | None = None
    calendar_due_events: list[dict[str, Any]] = field(default_factory=list)
    task_events: list[dict[str, Any]] = field(default_factory=list)
    collected_at: float = 0.0


@dataclass(slots=True)
class TriggerEvaluation:
    """Result of evaluating a routine's conditional trigger against current signals."""

    matched: bool
    reason: str = ""
    dedup_key: str = ""


def _read_boot_id() -> str:
    boot_path = Path("/proc/sys/kernel/random/boot_id")
    try:
        if boot_path.is_file():
            val = boot_path.read_text(encoding="utf-8", errors="ignore").strip()
            if val:
                return val
    except OSError:
        pass
    return "unknown-boot"


def _read_battery_status() -> tuple[float | None, bool | None]:
    power_dir = Path("/sys/class/power_supply")
    if not power_dir.is_dir():
        return (None, None)
    try:
        for entry in sorted(power_dir.iterdir()):
            if not entry.name.upper().startswith("BAT"):
                continue
            cap_file = entry / "capacity"
            status_file = entry / "status"
            if not cap_file.is_file():
                continue
            raw_cap = cap_file.read_text(encoding="utf-8", errors="ignore").strip()
            pct = float(raw_cap)
            discharging: bool | None = None
            if status_file.is_file():
                st = status_file.read_text(encoding="utf-8", errors="ignore").strip().lower()
                if st in ("discharging", "not charging"):
                    discharging = True
                elif st in ("charging", "full"):
                    discharging = False
            return (pct, discharging)
    except (OSError, ValueError):
        pass
    return (None, None)


def collect_system_trigger_state(
    *,
    data_dir: Path | None = None,
    calendar_file: Path | None = None,
    now: float | None = None,
) -> SystemTriggerState:
    """Collect non-blocking host signals (`boot_id`, battery, optional calendar/task hooks)."""
    ts = float(now if now is not None else time.time())
    boot_id = _read_boot_id()
    pct, discharging = _read_battery_status()
    cal_events: list[dict[str, Any]] = []
    cal_path = calendar_file or (
        (data_dir / "calendar.json")
        if data_dir is not None
        else (Path.home() / ".local" / "share" / "sidr" / "calendar.json")
    )
    if cal_path.is_file():
        try:
            raw = json.loads(cal_path.read_text(encoding="utf-8", errors="ignore"))
            if isinstance(raw, list):
                for item in raw:
                    if isinstance(item, dict):
                        cal_events.append(item)
        except Exception:
            pass
    return SystemTriggerState(
        boot_id=boot_id,
        battery_percent=pct,
        battery_discharging=discharging,
        calendar_due_events=cal_events,
        task_events=[],
        collected_at=ts,
    )


def evaluate_condition_trigger(
    routine: RoutineRecord,
    state: SystemTriggerState,
    *,
    scheduler: AutomationScheduler | None = None,
    now: float | None = None,
) -> TriggerEvaluation:
    """Evaluate a conditional trigger with anti-spam boot/cooldown deduplication."""
    ctype = (routine.condition_type or "").strip().lower()
    if not ctype or not routine.enabled:
        return TriggerEvaluation(matched=False, reason="disabled_or_no_condition")

    now_ts = float(now if now is not None else (state.collected_at or time.time()))
    cfg = routine.condition_config or {}
    meta_key = f"cond:{routine.routine_id}"
    meta = scheduler.get_trigger_meta(meta_key) if scheduler is not None else {}

    cooldown_s = float(cfg.get("cooldown_s", 1800.0))
    last_fired_at = float(meta.get("last_fired_at", 0.0) or 0.0)

    if ctype == "startup":
        if not state.boot_id:
            return TriggerEvaluation(matched=False, reason="no_boot_id")
        if str(meta.get("last_boot_id", "")) == state.boot_id:
            return TriggerEvaluation(matched=False, reason="already_fired_this_boot")
        return TriggerEvaluation(
            matched=True,
            reason=f"startup:{state.boot_id}",
            dedup_key=state.boot_id,
        )

    if ctype == "battery_below":
        if state.battery_percent is None:
            return TriggerEvaluation(matched=False, reason="no_battery_sensor")
        threshold = float(cfg.get("threshold", 20.0))
        discharging_only = bool(cfg.get("discharging_only", True))
        if discharging_only and state.battery_discharging is False:
            return TriggerEvaluation(matched=False, reason="ac_connected")
        if state.battery_percent > threshold:
            return TriggerEvaluation(matched=False, reason="battery_above_threshold")
        if last_fired_at and (now_ts - last_fired_at) < cooldown_s:
            return TriggerEvaluation(matched=False, reason="cooldown_active")
        return TriggerEvaluation(
            matched=True,
            reason=f"battery={state.battery_percent:.1f}%<={threshold:.1f}%",
        )

    if ctype == "battery_above":
        if state.battery_percent is None:
            return TriggerEvaluation(matched=False, reason="no_battery_sensor")
        threshold = float(cfg.get("threshold", 90.0))
        if state.battery_percent < threshold:
            return TriggerEvaluation(matched=False, reason="battery_below_threshold")
        if last_fired_at and (now_ts - last_fired_at) < cooldown_s:
            return TriggerEvaluation(matched=False, reason="cooldown_active")
        return TriggerEvaluation(
            matched=True,
            reason=f"battery={state.battery_percent:.1f}%>={threshold:.1f}%",
        )

    if ctype == "calendar_due":
        window_s = float(cfg.get("lead_seconds", 900.0))
        due_items: list[dict[str, Any]] = []
        seen_ids = set(str(x) for x in meta.get("seen_event_ids", []))
        for ev in state.calendar_due_events:
            ev_id = str(ev.get("id") or ev.get("title") or "")
            start_ts = ev.get("start_ts")
            if start_ts is None:
                continue
            try:
                delta = float(start_ts) - now_ts
            except (TypeError, ValueError):
                continue
            if -60.0 <= delta <= window_s and (not ev_id or ev_id not in seen_ids):
                due_items.append(ev)
        if not due_items:
            return TriggerEvaluation(matched=False, reason="no_due_calendar_events")
        first_id = str(due_items[0].get("id") or due_items[0].get("title") or "cal")
        return TriggerEvaluation(
            matched=True,
            reason=f"calendar_due:{len(due_items)}",
            dedup_key=first_id,
        )

    if ctype == "task_event":
        want_status = str(cfg.get("status", "FAILED")).strip().upper()
        seen_tasks = set(str(x) for x in meta.get("seen_task_keys", []))
        for ev in state.task_events:
            st = str(ev.get("status", "")).strip().upper()
            tid = str(ev.get("task_id", "")).strip()
            dedup = f"{tid}:{st}"
            if st == want_status and dedup not in seen_tasks:
                return TriggerEvaluation(
                    matched=True,
                    reason=f"task_event:{dedup}",
                    dedup_key=dedup,
                )
        return TriggerEvaluation(matched=False, reason="no_matching_task_event")

    return TriggerEvaluation(matched=False, reason=f"unsupported_condition:{ctype}")


def mark_condition_fired(
    scheduler: AutomationScheduler,
    routine: RoutineRecord,
    evaluation: TriggerEvaluation,
    *,
    now: float | None = None,
) -> None:
    """Persist deduplication/cooldown state after a conditional trigger fires."""
    now_ts = float(now if now is not None else scheduler.clock())
    meta_key = f"cond:{routine.routine_id}"
    meta = scheduler.get_trigger_meta(meta_key)
    meta["last_fired_at"] = now_ts
    ctype = (routine.condition_type or "").strip().lower()
    if ctype == "startup" and evaluation.dedup_key:
        meta["last_boot_id"] = evaluation.dedup_key
    elif ctype == "calendar_due" and evaluation.dedup_key:
        seen = list(meta.get("seen_event_ids", []))
        if evaluation.dedup_key not in seen:
            seen.append(evaluation.dedup_key)
        meta["seen_event_ids"] = seen[-64:]
    elif ctype == "task_event" and evaluation.dedup_key:
        seen_t = list(meta.get("seen_task_keys", []))
        if evaluation.dedup_key not in seen_t:
            seen_t.append(evaluation.dedup_key)
        meta["seen_task_keys"] = seen_t[-64:]
    scheduler.set_trigger_meta(meta_key, meta, now=now_ts)


def render_automation_units(
    *,
    calendar: str = "*:0/1",
    python_exec: str | None = None,
    services_root: Path | None = None,
    data_dir: Path | None = None,
    config_path: Path | None = None,
) -> tuple[str, str]:
    """Render `(service_unit, timer_unit)` running `sidr routines tick` with 0 idle RAM."""
    repo_services = services_root or Path(__file__).resolve().parents[2]
    venv_py = repo_services / ".venv" / "bin" / "python"
    py_bin = python_exec or (str(venv_py) if venv_py.is_file() else sys.executable)
    tick_args = [py_bin, "-m", "sidr_ai", "routines", "tick"]
    if config_path is not None:
        tick_args.extend(["--config", str(config_path)])
    if data_dir is not None:
        tick_args.extend(["--data-dir", str(data_dir)])
    exec_cmd = " ".join(shlex.quote(a) for a in tick_args)
    py_path = f"{repo_services}:{repo_services / 'src'}"

    service_txt = (
        "[Unit]\n"
        "Description=Sidr Zero-Idle-RAM Routine & Reminder Tick\n\n"
        "[Service]\n"
        "Type=oneshot\n"
        f"Environment=PYTHONPATH={py_path}\n"
        f"ExecStart={exec_cmd}\n"
    )
    cal_expr = (calendar or "*:0/1").strip() or "*:0/1"
    timer_txt = (
        "[Unit]\n"
        "Description=Sidr Automation Scheduler Timer (automation.db authoritative)\n\n"
        "[Timer]\n"
        f"OnCalendar={cal_expr}\n"
        "AccuracySec=15s\n"
        "Persistent=true\n\n"
        "[Install]\n"
        "WantedBy=timers.target\n"
    )
    return (service_txt, timer_txt)


def sync_systemd_user_units(
    *,
    enable: bool = True,
    calendar: str = "*:0/1",
    unit_dir: Path | None = None,
    data_dir: Path | None = None,
    config_path: Path | None = None,
    run_systemctl: bool = True,
) -> dict[str, Any]:
    """Write `sidr-automation.service`/`.timer` and optionally toggle `systemctl --user`."""
    target_dir = (unit_dir or (Path.home() / ".config" / "systemd" / "user")).expanduser()
    target_dir.mkdir(parents=True, exist_ok=True)
    service_path = target_dir / "sidr-automation.service"
    timer_path = target_dir / "sidr-automation.timer"

    service_txt, timer_txt = render_automation_units(
        calendar=calendar,
        data_dir=data_dir,
        config_path=config_path,
    )
    service_path.write_text(service_txt, encoding="utf-8")
    timer_path.write_text(timer_txt, encoding="utf-8")

    systemctl_enabled: bool | None = None
    systemctl_error = ""
    if run_systemctl:
        try:
            subprocess.run(
                ["systemctl", "--user", "daemon-reload"],
                capture_output=True,
                text=True,
                check=False,
                timeout=5.0,
            )
            action = ["enable", "--now"] if enable else ["disable", "--now"]
            res = subprocess.run(
                ["systemctl", "--user", *action, timer_path.name],
                capture_output=True,
                text=True,
                check=False,
                timeout=5.0,
            )
            systemctl_enabled = (res.returncode == 0) if enable else False
            if res.returncode != 0:
                systemctl_error = (res.stderr or res.stdout or "").strip()
        except Exception as exc:
            systemctl_error = str(exc)

    return {
        "ok": True,
        "service": str(service_path),
        "timer": str(timer_path),
        "calendar": calendar,
        "requested_enabled": bool(enable),
        "systemctl_enabled": systemctl_enabled,
        "systemctl_error": systemctl_error,
        "service_content": service_txt,
        "timer_content": timer_txt,
    }
