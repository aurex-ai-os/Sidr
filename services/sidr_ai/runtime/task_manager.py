"""SQLite-backed persistent TaskManager for background agents, checkpoints & restart recovery."""

from __future__ import annotations

import json
import sqlite3
import threading
import time
import uuid
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from enum import StrEnum
from pathlib import Path
from typing import Any

from ..security.broker import default_data_dir

TASK_DB_SCHEMA_VERSION = 1


class TaskState(StrEnum):
    """Full lifecycle states for Sidr background agent tasks."""

    REQUESTED = "REQUESTED"
    UNDERSTANDING = "UNDERSTANDING"
    PLANNING = "PLANNING"
    AWAITING_PLAN_APPROVAL = "AWAITING_PLAN_APPROVAL"
    RUNNING = "RUNNING"
    AWAITING_TOOL_APPROVAL = "AWAITING_TOOL_APPROVAL"
    PAUSED = "PAUSED"
    RETRYING = "RETRYING"
    VERIFYING = "VERIFYING"
    COMPLETED = "COMPLETED"
    FAILED = "FAILED"
    CANCELLED = "CANCELLED"


class StepStatus(StrEnum):
    """Execution states for individual TaskStep checkpoints."""

    PENDING = "PENDING"
    RUNNING = "RUNNING"
    AWAITING_APPROVAL = "AWAITING_APPROVAL"
    COMPLETED = "COMPLETED"
    FAILED = "FAILED"
    CANCELLED = "CANCELLED"


TERMINAL_TASK_STATES: frozenset[str] = frozenset(
    {
        TaskState.COMPLETED.value,
        TaskState.FAILED.value,
        TaskState.CANCELLED.value,
    }
)

ACTIVE_INFLIGHT_STATES: frozenset[str] = frozenset(
    {
        TaskState.UNDERSTANDING.value,
        TaskState.PLANNING.value,
        TaskState.RUNNING.value,
        TaskState.RETRYING.value,
        TaskState.VERIFYING.value,
    }
)

VALID_TASK_STATES: frozenset[str] = frozenset(s.value for s in TaskState)
VALID_STEP_STATUSES: frozenset[str] = frozenset(s.value for s in StepStatus)


@dataclass(slots=True)
class TaskStep:
    """Single ordered checkpoint step inside a background task."""

    step_id: str
    task_id: str
    step_index: int
    title: str
    specialist: str = "researcher"
    tool_hint: str = ""
    risk_tier: int = 0
    status: str = StepStatus.PENDING.value
    args: dict[str, Any] = field(default_factory=dict)
    destructive: bool = False
    result: str = ""
    error: str = ""
    attempts: int = 0
    created_at: float = 0.0
    updated_at: float = 0.0

    def to_dict(self) -> dict[str, Any]:
        return {
            "step_id": self.step_id,
            "task_id": self.task_id,
            "step_index": self.step_index,
            "title": self.title,
            "specialist": self.specialist,
            "tool_hint": self.tool_hint,
            "risk_tier": self.risk_tier,
            "status": self.status,
            "args": dict(self.args),
            "destructive": self.destructive,
            "result": self.result,
            "error": self.error,
            "attempts": self.attempts,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
        }


@dataclass(slots=True)
class TaskRecord:
    """Persistent background task record with ordered checkpoint steps."""

    task_id: str
    title: str
    goal: str
    status: str = TaskState.REQUESTED.value
    specialist: str = "auto"
    project_root: str = ""
    plan_approved: bool = False
    requires_plan_approval: bool = False
    current_step_index: int = 0
    error: str = ""
    summary: str = ""
    metadata: dict[str, Any] = field(default_factory=dict)
    steps: list[TaskStep] = field(default_factory=list)
    created_at: float = 0.0
    updated_at: float = 0.0
    started_at: float | None = None
    completed_at: float | None = None

    @property
    def completed_steps_count(self) -> int:
        return sum(1 for st in self.steps if st.status == StepStatus.COMPLETED.value)

    @property
    def total_steps_count(self) -> int:
        return len(self.steps)

    def to_dict(self) -> dict[str, Any]:
        return {
            "task_id": self.task_id,
            "title": self.title,
            "goal": self.goal,
            "status": self.status,
            "specialist": self.specialist,
            "project_root": self.project_root,
            "plan_approved": self.plan_approved,
            "requires_plan_approval": self.requires_plan_approval,
            "current_step_index": self.current_step_index,
            "completed_steps": self.completed_steps_count,
            "total_steps": self.total_steps_count,
            "error": self.error,
            "summary": self.summary,
            "metadata": dict(self.metadata),
            "steps": [s.to_dict() for s in self.steps],
            "created_at": self.created_at,
            "updated_at": self.updated_at,
            "started_at": self.started_at,
            "completed_at": self.completed_at,
        }


