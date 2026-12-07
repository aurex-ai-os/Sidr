"""Persistent zero-idle-RAM automation, scheduler, triggers & built-in routines."""

from .commitments import (
    DetectedCommitment,
    detect_commitments,
    list_upcoming_commitments,
    schedule_commitments,
)
from .focus import FocusCheckResult, FocusGuard
from .routines import (
    RoutineExecutionResult,
    RoutineExecutor,
    TickReport,
    send_desktop_notification,
)
from .scheduler import (
    AUTOMATION_DB_SCHEMA_VERSION,
    VALID_ROUTINE_KINDS,
    VALID_ROUTINE_STATUSES,
    VALID_SCHEDULE_TYPES,
    AutomationScheduler,
    RoutineRecord,
    RoutineRunRecord,
    ScheduleParseError,
    compute_next_run_at,
    parse_at_timestamp,
    parse_duration_seconds,
    resolve_timezone,
)
from .triggers import (
    VALID_CONDITION_TYPES,
    SystemTriggerState,
    TriggerEvaluation,
    collect_system_trigger_state,
    evaluate_condition_trigger,
    mark_condition_fired,
    render_automation_units,
    sync_systemd_user_units,
)

__all__ = [
    "AUTOMATION_DB_SCHEMA_VERSION",
    "DetectedCommitment",
    "FocusCheckResult",
    "FocusGuard",
    "VALID_CONDITION_TYPES",
    "VALID_ROUTINE_KINDS",
    "VALID_ROUTINE_STATUSES",
    "VALID_SCHEDULE_TYPES",
    "AutomationScheduler",
    "RoutineExecutionResult",
    "RoutineExecutor",
    "RoutineRecord",
    "RoutineRunRecord",
    "ScheduleParseError",
    "SystemTriggerState",
    "TickReport",
    "TriggerEvaluation",
    "collect_system_trigger_state",
    "compute_next_run_at",
    "detect_commitments",
    "evaluate_condition_trigger",
    "list_upcoming_commitments",
    "mark_condition_fired",
    "parse_at_timestamp",
    "parse_duration_seconds",
    "render_automation_units",
    "resolve_timezone",
    "schedule_commitments",
    "send_desktop_notification",
    "sync_systemd_user_units",
]
