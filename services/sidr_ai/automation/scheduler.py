"""SQLite-backed persistent automation scheduler with ZoneInfo timezone & retry support."""

from __future__ import annotations

import json
import re
import sqlite3
import threading
import time
import uuid
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta, tzinfo
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from ..security.broker import default_data_dir

AUTOMATION_DB_SCHEMA_VERSION = 1

VALID_ROUTINE_KINDS: tuple[str, ...] = (
    "reminder",
    "morning_briefing",
    "scheduled_research",
    "agent_prompt",
)

VALID_SCHEDULE_TYPES: tuple[str, ...] = (
    "at",
    "every",
    "daily",
    "weekly",
    "condition",
)

VALID_ROUTINE_STATUSES: tuple[str, ...] = (
    "IDLE",
    "RUNNING",
    "COMPLETED",
    "FAILED",
    "BLOCKED",
    "AWAITING_APPROVAL",
    "CANCELLED",
    "PAUSED",
)

_DURATION_RE = re.compile(
    r"^\+?(\d+(?:\.\d+)?)\s*(s|sec|secs|m|min|mins|h|hr|hrs|d|day|days)?$", re.I
)
_TIME_RE = re.compile(r"^(\d{1,2}):(\d{2})(?::(\d{2}))?$")
_WEEKDAY_MAP: dict[str, int] = {
    "mon": 0,
    "monday": 0,
    "0": 0,
    "tue": 1,
    "tuesday": 1,
    "1": 1,
    "wed": 2,
    "wednesday": 2,
    "2": 2,
    "thu": 3,
    "thursday": 3,
    "3": 3,
    "fri": 4,
    "friday": 4,
    "4": 4,
    "sat": 5,
    "saturday": 5,
    "5": 5,
    "sun": 6,
    "sunday": 6,
    "6": 6,
}


class ScheduleParseError(ValueError):
    """Raised when a schedule expression or timezone cannot be parsed."""


def resolve_timezone(tz_name: str) -> tzinfo:
    """Resolve `'local'`, `'UTC'`, or an IANA timezone name to a `tzinfo` object."""
    clean = (tz_name or "local").strip()
    if not clean or clean.lower() == "local":
        return datetime.now().astimezone().tzinfo or UTC
    if clean.upper() == "UTC":
        return UTC
    try:
        return ZoneInfo(clean)
    except (ZoneInfoNotFoundError, ValueError, KeyError) as exc:
        raise ScheduleParseError(f"Unknown timezone '{tz_name}': {exc}") from exc


def parse_duration_seconds(expr: str) -> float:
    """Parse intervals like `'30s'`, `'15m'`, `'2h'`, `'1d'`, `'in 10m'`, or numeric seconds."""
    clean = (expr or "").strip().lower()
    if clean.startswith("in "):
        clean = clean[3:].strip()
    match = _DURATION_RE.match(clean)
    if not match:
        raise ScheduleParseError(f"Invalid duration expression: {expr!r}")
    amount = float(match.group(1))
    unit = (match.group(2) or "s").lower()
    multiplier = 1.0
    if unit.startswith("m"):
        multiplier = 60.0
    elif unit.startswith("h"):
        multiplier = 3600.0
    elif unit.startswith("d"):
        multiplier = 86400.0
    seconds = amount * multiplier
    if seconds <= 0:
        raise ScheduleParseError(f"Duration must be positive: {expr!r}")
    return seconds