def _step_from_row(row: sqlite3.Row) -> TaskStep:
    raw_args = str(row["args_json"] or "{}")
    try:
        parsed_args = json.loads(raw_args)
        args = parsed_args if isinstance(parsed_args, dict) else {}
    except json.JSONDecodeError:
        args = {}
    return TaskStep(
        step_id=str(row["step_id"]),
        task_id=str(row["task_id"]),
        step_index=int(row["step_index"]),
        title=str(row["title"]),
        specialist=str(row["specialist"]),
        tool_hint=str(row["tool_hint"] or ""),
        risk_tier=int(row["risk_tier"]),
        status=str(row["status"]),
        args=args,
        destructive=bool(row["destructive"]),
        result=str(row["result"] or ""),
        error=str(row["error"] or ""),
        attempts=int(row["attempts"]),
        created_at=float(row["created_at"]),
        updated_at=float(row["updated_at"]),
    )


def _task_from_row(row: sqlite3.Row, steps: list[TaskStep]) -> TaskRecord:
    raw_meta = str(row["metadata_json"] or "{}")
    try:
        parsed_meta = json.loads(raw_meta)
        meta = parsed_meta if isinstance(parsed_meta, dict) else {}
    except json.JSONDecodeError:
        meta = {}
    started_raw = row["started_at"]
    completed_raw = row["completed_at"]
    return TaskRecord(
        task_id=str(row["task_id"]),
        title=str(row["title"]),
        goal=str(row["goal"]),
        status=str(row["status"]),
        specialist=str(row["specialist"]),
        project_root=str(row["project_root"] or ""),
        plan_approved=bool(row["plan_approved"]),
        requires_plan_approval=bool(row["requires_plan_approval"]),
        current_step_index=int(row["current_step_index"]),
        error=str(row["error"] or ""),
        summary=str(row["summary"] or ""),
        metadata=meta,
        steps=steps,
        created_at=float(row["created_at"]),
        updated_at=float(row["updated_at"]),
        started_at=float(started_raw) if started_raw is not None else None,
        completed_at=float(completed_raw) if completed_raw is not None else None,
    )


