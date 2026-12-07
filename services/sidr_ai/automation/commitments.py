"""Clean-room natural commitment & follow-up detector hooking into AutomationScheduler."""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any

from .scheduler import AutomationScheduler, RoutineRecord

_COMMITMENT_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(
        r"\b(?:remind me to|don't forget to|remember to|need to|have to|i(?:'ll| will) )\s*"
        r"([^.!?\n;]{4,110})",
        re.I,
    ),
    re.compile(r"\b(?:todo|follow up on|schedule)\s*[:\-]?\s*([^.!?\n;]{4,110})", re.I),
)

_REL_DELTA_RE = re.compile(
    r"\bin\s+(\d+)\s*(min|mins|minute|minutes|hr|hrs|hour|hours|day|days)\b",
    re.I,
)
_TOMORROW_RE = re.compile(r"\btomorrow(?:\s+at\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?\b", re.I)
_TIME_OF_DAY_RE = re.compile(r"\bat\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b", re.I)


@dataclass(slots=True)
class DetectedCommitment:
    """Extracted promise or follow-up reminder candidate with optional resolved timestamp."""

    title: str
    raw_clause: str
    schedule_type: str  # "at" | "every"
    schedule_spec: str
    confidence: float


def _parse_due_iso(clause: str, now_dt: datetime) -> tuple[str, str]:
    m_rel = _REL_DELTA_RE.search(clause)
    if m_rel:
        val = max(1, int(m_rel.group(1)))
        unit = m_rel.group(2).lower()
        if unit.startswith("min"):
            due = now_dt + timedelta(minutes=val)
        elif unit.startswith(("hr", "hour")):
            due = now_dt + timedelta(hours=val)
        else:
            due = now_dt + timedelta(days=val)
        return ("at", due.isoformat())

    m_tom = _TOMORROW_RE.search(clause)
    if m_tom:
        hr = 9
        mn = 0
        if m_tom.group(1):
            hr = int(m_tom.group(1))
            mn = int(m_tom.group(2) or 0)
            ampm = (m_tom.group(3) or "").lower()
            if ampm == "pm" and hr < 12:
                hr += 12
            elif ampm == "am" and hr == 12:
                hr = 0
        target = (now_dt + timedelta(days=1)).replace(hour=hr, minute=mn, second=0, microsecond=0)
        return ("at", target.isoformat())

    m_tod = _TIME_OF_DAY_RE.search(clause)
    if m_tod:
        hr = int(m_tod.group(1))
        mn = int(m_tod.group(2) or 0)
        ampm = m_tod.group(3).lower()
        if ampm == "pm" and hr < 12:
            hr += 12
        elif ampm == "am" and hr == 12:
            hr = 0
        target = now_dt.replace(hour=hr, minute=mn, second=0, microsecond=0)
        if target <= now_dt:
            target += timedelta(days=1)
        return ("at", target.isoformat())

    # Default commitment check-in 2 hours from detection
    return ("at", (now_dt + timedelta(hours=2)).isoformat())


def detect_commitments(
    text: str,
    *,
    now: datetime | None = None,
    max_items: int = 4,
) -> list[DetectedCommitment]:
    """Scan conversation text for explicit user commitments or scheduled follow-ups."""
    src = (text or "").strip()
    if not src:
        return []
    now_dt = now or datetime.now(UTC)
    seen: set[str] = set()
    results: list[DetectedCommitment] = []

    for pat in _COMMITMENT_PATTERNS:
        for match in pat.finditer(src):
            clause = match.group(1).strip(" ,:-.")
            if len(clause) < 4:
                continue
            key = clause.lower()
            if key in seen:
                continue
            seen.add(key)
            sched_type, sched_spec = _parse_due_iso(clause, now_dt)
            clean_title = re.sub(
                r"\b(?:tomorrow|today|at \d{1,2}(?::\d{2})?\s*(?:am|pm)|"
                r"in \d+\s*(?:mins?|minutes?|hrs?|hours?|days?))\b",
                "",
                clause,
                flags=re.I,
            ).strip(" ,:-.")
            results.append(
                DetectedCommitment(
                    title=(clean_title or clause)[:100],
                    raw_clause=clause[:140],
                    schedule_type=sched_type,
                    schedule_spec=sched_spec,
                    confidence=0.82 if ("remind" in match.group(0).lower()) else 0.68,
                )
            )
            if len(results) >= max_items:
                return results
    return results


def schedule_commitments(
    text: str,
    *,
    scheduler: AutomationScheduler,
    now: datetime | None = None,
) -> list[RoutineRecord]:
    """Extract high-confidence commitments and persist them as reminder routines."""
    detected = detect_commitments(text, now=now)
    created: list[RoutineRecord] = []
    for item in detected:
        rec = scheduler.add_routine(
            name=item.title,
            kind="reminder",
            schedule_type=item.schedule_type,
            schedule_expr=item.schedule_spec,
            payload={"message": item.raw_clause, "source": "commitment_detector"},
        )
        created.append(rec)
    return created


def list_upcoming_commitments(
    scheduler: AutomationScheduler,
    *,
    limit: int = 8,
) -> list[dict[str, Any]]:
    """Return active reminder/commitment routines sorted by next trigger time."""
    routines = scheduler.list_routines()
    reminders = [
        r
        for r in routines
        if r.kind == "reminder" and r.enabled and r.last_status not in ("CANCELLED", "COMPLETED")
    ]
    reminders.sort(key=lambda r: float(r.next_run_at or 9e12))
    return [r.to_dict() for r in reminders[:limit]]