def parse_at_timestamp(
    expr: str,
    tz_name: str = "local",
    *,
    base_ts: float | None = None,
) -> float:
    """Parse an ISO-8601 timestamp or relative offset (`+15m`, `in 2h`) into epoch seconds."""
    raw = (expr or "").strip()
    if not raw:
        raise ScheduleParseError("Empty 'at' timestamp expression")
    now_ts = float(base_ts if base_ts is not None else time.time())
    lowered = raw.lower()
    if lowered == "now":
        return now_ts
    if lowered.startswith("+") or lowered.startswith("in "):
        return now_ts + parse_duration_seconds(lowered)

    # ISO-8601 datetime (aware or localized to tz_name)
    iso_candidate = raw[:-1] + "+00:00" if raw.endswith("Z") else raw
    tz = resolve_timezone(tz_name)
    try:
        dt = datetime.fromisoformat(iso_candidate)
    except ValueError as exc:
        # Also allow HH:MM meaning next occurrence today/tomorrow
        tm = _TIME_RE.match(raw)
        if tm:
            hh, mm, ss = int(tm.group(1)), int(tm.group(2)), int(tm.group(3) or "0")
            if not (0 <= hh <= 23 and 0 <= mm <= 59 and 0 <= ss <= 59):
                raise ScheduleParseError(f"Invalid HH:MM time: {raw!r}") from exc
            ref = datetime.fromtimestamp(now_ts, tz=tz)
            cand = ref.replace(hour=hh, minute=mm, second=ss, microsecond=0)
            if cand.timestamp() <= now_ts:
                cand = (ref + timedelta(days=1)).replace(
                    hour=hh, minute=mm, second=ss, microsecond=0
                )
            return cand.timestamp()
        raise ScheduleParseError(f"Invalid 'at' expression: {expr!r}") from exc

    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=tz)
    return dt.timestamp()


def _parse_hhmm(raw: str, *, default_hhmm: str = "08:00") -> tuple[int, int, int]:
    part = (raw or "").strip() or default_hhmm
    tm = _TIME_RE.match(part)
    if not tm:
        raise ScheduleParseError(f"Invalid HH:MM time in schedule: {raw!r}")
    hh, mm, ss = int(tm.group(1)), int(tm.group(2)), int(tm.group(3) or "0")
    if not (0 <= hh <= 23 and 0 <= mm <= 59 and 0 <= ss <= 59):
        raise ScheduleParseError(f"Out-of-range time in schedule: {raw!r}")
    return (hh, mm, ss)