class TaskManager:
    """SQLite WAL-backed task lifecycle & step-checkpoint persistence manager."""

    def __init__(
        self,
        *,
        data_dir: Path | None = None,
        db_path: Path | None = None,
        clock: Callable[[], float] | None = None,
    ) -> None:
        resolved_dir = (data_dir or default_data_dir()).expanduser()
        self.data_dir = resolved_dir
        self.db_path = (db_path or (resolved_dir / "tasks.db")).expanduser()
        self.clock = clock or time.time
        self._lock = threading.RLock()
        self._ensure_schema()

    def _connect(self) -> sqlite3.Connection:
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(self.db_path), timeout=15.0, check_same_thread=False)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA foreign_keys=ON")
        conn.execute("PRAGMA busy_timeout=10000")
        return conn

    def _ensure_schema(self) -> None:
        with self._lock, self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS schema_meta (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS tasks (
                    task_id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    goal TEXT NOT NULL,
                    status TEXT NOT NULL,
                    specialist TEXT NOT NULL DEFAULT 'auto',
                    project_root TEXT NOT NULL DEFAULT '',
                    plan_approved INTEGER NOT NULL DEFAULT 0,
                    requires_plan_approval INTEGER NOT NULL DEFAULT 0,
                    current_step_index INTEGER NOT NULL DEFAULT 0,
                    error TEXT NOT NULL DEFAULT '',
                    summary TEXT NOT NULL DEFAULT '',
                    metadata_json TEXT NOT NULL DEFAULT '{}',
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    started_at REAL,
                    completed_at REAL
                );
                CREATE TABLE IF NOT EXISTS task_steps (
                    step_id TEXT PRIMARY KEY,
                    task_id TEXT NOT NULL,
                    step_index INTEGER NOT NULL,
                    title TEXT NOT NULL,
                    specialist TEXT NOT NULL DEFAULT 'researcher',
                    tool_hint TEXT NOT NULL DEFAULT '',
                    risk_tier INTEGER NOT NULL DEFAULT 0,
                    status TEXT NOT NULL DEFAULT 'PENDING',
                    args_json TEXT NOT NULL DEFAULT '{}',
                    destructive INTEGER NOT NULL DEFAULT 0,
                    result TEXT NOT NULL DEFAULT '',
                    error TEXT NOT NULL DEFAULT '',
                    attempts INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    FOREIGN KEY (task_id) REFERENCES tasks(task_id) ON DELETE CASCADE,
                    UNIQUE (task_id, step_index)
                );
                CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status, updated_at DESC);
                CREATE INDEX IF NOT EXISTS idx_steps_task_idx
                    ON task_steps(task_id, step_index ASC);
                """
            )
            conn.execute(
                "INSERT OR REPLACE INTO schema_meta(key, value) VALUES ('schema_version', ?)",
                (str(TASK_DB_SCHEMA_VERSION),),
            )
            conn.commit()

    def _load_steps(self, conn: sqlite3.Connection, task_id: str) -> list[TaskStep]:
        rows = conn.execute(
            "SELECT * FROM task_steps WHERE task_id = ? ORDER BY step_index ASC",
            (task_id,),
        ).fetchall()
        return [_step_from_row(r) for r in rows]

    def _get_task_locked(self, conn: sqlite3.Connection, task_id: str) -> TaskRecord | None:
        row = conn.execute("SELECT * FROM tasks WHERE task_id = ?", (task_id,)).fetchone()
        if row is None:
            return None
        steps = self._load_steps(conn, task_id)
        return _task_from_row(row, steps)

    def _require_task_locked(self, conn: sqlite3.Connection, task_id: str) -> TaskRecord:
        task = self._get_task_locked(conn, task_id)
        if task is None:
            raise KeyError(f"Unknown task_id: {task_id}")
        return task

    def create_task(
        self,
        goal: str,
        *,
        title: str = "",
        specialist: str = "auto",
        project_root: str = "",
        metadata: dict[str, Any] | None = None,
        steps: Sequence[TaskStep | dict[str, Any]] = (),
        requires_plan_approval: bool = False,
        plan_approved: bool = False,
        status: TaskState | str = TaskState.REQUESTED,
        task_id: str | None = None,
    ) -> TaskRecord:
        goal_clean = str(goal or "").strip()
        if not goal_clean:
            raise ValueError("Task goal must not be empty")
        st_str = str(status)
        if st_str not in VALID_TASK_STATES:
            raise ValueError(f"Invalid task status: {status}")

        tid = task_id or f"task-{uuid.uuid4().hex[:12]}"
        now = float(self.clock())
        clean_title = (title or goal_clean.splitlines()[0]).strip()[:72]
        meta_json = json.dumps(metadata or {}, ensure_ascii=False)

        with self._lock, self._connect() as conn:
            conn.execute(
                """
                INSERT INTO tasks (
                    task_id, title, goal, status, specialist, project_root,
                    plan_approved, requires_plan_approval, current_step_index,
                    error, summary, metadata_json, created_at, updated_at,
                    started_at, completed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, '', '', ?, ?, ?, NULL, NULL)
                """,
                (
                    tid,
                    clean_title,
                    goal_clean,
                    st_str,
                    str(specialist or "auto").strip().lower() or "auto",
                    str(project_root or "").strip(),
                    1 if plan_approved else 0,
                    1 if requires_plan_approval else 0,
                    meta_json,
                    now,
                    now,
                ),
            )
            if steps:
                self._replace_steps_locked(conn, tid, steps, now=now)
            conn.commit()
            rec = self._get_task_locked(conn, tid)
            assert rec is not None
            return rec

    def _replace_steps_locked(
        self,
        conn: sqlite3.Connection,
        task_id: str,
        steps: Sequence[TaskStep | dict[str, Any]],
        *,
        now: float,
    ) -> None:
        conn.execute("DELETE FROM task_steps WHERE task_id = ?", (task_id,))
        for idx, item in enumerate(steps):
            if isinstance(item, TaskStep):
                step_id = item.step_id or f"{task_id}-s{idx}"
                step_index = item.step_index
                title = item.title
                spec = item.specialist
                tool_hint = item.tool_hint
                risk_tier = int(item.risk_tier)
                st = item.status if item.status in VALID_STEP_STATUSES else StepStatus.PENDING.value
                args_dict = dict(item.args)
                destructive = bool(item.destructive)
                res_txt = item.result
                err_txt = item.error
                attempts = int(item.attempts)
            else:
                step_id = str(item.get("step_id") or f"{task_id}-s{idx}")
                step_index = int(item.get("step_index", idx))
                title = str(item.get("title") or f"Step {idx + 1}")
                spec = str(item.get("specialist") or "researcher")
                tool_hint = str(item.get("tool_hint") or "")
                risk_tier = int(item.get("risk_tier", 0))
                raw_st = str(item.get("status") or StepStatus.PENDING.value)
                st = raw_st if raw_st in VALID_STEP_STATUSES else StepStatus.PENDING.value
                raw_args = item.get("args")
                args_dict = dict(raw_args) if isinstance(raw_args, dict) else {}
                destructive = bool(item.get("destructive", False))
                res_txt = str(item.get("result") or "")
                err_txt = str(item.get("error") or "")
                attempts = int(item.get("attempts", 0))

            conn.execute(
                """
                INSERT INTO task_steps (
                    step_id, task_id, step_index, title, specialist, tool_hint,
                    risk_tier, status, args_json, destructive, result, error,
                    attempts, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    step_id,
                    task_id,
                    step_index,
                    title,
                    spec,
                    tool_hint,
                    risk_tier,
                    st,
                    json.dumps(args_dict, ensure_ascii=False),
                    1 if destructive else 0,
                    res_txt,
                    err_txt,
                    attempts,
                    now,
                    now,
                ),
            )

    def get_task(self, task_id: str) -> TaskRecord | None:
        with self._lock, self._connect() as conn:
            return self._get_task_locked(conn, task_id)

    def list_tasks(
        self, *, status: str | None = None, limit: int = 50
    ) -> list[TaskRecord]:
        lim = max(1, min(500, int(limit)))
        with self._lock, self._connect() as conn:
            if status:
                st_norm = status.strip().upper()
                rows = conn.execute(
                    "SELECT * FROM tasks WHERE status = ? ORDER BY updated_at DESC LIMIT ?",
                    (st_norm, lim),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM tasks ORDER BY updated_at DESC LIMIT ?",
                    (lim,),
                ).fetchall()
            return [_task_from_row(r, self._load_steps(conn, str(r["task_id"]))) for r in rows]

    def set_plan(
        self,
        task_id: str,
        steps: Sequence[TaskStep | dict[str, Any]],
        *,
        requires_plan_approval: bool = False,
        summary: str = "",
    ) -> TaskRecord:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            if task.status in TERMINAL_TASK_STATES:
                raise ValueError(f"Cannot set plan on terminal task {task_id} ({task.status})")
            self._replace_steps_locked(conn, task_id, steps, now=now)
            next_status = (
                TaskState.AWAITING_PLAN_APPROVAL.value
                if requires_plan_approval
                else TaskState.RUNNING.value
            )
            started = task.started_at if task.started_at is not None else (
                now if not requires_plan_approval else None
            )
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, requires_plan_approval = ?, plan_approved = ?,
                    current_step_index = 0, summary = COALESCE(NULLIF(?, ''), summary),
                    updated_at = ?, started_at = ?
                WHERE task_id = ?
                """,
                (
                    next_status,
                    1 if requires_plan_approval else 0,
                    0 if requires_plan_approval else 1,
                    summary,
                    now,
                    started,
                    task_id,
                ),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def approve_plan(self, task_id: str) -> TaskRecord:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            if task.status in TERMINAL_TASK_STATES:
                raise ValueError(f"Cannot approve plan on terminal task {task_id} ({task.status})")
            started = task.started_at if task.started_at is not None else now
            next_status = (
                TaskState.RUNNING.value
                if task.status == TaskState.AWAITING_PLAN_APPROVAL.value
                else task.status
            )
            conn.execute(
                """
                UPDATE tasks
                SET plan_approved = 1, status = ?, updated_at = ?, started_at = ?
                WHERE task_id = ?
                """,
                (next_status, now, started, task_id),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def transition_task(
        self,
        task_id: str,
        status: TaskState | str,
        *,
        error: str | None = None,
        summary: str | None = None,
        current_step_index: int | None = None,
        metadata_patch: dict[str, Any] | None = None,
    ) -> TaskRecord:
        st_str = str(status)
        if st_str not in VALID_TASK_STATES:
            raise ValueError(f"Invalid task status: {status}")
        now = float(self.clock())

        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            merged_meta = dict(task.metadata)
            if metadata_patch:
                merged_meta.update(metadata_patch)

            started = task.started_at
            if st_str == TaskState.RUNNING.value and started is None:
                started = now

            completed = task.completed_at
            if st_str in TERMINAL_TASK_STATES:
                completed = now
            elif st_str in (
                TaskState.RUNNING.value,
                TaskState.RETRYING.value,
                TaskState.PAUSED.value,
            ):
                completed = None

            conn.execute(
                """
                UPDATE tasks
                SET status = ?,
                    error = ?,
                    summary = ?,
                    current_step_index = ?,
                    metadata_json = ?,
                    updated_at = ?,
                    started_at = ?,
                    completed_at = ?
                WHERE task_id = ?
                """,
                (
                    st_str,
                    task.error if error is None else str(error),
                    task.summary if summary is None else str(summary),
                    (
                        task.current_step_index
                        if current_step_index is None
                        else int(current_step_index)
                    ),
                    json.dumps(merged_meta, ensure_ascii=False),
                    now,
                    started,
                    completed,
                    task_id,
                ),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def start_step(self, task_id: str, step_index: int) -> TaskStep:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            row = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            if row is None:
                raise KeyError(f"Unknown step {step_index} for task {task_id}")
            if str(row["status"]) == StepStatus.COMPLETED.value:
                raise ValueError(
                    f"Step {step_index} of task {task_id} is already COMPLETED; refusing re-run."
                )

            attempts = int(row["attempts"]) + 1
            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, attempts = ?, error = '', updated_at = ?
                WHERE task_id = ? AND step_index = ?
                """,
                (StepStatus.RUNNING.value, attempts, now, task_id, int(step_index)),
            )
            started = task.started_at if task.started_at is not None else now
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, current_step_index = ?, updated_at = ?, started_at = ?
                WHERE task_id = ?
                """,
                (TaskState.RUNNING.value, int(step_index), now, started, task_id),
            )
            conn.commit()
            refreshed = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            assert refreshed is not None
            return _step_from_row(refreshed)

    def complete_step(self, task_id: str, step_index: int, result: str) -> TaskStep:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            self._require_task_locked(conn, task_id)
            row = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            if row is None:
                raise KeyError(f"Unknown step {step_index} for task {task_id}")
            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, result = ?, error = '', updated_at = ?
                WHERE task_id = ? AND step_index = ?
                """,
                (StepStatus.COMPLETED.value, str(result or ""), now, task_id, int(step_index)),
            )
            conn.execute(
                "UPDATE tasks SET current_step_index = ?, updated_at = ? WHERE task_id = ?",
                (int(step_index) + 1, now, task_id),
            )
            conn.commit()
            refreshed = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            assert refreshed is not None
            return _step_from_row(refreshed)

    def fail_step(self, task_id: str, step_index: int, error: str) -> TaskStep:
        now = float(self.clock())
        err_msg = str(error or "Step failed")
        with self._lock, self._connect() as conn:
            self._require_task_locked(conn, task_id)
            row = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            if row is None:
                raise KeyError(f"Unknown step {step_index} for task {task_id}")
            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, error = ?, updated_at = ?
                WHERE task_id = ? AND step_index = ?
                """,
                (StepStatus.FAILED.value, err_msg, now, task_id, int(step_index)),
            )
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, current_step_index = ?, error = ?, updated_at = ?, completed_at = ?
                WHERE task_id = ?
                """,
                (TaskState.FAILED.value, int(step_index), err_msg, now, now, task_id),
            )
            conn.commit()
            refreshed = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            assert refreshed is not None
            return _step_from_row(refreshed)

    def mark_step_awaiting_approval(
        self, task_id: str, step_index: int, *, request_id: str = "", summary: str = ""
    ) -> TaskStep:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            row = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            if row is None:
                raise KeyError(f"Unknown step {step_index} for task {task_id}")
            meta = dict(task.metadata)
            if request_id:
                meta["pending_approval_request_id"] = request_id
            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, error = '', updated_at = ?
                WHERE task_id = ? AND step_index = ?
                """,
                (StepStatus.AWAITING_APPROVAL.value, now, task_id, int(step_index)),
            )
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, current_step_index = ?,
                    summary = COALESCE(NULLIF(?, ''), summary),
                    metadata_json = ?, updated_at = ?
                WHERE task_id = ?
                """,
                (
                    TaskState.AWAITING_TOOL_APPROVAL.value,
                    int(step_index),
                    summary,
                    json.dumps(meta, ensure_ascii=False),
                    now,
                    task_id,
                ),
            )
            conn.commit()
            refreshed = conn.execute(
                "SELECT * FROM task_steps WHERE task_id = ? AND step_index = ?",
                (task_id, int(step_index)),
            ).fetchone()
            assert refreshed is not None
            return _step_from_row(refreshed)

    def pause_task(self, task_id: str, *, reason: str = "") -> TaskRecord:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            if task.status in TERMINAL_TASK_STATES:
                raise ValueError(f"Cannot pause terminal task {task_id} ({task.status})")
            # Revert any in-flight RUNNING step to PENDING cleanly; keep COMPLETED steps intact
            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, updated_at = ?
                WHERE task_id = ? AND status = ?
                """,
                (StepStatus.PENDING.value, now, task_id, StepStatus.RUNNING.value),
            )
            next_idx = self._earliest_incomplete_index_locked(conn, task_id)
            meta = dict(task.metadata)
            meta["paused_from"] = task.status
            if reason:
                meta["pause_reason"] = reason
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, current_step_index = ?,
                    summary = COALESCE(NULLIF(?, ''), summary),
                    metadata_json = ?, updated_at = ?
                WHERE task_id = ?
                """,
                (
                    TaskState.PAUSED.value,
                    next_idx,
                    reason,
                    json.dumps(meta, ensure_ascii=False),
                    now,
                    task_id,
                ),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def resume_task(self, task_id: str) -> TaskRecord:
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            if task.status == TaskState.COMPLETED.value:
                raise ValueError(f"Task {task_id} is already COMPLETED")
            if task.status == TaskState.CANCELLED.value:
                raise ValueError(f"Task {task_id} was CANCELLED and cannot be resumed")
            if task.requires_plan_approval and not task.plan_approved:
                raise ValueError(
                    f"Task {task_id} awaits explicit plan approval before resuming"
                )
            next_idx = self._earliest_incomplete_index_locked(conn, task_id)
            next_status = (
                TaskState.RUNNING.value
                if task.steps
                else TaskState.PLANNING.value
            )
            started = task.started_at if task.started_at is not None else now
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, current_step_index = ?, error = '',
                    updated_at = ?, started_at = ?, completed_at = NULL
                WHERE task_id = ?
                """,
                (next_status, next_idx, now, started, task_id),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def cancel_task(self, task_id: str, *, reason: str = "Cancelled by user") -> TaskRecord:
        now = float(self.clock())
        clean_reason = str(reason or "Cancelled by user")
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            if task.status == TaskState.CANCELLED.value:
                return task
            if task.status == TaskState.COMPLETED.value:
                return task
            # Preserve COMPLETED step records; cancel all non-terminal steps
            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, error = CASE WHEN status = ? THEN ? ELSE error END, updated_at = ?
                WHERE task_id = ? AND status NOT IN (?, ?)
                """,
                (
                    StepStatus.CANCELLED.value,
                    StepStatus.RUNNING.value,
                    clean_reason,
                    now,
                    task_id,
                    StepStatus.COMPLETED.value,
                    StepStatus.FAILED.value,
                ),
            )
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, error = ?, updated_at = ?, completed_at = ?
                WHERE task_id = ?
                """,
                (TaskState.CANCELLED.value, clean_reason, now, now, task_id),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def retry_failed_step(
        self, task_id: str, step_index: int | None = None
    ) -> TaskRecord:
        """Reset only the failed step to PENDING/RETRYING without repeating completed steps."""
        now = float(self.clock())
        with self._lock, self._connect() as conn:
            task = self._require_task_locked(conn, task_id)
            if task.status in (TaskState.COMPLETED.value, TaskState.CANCELLED.value):
                raise ValueError(f"Cannot retry step on {task.status} task {task_id}")

            target_step: TaskStep | None = None
            if step_index is not None:
                for st in task.steps:
                    if st.step_index == int(step_index):
                        target_step = st
                        break
                if target_step is None:
                    raise KeyError(f"Step {step_index} not found on task {task_id}")
                if target_step.status == StepStatus.COMPLETED.value:
                    raise ValueError(
                        f"Refusing to re-run already COMPLETED step {step_index} on task {task_id}"
                    )
                if target_step.status != StepStatus.FAILED.value:
                    raise ValueError(
                        f"Step {step_index} is {target_step.status}, not FAILED"
                    )
            else:
                for st in task.steps:
                    if st.status == StepStatus.FAILED.value:
                        target_step = st
                        break
                if target_step is None:
                    raise ValueError(f"No FAILED step found on task {task_id}")

            conn.execute(
                """
                UPDATE task_steps
                SET status = ?, error = '', updated_at = ?
                WHERE task_id = ? AND step_index = ?
                """,
                (StepStatus.PENDING.value, now, task_id, target_step.step_index),
            )
            conn.execute(
                """
                UPDATE tasks
                SET status = ?, current_step_index = ?, error = '',
                    updated_at = ?, completed_at = NULL
                WHERE task_id = ?
                """,
                (TaskState.RETRYING.value, target_step.step_index, now, task_id),
            )
            conn.commit()
            updated = self._get_task_locked(conn, task_id)
            assert updated is not None
            return updated

    def recover_interrupted_tasks(self) -> list[TaskRecord]:
        """Recover in-flight tasks after crash/restart without repeating completed steps."""
        now = float(self.clock())
        recovered: list[TaskRecord] = []

        with self._lock, self._connect() as conn:
            rows = conn.execute(
                """
                SELECT DISTINCT t.*
                FROM tasks t
                LEFT JOIN task_steps s ON s.task_id = t.task_id
                WHERE t.status IN (?, ?, ?, ?, ?)
                   OR (t.status NOT IN (?, ?, ?) AND s.status = ?)
                ORDER BY t.updated_at ASC
                """,
                (
                    TaskState.UNDERSTANDING.value,
                    TaskState.PLANNING.value,
                    TaskState.RUNNING.value,
                    TaskState.RETRYING.value,
                    TaskState.VERIFYING.value,
                    TaskState.COMPLETED.value,
                    TaskState.FAILED.value,
                    TaskState.CANCELLED.value,
                    StepStatus.RUNNING.value,
                ),
            ).fetchall()

            for row in rows:
                tid = str(row["task_id"])
                prev_status = str(row["status"])
                conn.execute(
                    """
                    UPDATE task_steps
                    SET status = ?, updated_at = ?
                    WHERE task_id = ? AND status = ?
                    """,
                    (StepStatus.PENDING.value, now, tid, StepStatus.RUNNING.value),
                )
                next_idx = self._earliest_incomplete_index_locked(conn, tid)
                raw_meta = str(row["metadata_json"] or "{}")
                try:
                    meta_obj = json.loads(raw_meta)
                    meta = meta_obj if isinstance(meta_obj, dict) else {}
                except json.JSONDecodeError:
                    meta = {}
                meta["recovered_from"] = prev_status
                meta["recovered_at"] = now
                summary = f"Recovered from {prev_status}; resume ready at step {next_idx}"
                conn.execute(
                    """
                    UPDATE tasks
                    SET status = ?, current_step_index = ?, summary = ?,
                        metadata_json = ?, updated_at = ?
                    WHERE task_id = ?
                    """,
                    (
                        TaskState.PAUSED.value,
                        next_idx,
                        summary,
                        json.dumps(meta, ensure_ascii=False),
                        now,
                        tid,
                    ),
                )

            conn.commit()
            for row in rows:
                rec = self._get_task_locked(conn, str(row["task_id"]))
                if rec is not None:
                    recovered.append(rec)

        return recovered

    def _earliest_incomplete_index_locked(
        self, conn: sqlite3.Connection, task_id: str
    ) -> int:
        steps = self._load_steps(conn, task_id)
        for st in steps:
            if st.status != StepStatus.COMPLETED.value:
                return st.step_index
        return len(steps)
