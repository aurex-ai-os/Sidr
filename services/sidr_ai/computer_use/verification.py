"""Target-window verification, mid-sequence abort guards, and post-action checks."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import asdict, dataclass
from typing import Any

from sidr_ai.security.audit import EmergencyStopError

from .grounding import is_hands_off_window
from .portals import WindowInfo, get_active_window


@dataclass(slots=True)
class WindowTargetSpec:
    """Expected target window identity verified before and during input injection."""

    window_class: str = ""
    title_contains: str = ""
    address: str = ""

    @property
    def has_constraints(self) -> bool:
        return bool(
            self.window_class.strip() or self.title_contains.strip() or self.address.strip()
        )


@dataclass(slots=True)
class VerificationResult:
    """Before/during/after state comparison verifying safe desktop action completion."""

    ok: bool
    aborted: bool = False
    reason: str = ""
    before_window: dict[str, Any] | None = None
    after_window: dict[str, Any] | None = None
    window_changed: bool = False
    emergency_stopped: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def matches_target(win: WindowInfo | None, target: WindowTargetSpec | None) -> bool:
    """Return True if `win` satisfies all non-empty constraints in `target`."""
    if target is None or not target.has_constraints:
        return True
    if win is None:
        return False
    if target.address.strip() and win.address.strip().lower() != target.address.strip().lower():
        return False
    if target.window_class.strip():
        needle = target.window_class.strip().lower()
        if (
            needle != win.window_class.lower()
            and needle not in win.window_class.lower()
            and needle != win.initial_class.lower()
        ):
            return False
    return not (
        target.title_contains.strip()
        and target.title_contains.strip().lower() not in win.title.lower()
    )


def _same_window_identity(a: WindowInfo | None, b: WindowInfo | None) -> bool:
    if a is None and b is None:
        return True
    if a is None or b is None:
        return False
    if a.address and b.address:
        return a.address.lower() == b.address.lower()
    return (
        a.window_class.lower() == b.window_class.lower()
        and a.title == b.title
    )


def verify_and_execute_guarded(
    action_fn: Callable[[Callable[[], str | None]], dict[str, Any]],
    *,
    target: WindowTargetSpec | None = None,
    get_window_fn: Callable[[], WindowInfo | None] = get_active_window,
    emergency_check: Callable[[], bool] | None = None,
    allow_focus_change: bool = False,
) -> tuple[bool, dict[str, Any], VerificationResult]:
    """Enforce pre-target check, mid-sequence abort checks, and post-action verification.

    `action_fn` receives an `abort_reason_fn()` callback that returns `None` if safe to proceed,
    or a string reason (`emergency_stop_triggered` / `unexpected_window_change`) if the
    action must abort mid-sequence.
    """
    is_stopped = emergency_check or (lambda: False)
    if is_stopped():
        raise EmergencyStopError(
            "Desktop action halted by EmergencyStopLatch before execution."
        )

    before = get_window_fn()
    if (
        before is not None
        and not allow_focus_change
        and is_hands_off_window(before.window_class, before.title)
    ):
        ver = VerificationResult(
            ok=False,
            aborted=True,
            reason="hands_off_window",
            before_window=before.to_dict(),
        )
        return (
            False,
            {
                "ok": False,
                "blocked": True,
                "aborted": True,
                "error": (
                    f"BLOCKED: hands-off protected active window "
                    f"({before.window_class}: {before.title})."
                ),
            },
            ver,
        )
    if target is not None and target.has_constraints and not matches_target(before, target):
        ver = VerificationResult(
            ok=False,
            aborted=True,
            reason="target_window_mismatch",
            before_window=before.to_dict() if before is not None else None,
        )
        return (
            False,
            {
                "ok": False,
                "aborted": True,
                "error": "Target window verification failed before input injection.",
            },
            ver,
        )

    mid_abort_reason: str | None = None

    def _abort_check() -> str | None:
        nonlocal mid_abort_reason
        if is_stopped():
            mid_abort_reason = "emergency_stop_triggered"
            return mid_abort_reason
        if not allow_focus_change and before is not None:
            current = get_window_fn()
            if not _same_window_identity(before, current):
                mid_abort_reason = "unexpected_window_change"
                return mid_abort_reason
            if (
                target is not None
                and target.has_constraints
                and not matches_target(current, target)
            ):
                mid_abort_reason = "target_window_lost"
                return mid_abort_reason
        return None

    action_out = action_fn(_abort_check)
    after = get_window_fn()

    if is_stopped() or mid_abort_reason == "emergency_stop_triggered":
        ver = VerificationResult(
            ok=False,
            aborted=True,
            reason="emergency_stop_triggered",
            before_window=before.to_dict() if before is not None else None,
            after_window=after.to_dict() if after is not None else None,
            window_changed=not _same_window_identity(before, after),
            emergency_stopped=True,
        )
        return (
            False,
            {
                **action_out,
                "ok": False,
                "aborted": True,
                "stopped": True,
                "error": "Execution halted immediately by EmergencyStopLatch.",
            },
            ver,
        )

    changed = not _same_window_identity(before, after)
    if mid_abort_reason is not None or (not allow_focus_change and before is not None and changed):
        reason = mid_abort_reason or "unexpected_window_change"
        ver = VerificationResult(
            ok=False,
            aborted=True,
            reason=reason,
            before_window=before.to_dict() if before is not None else None,
            after_window=after.to_dict() if after is not None else None,
            window_changed=changed,
        )
        return (
            False,
            {
                **action_out,
                "ok": False,
                "aborted": True,
                "error": f"Desktop input sequence aborted ({reason}).",
            },
            ver,
        )

    ver = VerificationResult(
        ok=bool(action_out.get("ok", False)),
        aborted=False,
        reason="verified" if action_out.get("ok") else str(action_out.get("error", "failed")),
        before_window=before.to_dict() if before is not None else None,
        after_window=after.to_dict() if after is not None else None,
        window_changed=changed,
    )
    return (bool(action_out.get("ok", False)), action_out, ver)