def compute_next_run_at(
    schedule_type: str,
    schedule_expr: str,
    tz_name: str = "local",
    *,
    after_ts: float | None = None,
    last_run_at: float | None = None,
) -> float | None:
    """Compute the next execution Unix timestamp strictly after `after_ts` (when applicable)."""
    stype = (schedule_type or "").strip().lower()
    expr = (schedule_expr or "").strip()
    if stype not in VALID_SCHEDULE_TYPES:
        raise ScheduleParseError(
            f"Invalid schedule_type {schedule_type!r}; expected one of {VALID_SCHEDULE_TYPES}"
        )
    if stype == "condition":
        return None

    now_ts = float(after_ts if after_ts is not None else time.time())
    if stype == "at":
        return parse_at_timestamp(expr, tz_name, base_ts=now_ts)

    if stype == "every":
        interval_s = parse_duration_seconds(expr)
        anchor = float(last_run_at) if last_run_at is not None else now_ts
        if anchor <= now_ts:
            steps = int((now_ts - anchor) // interval_s) + 1
            return anchor + steps * interval_s
        return anchor

    tz = resolve_timezone(tz_name)
    ref_dt = datetime.fromtimestamp(now_ts, tz=tz)

    if stype == "daily":
        if expr.lower() in ("", "daily", "@daily"):
            hh, mm, ss = (8, 0, 0)
        elif expr.lower().startswith("daily@"):
            hh, mm, ss = _parse_hhmm(expr.split("@", 1)[1])
        else:
            hh, mm, ss = _parse_hhmm(expr)
        cand = ref_dt.replace(hour=hh, minute=mm, second=ss, microsecond=0)
        if cand.timestamp() <= now_ts:
            next_date = (ref_dt + timedelta(days=1)).date()
            cand = datetime(
                next_date.year,
                next_date.month,
                next_date.day,
                hh,
                mm,
                ss,
                tzinfo=tz,
            )
        return cand.timestamp()

    # stype == "weekly"
    if expr.lower() in ("", "weekly", "@weekly"):
        days_part, time_part = "mon", "09:00"
    elif "@" in expr:
        days_part, time_part = expr.split("@", 1)
    else:
        days_part, time_part = expr, "09:00"

    hh, mm, ss = _parse_hhmm(time_part, default_hhmm="09:00")
    weekdays: set[int] = set()
    for token in days_part.split(","):
        tok = token.strip().lower()
        if not tok:
            continue
        if tok not in _WEEKDAY_MAP:
            raise ScheduleParseError(f"Unknown weekday token {tok!r} in {expr!r}")
        weekdays.add(_WEEKDAY_MAP[tok])
    if not weekdays:
        raise ScheduleParseError(f"No weekdays specified in weekly schedule: {expr!r}")

    for offset in range(0, 8):
        target_date = (ref_dt + timedelta(days=offset)).date()
        if target_date.weekday() not in weekdays:
            continue
        cand = datetime(
            target_date.year,
            target_date.month,
            target_date.day,
            hh,
            mm,
            ss,
            tzinfo=tz,
        )
        if cand.timestamp() > now_ts:
            return cand.timestamp()
    raise ScheduleParseError(f"Could not compute weekly schedule from {expr!r}")


@dataclass(slots=True)
class RoutineRecord:
    """Persistent routine / reminder record stored in `automation.db`."""

    routine_id: str
    name: str
    kind: str
    schedule_type: str
    schedule_expr: str
    timezone: str = "local"
    enabled: bool = True
    one_shot: bool = False
    prompt: str = ""
    payload: dict[str, Any] = field(default_factory=dict)
    condition_type: str = ""
    condition_config: dict[str, Any] = field(default_factory=dict)
    next_run_at: float | None = None
    last_run_at: float | None = None
    last_status: str = "IDLE"
    last_error: str = ""
    last_summary: str = ""
    retry_count: int = 0
    max_retries: int = 2
    run_count: int = 0
    created_at: float = 0.0
    updated_at: float = 0.0

    def to_dict(self) -> dict[str, Any]:
        return {
            "routine_id": self.routine_id,
            "name": self.name,
            "kind": self.kind,
            "schedule_type": self.schedule_type,
            "schedule_expr": self.schedule_expr,
            "timezone": self.timezone,
            "enabled": self.enabled,
            "one_shot": self.one_shot,
            "prompt": self.prompt,
            "payload": dict(self.payload),
            "condition_type": self.condition_type,
            "condition_config": dict(self.condition_config),
            "next_run_at": self.next_run_at,
            "last_run_at": self.last_run_at,
            "last_status": self.last_status,
            "last_error": self.last_error,
            "last_summary": self.last_summary,
            "retry_count": self.retry_count,
            "max_retries": self.max_retries,
            "run_count": self.run_count,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
        }


@dataclass(slots=True)
class RoutineRunRecord:
    """Single historical execution row in `routine_runs`."""

    run_id: str
    routine_id: str
    routine_name: str
    started_at: float
    completed_at: float | None = None
    status: str = "RUNNING"
    summary: str = ""
    error: str = ""
    output: dict[str, Any] = field(default_factory=dict)
    approval_request_id: str = ""
    trigger_source: str = "timer"

    def to_dict(self) -> dict[str, Any]:
        return {
            "run_id": self.run_id,
            "routine_id": self.routine_id,
            "routine_name": self.routine_name,
            "started_at": self.started_at,
            "completed_at": self.completed_at,
            "status": self.status,
            "summary": self.summary,
            "error": self.error,
            "output": dict(self.output),
            "approval_request_id": self.approval_request_id,
            "trigger_source": self.trigger_source,
        }


class AutomationScheduler:
    """SQLite WAL authoritative scheduler for Sidr routines, reminders, and execution history."""

    def __init__(
        self,
        data_dir: Path | None = None,
        *,
        default_timezone: str = "local",
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.data_dir = (data_dir or default_data_dir()).expanduser()
        self.db_path = self.data_dir / "automation.db"
        self.default_timezone = (default_timezone or "local").strip() or "local"
        self.clock = clock or time.time
        self._lock = threading.RLock()
        self._init_db()

    def _connect(self) -> sqlite3.Connection:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(self.db_path, timeout=5.0, check_same_thread=False)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA synchronous=NORMAL")
        conn.execute("PRAGMA busy_timeout=5000")
        conn.execute("PRAGMA foreign_keys=ON")
        return conn

    def _init_db(self) -> None:
        with self._lock, self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS routines (
                    routine_id TEXT PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE,
                    kind TEXT NOT NULL,
                    schedule_type TEXT NOT NULL,
                    schedule_expr TEXT NOT NULL,
                    timezone TEXT NOT NULL DEFAULT 'local',
                    enabled INTEGER NOT NULL DEFAULT 1,
                    one_shot INTEGER NOT NULL DEFAULT 0,
                    prompt TEXT NOT NULL DEFAULT '',
                    payload_json TEXT NOT NULL DEFAULT '{}',
                    condition_type TEXT NOT NULL DEFAULT '',
                    condition_json TEXT NOT NULL DEFAULT '{}',
                    next_run_at REAL,
                    last_run_at REAL,
                    last_status TEXT NOT NULL DEFAULT 'IDLE',
                    last_error TEXT NOT NULL DEFAULT '',
                    last_summary TEXT NOT NULL DEFAULT '',
                    retry_count INTEGER NOT NULL DEFAULT 0,
                    max_retries INTEGER NOT NULL DEFAULT 2,
                    run_count INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_routines_due
                    ON routines (enabled, next_run_at);

                CREATE TABLE IF NOT EXISTS routine_runs (
                    run_id TEXT PRIMARY KEY,
                    routine_id TEXT NOT NULL,
                    routine_name TEXT NOT NULL,
                    started_at REAL NOT NULL,
                    completed_at REAL,
                    status TEXT NOT NULL,
                    summary TEXT NOT NULL DEFAULT '',
                    error TEXT NOT NULL DEFAULT '',
                    output_json TEXT NOT NULL DEFAULT '{}',
                    approval_request_id TEXT NOT NULL DEFAULT '',
                    trigger_source TEXT NOT NULL DEFAULT 'timer',
                    FOREIGN KEY (routine_id) REFERENCES routines(routine_id) ON DELETE CASCADE
                );
                CREATE INDEX IF NOT EXISTS idx_runs_routine_started
                    ON routine_runs (routine_id, started_at DESC);

                CREATE TABLE IF NOT EXISTS trigger_state (
                    key TEXT PRIMARY KEY,
                    value_json TEXT NOT NULL,
                    updated_at REAL NOT NULL
                );
                """
            )
            conn.execute(f"PRAGMA user_version = {AUTOMATION_DB_SCHEMA_VERSION}")
            conn.commit()

    def _row_to_routine(self, row: sqlite3.Row) -> RoutineRecord:
        try:
            payload = json.loads(str(row["payload_json"] or "{}"))
            if not isinstance(payload, dict):
                payload = {}
        except json.JSONDecodeError:
            payload = {}
        try:
            cond = json.loads(str(row["condition_json"] or "{}"))
            if not isinstance(cond, dict):
                cond = {}
        except json.JSONDecodeError:
            cond = {}
        return RoutineRecord(
            routine_id=str(row["routine_id"]),
            name=str(row["name"]),
            kind=str(row["kind"]),
            schedule_type=str(row["schedule_type"]),
            schedule_expr=str(row["schedule_expr"]),
            timezone=str(row["timezone"] or "local"),
            enabled=bool(int(row["enabled"])),
            one_shot=bool(int(row["one_shot"])),
            prompt=str(row["prompt"] or ""),
            payload=payload,
            condition_type=str(row["condition_type"] or ""),
            condition_config=cond,
            next_run_at=(float(row["next_run_at"]) if row["next_run_at"] is not None else None),
            last_run_at=(float(row["last_run_at"]) if row["last_run_at"] is not None else None),
            last_status=str(row["last_status"] or "IDLE"),
            last_error=str(row["last_error"] or ""),
            last_summary=str(row["last_summary"] or ""),
            retry_count=int(row["retry_count"] or 0),
            max_retries=int(row["max_retries"] if row["max_retries"] is not None else 2),
            run_count=int(row["run_count"] or 0),
            created_at=float(row["created_at"]),
            updated_at=float(row["updated_at"]),
        )

    def _row_to_run(self, row: sqlite3.Row) -> RoutineRunRecord:
        try:
            output = json.loads(str(row["output_json"] or "{}"))
            if not isinstance(output, dict):
                output = {}
        except json.JSONDecodeError:
            output = {}
        return RoutineRunRecord(
            run_id=str(row["run_id"]),
            routine_id=str(row["routine_id"]),
            routine_name=str(row["routine_name"]),
            started_at=float(row["started_at"]),
            completed_at=(float(row["completed_at"]) if row["completed_at"] is not None else None),
            status=str(row["status"]),
            summary=str(row["summary"] or ""),
            error=str(row["error"] or ""),
            output=output,
            approval_request_id=str(row["approval_request_id"] or ""),
            trigger_source=str(row["trigger_source"] or "timer"),
        )

    def add_routine(
        self,
        name: str,
        *,
        kind: str = "agent_prompt",
        schedule_type: str = "daily",
        schedule_expr: str = "08:00",
        timezone: str = "",
        prompt: str = "",
        payload: dict[str, Any] | None = None,
        condition_type: str = "",
        condition_config: dict[str, Any] | None = None,
        one_shot: bool | None = None,
        enabled: bool = True,
        max_retries: int = 2,
        now: float | None = None,
    ) -> RoutineRecord:
        clean_name = re.sub(r"[^a-zA-Z0-9._-]+", "-", (name or "").strip().lower()).strip("-")
        if not clean_name:
            raise ValueError("Routine name cannot be empty")
        norm_kind = (kind or "agent_prompt").strip().lower()
        if norm_kind not in VALID_ROUTINE_KINDS:
            raise ValueError(f"Unsupported routine kind {kind!r}; expected {VALID_ROUTINE_KINDS}")
        norm_stype = (schedule_type or "daily").strip().lower()
        if norm_stype not in VALID_SCHEDULE_TYPES:
            raise ValueError(
                f"Unsupported schedule_type {schedule_type!r}; expected {VALID_SCHEDULE_TYPES}"
            )

        tz = (timezone or self.default_timezone or "local").strip() or "local"
        resolve_timezone(tz)

        now_ts = float(now if now is not None else self.clock())
        is_one_shot = bool(one_shot) if one_shot is not None else (norm_stype == "at")
        next_run = (
            compute_next_run_at(norm_stype, schedule_expr, tz, after_ts=now_ts)
            if enabled
            else None
        )
        if norm_stype == "at" and next_run is None and enabled:
            next_run = compute_next_run_at("at", schedule_expr, tz, after_ts=now_ts)

        routine_id = f"rtn-{uuid.uuid4().hex[:10]}"
        payload_dict = dict(payload or {})
        cond_dict = dict(condition_config or {})

        with self._lock, self._connect() as conn:
            conn.execute(
                """
                INSERT INTO routines (
                    routine_id, name, kind, schedule_type, schedule_expr, timezone,
                    enabled, one_shot, prompt, payload_json, condition_type, condition_json,
                    next_run_at, last_run_at, last_status, last_error, last_summary,
                    retry_count, max_retries, run_count, created_at, updated_at
                ) VALUES (
                    ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                    NULL, 'IDLE', '', '', 0, ?, 0, ?, ?
                )
                """,
                (
                    routine_id,
                    clean_name,
                    norm_kind,
                    norm_stype,
                    schedule_expr.strip(),
                    tz,
                    1 if enabled else 0,
                    1 if is_one_shot else 0,
                    prompt.strip(),
                    json.dumps(payload_dict, ensure_ascii=False),
                    (condition_type or "").strip().lower(),
                    json.dumps(cond_dict, ensure_ascii=False),
                    next_run,
                    max(0, min(10, int(max_retries))),
                    now_ts,
                    now_ts,
                ),
            )
            conn.commit()
        created = self.get_routine(routine_id)
        assert created is not None
        return created

    def add_reminder(
        self,
        message: str,
        *,
        at: str = "+15m",
        name: str = "",
        timezone: str = "",
        notify: bool = True,
        enabled: bool = True,
        now: float | None = None,
    ) -> RoutineRecord:
        msg = (message or "").strip()
        if not msg:
            raise ValueError("Reminder message cannot be empty")
        slug = name.strip() or f"remind-{uuid.uuid4().hex[:6]}"
        return self.add_routine(
            slug,
            kind="reminder",
            schedule_type="at",
            schedule_expr=at,
            timezone=timezone,
            prompt=msg,
            payload={"message": msg, "notify": bool(notify)},
            one_shot=True,
            enabled=enabled,
            max_retries=1,
            now=now,
        )

    def get_routine(self, identifier: str) -> RoutineRecord | None:
        key = (identifier or "").strip()
        if not key:
            return None
        with self._lock, self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM routines WHERE routine_id = ? OR LOWER(name) = LOWER(?) LIMIT 1",
                (key, key),
            ).fetchone()
            return self._row_to_routine(row) if row is not None else None

    def list_routines(
        self,
        *,
        enabled_only: bool = False,
        kind: str = "",
        include_completed: bool = True,
    ) -> list[RoutineRecord]:
        clauses: list[str] = []
        params: list[Any] = []
        if enabled_only:
            clauses.append("enabled = 1")
        if kind.strip():
            clauses.append("kind = ?")
            params.append(kind.strip().lower())
        if not include_completed:
            clauses.append("NOT (one_shot = 1 AND last_status = 'COMPLETED' AND enabled = 0)")
        where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                f"SELECT * FROM routines {where_sql} "
                "ORDER BY COALESCE(next_run_at, 9e18) ASC, created_at ASC",
                tuple(params),
            ).fetchall()
            return [self._row_to_routine(r) for r in rows]

    def set_enabled(
        self,
        identifier: str,
        enabled: bool,
        *,
        now: float | None = None,
    ) -> RoutineRecord:
        rec = self.get_routine(identifier)
        if rec is None:
            raise KeyError(f"Unknown routine: {identifier}")
        now_ts = float(now if now is not None else self.clock())
        next_run = rec.next_run_at
        next_status = rec.last_status
        if enabled:
            if rec.schedule_type == "condition":
                next_run = None
            elif rec.schedule_type == "at":
                expired_done = (
                    next_run is not None
                    and rec.last_status in ("COMPLETED", "CANCELLED")
                    and next_run <= now_ts
                )
                if next_run is None or expired_done:
                    next_run = compute_next_run_at(
                        rec.schedule_type, rec.schedule_expr, rec.timezone, after_ts=now_ts
                    )
            else:
                if next_run is None or next_run <= now_ts:
                    next_run = compute_next_run_at(
                        rec.schedule_type,
                        rec.schedule_expr,
                        rec.timezone,
                        after_ts=now_ts,
                        last_run_at=rec.last_run_at,
                    )
            if next_status in ("CANCELLED", "PAUSED"):
                next_status = "IDLE"
        else:
            if next_status == "RUNNING":
                next_status = "PAUSED"
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                UPDATE routines
                SET enabled = ?, next_run_at = ?, last_status = ?, updated_at = ?
                WHERE routine_id = ?
                """,
                (1 if enabled else 0, next_run, next_status, now_ts, rec.routine_id),
            )
            conn.commit()
        updated = self.get_routine(rec.routine_id)
        assert updated is not None
        return updated

    def cancel_routine(self, identifier: str, *, reason: str = "Cancelled") -> RoutineRecord:
        rec = self.get_routine(identifier)
        if rec is None:
            raise KeyError(f"Unknown routine: {identifier}")
        now_ts = float(self.clock())
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                UPDATE routines
                SET enabled = 0, next_run_at = NULL, last_status = 'CANCELLED',
                    last_error = ?, updated_at = ?
                WHERE routine_id = ?
                """,
                (str(reason or "Cancelled"), now_ts, rec.routine_id),
            )
            conn.commit()
        updated = self.get_routine(rec.routine_id)
        assert updated is not None
        return updated

    def remove_routine(self, identifier: str) -> bool:
        rec = self.get_routine(identifier)
        if rec is None:
            return False
        with self._lock, self._connect() as conn:
            cur = conn.execute("DELETE FROM routines WHERE routine_id = ?", (rec.routine_id,))
            conn.commit()
            return cur.rowcount > 0

    def get_due_routines(self, now: float | None = None) -> list[RoutineRecord]:
        now_ts = float(now if now is not None else self.clock())
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM routines
                WHERE enabled = 1
                  AND next_run_at IS NOT NULL
                  AND next_run_at <= ?
                  AND last_status != 'RUNNING'
                ORDER BY next_run_at ASC
                """,
                (now_ts,),
            ).fetchall()
            return [self._row_to_routine(r) for r in rows]

    def list_condition_routines(self) -> list[RoutineRecord]:
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM routines
                WHERE enabled = 1
                  AND condition_type != ''
                  AND last_status != 'RUNNING'
                ORDER BY created_at ASC
                """
            ).fetchall()
            return [self._row_to_routine(r) for r in rows]

    def get_trigger_meta(self, key: str) -> dict[str, Any]:
        with self._lock, self._connect() as conn:
            row = conn.execute(
                "SELECT value_json FROM trigger_state WHERE key = ?", (key,)
            ).fetchone()
            if row is None:
                return {}
            try:
                parsed = json.loads(str(row["value_json"] or "{}"))
                return parsed if isinstance(parsed, dict) else {}
            except json.JSONDecodeError:
                return {}

    def set_trigger_meta(
        self, key: str, value: dict[str, Any], *, now: float | None = None
    ) -> None:
        now_ts = float(now if now is not None else self.clock())
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                INSERT INTO trigger_state (key, value_json, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json,
                                               updated_at = excluded.updated_at
                """,
                (key, json.dumps(value, ensure_ascii=False), now_ts),
            )
            conn.commit()

    def mark_running(
        self,
        routine_id: str,
        *,
        trigger_source: str = "timer",
        now: float | None = None,
    ) -> RoutineRunRecord:
        now_ts = float(now if now is not None else self.clock())
        rec = self.get_routine(routine_id)
        if rec is None:
            raise KeyError(f"Unknown routine: {routine_id}")
        run_id = f"run-{uuid.uuid4().hex[:12]}"
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                UPDATE routines
                SET last_status = 'RUNNING', last_error = '', updated_at = ?
                WHERE routine_id = ?
                """,
                (now_ts, rec.routine_id),
            )
            conn.execute(
                """
                INSERT INTO routine_runs (
                    run_id, routine_id, routine_name, started_at, completed_at,
                    status, summary, error, output_json, approval_request_id, trigger_source
                ) VALUES (?, ?, ?, ?, NULL, 'RUNNING', '', '', '{}', '', ?)
                """,
                (run_id, rec.routine_id, rec.name, now_ts, trigger_source),
            )
            conn.commit()
        return RoutineRunRecord(
            run_id=run_id,
            routine_id=rec.routine_id,
            routine_name=rec.name,
            started_at=now_ts,
            status="RUNNING",
            trigger_source=trigger_source,
        )

    def finish_run(
        self,
        routine_id: str,
        run_id: str,
        *,
        status: str,
        summary: str = "",
        error: str = "",
        output: dict[str, Any] | None = None,
        approval_request_id: str = "",
        advance_schedule: bool = True,
        now: float | None = None,
    ) -> RoutineRecord:
        rec = self.get_routine(routine_id)
        if rec is None:
            raise KeyError(f"Unknown routine: {routine_id}")
        norm_status = status.strip().upper()
        if norm_status not in VALID_ROUTINE_STATUSES:
            norm_status = "FAILED"
        now_ts = float(now if now is not None else self.clock())

        next_enabled = rec.enabled
        next_run_at = rec.next_run_at
        next_retry = rec.retry_count
        next_run_count = rec.run_count + 1

        if norm_status == "COMPLETED":
            next_retry = 0
            if rec.one_shot:
                next_enabled = False
                next_run_at = None
            elif advance_schedule and rec.schedule_type != "condition" and rec.enabled:
                next_run_at = compute_next_run_at(
                    rec.schedule_type,
                    rec.schedule_expr,
                    rec.timezone,
                    after_ts=now_ts,
                    last_run_at=now_ts,
                )
        elif norm_status == "FAILED":
            if advance_schedule and rec.enabled:
                next_retry = rec.retry_count + 1
                if rec.one_shot:
                    if next_retry <= rec.max_retries:
                        backoff = min(900.0, 60.0 * (2 ** max(0, next_retry - 1)))
                        next_run_at = now_ts + backoff
                    else:
                        next_enabled = False
                        next_run_at = None
                elif rec.schedule_type != "condition":
                    scheduled_next = compute_next_run_at(
                        rec.schedule_type,
                        rec.schedule_expr,
                        rec.timezone,
                        after_ts=now_ts,
                        last_run_at=now_ts,
                    )
                    if next_retry <= rec.max_retries and scheduled_next is not None:
                        backoff = min(900.0, 60.0 * (2 ** max(0, next_retry - 1)))
                        next_run_at = min(scheduled_next, now_ts + backoff)
                    else:
                        next_run_at = scheduled_next
        elif norm_status in ("BLOCKED", "AWAITING_APPROVAL"):
            # Do not burn retries or permanently disable; advance recurring schedule past `now`
            should_advance = (
                advance_schedule
                and not rec.one_shot
                and rec.schedule_type != "condition"
                and rec.enabled
            )
            if should_advance:
                next_run_at = compute_next_run_at(
                    rec.schedule_type,
                    rec.schedule_expr,
                    rec.timezone,
                    after_ts=now_ts,
                    last_run_at=now_ts,
                )
        elif norm_status == "CANCELLED":
            next_enabled = False
            next_run_at = None

        with self._lock, self._connect() as conn:
            conn.execute(
                """
                UPDATE routine_runs
                SET completed_at = ?, status = ?, summary = ?, error = ?,
                    output_json = ?, approval_request_id = ?
                WHERE run_id = ?
                """,
                (
                    now_ts,
                    norm_status,
                    summary,
                    error,
                    json.dumps(output or {}, ensure_ascii=False),
                    approval_request_id,
                    run_id,
                ),
            )
            conn.execute(
                """
                UPDATE routines
                SET enabled = ?, next_run_at = ?, last_run_at = ?, last_status = ?,
                    last_error = ?, last_summary = ?, retry_count = ?, run_count = ?, updated_at = ?
                WHERE routine_id = ?
                """,
                (
                    1 if next_enabled else 0,
                    next_run_at,
                    now_ts,
                    norm_status,
                    error,
                    summary,
                    next_retry,
                    next_run_count,
                    now_ts,
                    rec.routine_id,
                ),
            )
            conn.commit()
        updated = self.get_routine(rec.routine_id)
        assert updated is not None
        return updated

    def abort_active_on_emergency_stop(
        self, reason: str = "Halted by EmergencyStopLatch"
    ) -> list[RoutineRecord]:
        """Mark any currently RUNNING routines/runs as PAUSED cleanly on emergency stop."""
        return self._mark_running_paused(reason=reason)

    def recover_interrupted_runs(
        self, reason: str = "Interrupted by service restart"
    ) -> list[RoutineRecord]:
        """Reset any stale RUNNING routines/runs left over across restarts to PAUSED."""
        return self._mark_running_paused(reason=reason)

    def _mark_running_paused(self, *, reason: str) -> list[RoutineRecord]:
        now_ts = float(self.clock())
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                "SELECT routine_id FROM routines WHERE last_status = 'RUNNING'"
            ).fetchall()
            rids = [str(r["routine_id"]) for r in rows]
            if rids:
                conn.execute(
                    """
                    UPDATE routines
                    SET last_status = 'PAUSED', last_error = ?, updated_at = ?
                    WHERE last_status = 'RUNNING'
                    """,
                    (reason, now_ts),
                )
            conn.execute(
                """
                UPDATE routine_runs
                SET completed_at = ?, status = 'PAUSED', error = ?
                WHERE status = 'RUNNING'
                """,
                (now_ts, reason),
            )
            conn.commit()
        return [r for rid in rids if (r := self.get_routine(rid)) is not None]

    def list_history(
        self,
        routine_id: str = "",
        *,
        limit: int = 50,
    ) -> list[RoutineRunRecord]:
        cap = max(1, min(500, int(limit)))
        with self._lock, self._connect() as conn:
            if routine_id.strip():
                rec = self.get_routine(routine_id)
                target_id = rec.routine_id if rec is not None else routine_id.strip()
                rows = conn.execute(
                    """
                    SELECT * FROM routine_runs
                    WHERE routine_id = ?
                    ORDER BY started_at DESC
                    LIMIT ?
                    """,
                    (target_id, cap),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT * FROM routine_runs
                    ORDER BY started_at DESC
                    LIMIT ?
                    """,
                    (cap,),
                ).fetchall()
            return [self._row_to_run(r) for r in rows]
