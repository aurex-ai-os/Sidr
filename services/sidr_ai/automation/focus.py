"""Clean-room focus distraction monitor & gentle desktop nudge engine."""

from __future__ import annotations

import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import Any

from ..computer_use.portals import WindowInfo, get_active_window
from ..events import emit_event
from .routines import send_desktop_notification


@dataclass(slots=True)
class FocusCheckResult:
    """Evaluation snapshot from a single focus-session foreground check."""

    focused_goal: str
    active_class: str
    active_title: str
    distracted: bool
    matched_app: str = ""
    streak_count: int = 0
    nudged: bool = False

    def to_dict(self) -> dict[str, Any]:
        return {
            "focused_goal": self.focused_goal,
            "active_class": self.active_class,
            "active_title": self.active_title,
            "distracted": self.distracted,
            "matched_app": self.matched_app,
            "streak_count": self.streak_count,
            "nudged": self.nudged,
        }


class FocusGuard:
    """Monitors active window class/title against distraction list while a focus session runs."""

    def __init__(
        self,
        *,
        goal: str = "Deep Focus",
        distractions: Sequence[str] = (),
        nudge_cooldown_s: float = 120.0,
        streak_threshold: int = 2,
        clock: Callable[[], float] | None = None,
        window_reader: Callable[[], WindowInfo | None] | None = None,
    ) -> None:
        self.goal = goal.strip() or "Deep Focus"
        self.distractions = [d.strip().lower() for d in distractions if d and d.strip()]
        self.nudge_cooldown_s = max(5.0, float(nudge_cooldown_s))
        self.streak_threshold = max(1, int(streak_threshold))
        self._clock = clock or time.monotonic
        self._window_reader = window_reader or get_active_window
        self._streak = 0
        self._last_nudge_at = -1e9
        self.active = True

    def check_once(self, *, notify: bool = True, emit: bool = True) -> FocusCheckResult:
        """Inspect active window and nudge cleanly once distraction persists past threshold."""
        if not self.active or not self.distractions:
            return FocusCheckResult(
                focused_goal=self.goal,
                active_class="",
                active_title="",
                distracted=False,
            )

        win = self._window_reader()
        w_cls = (win.window_class if win else "").strip()
        w_title = (win.title if win else "").strip()
        haystack = f"{w_cls} {w_title}".lower()

        matched = ""
        for pat in self.distractions:
            if pat in haystack:
                matched = pat
                break

        if not matched:
            self._streak = 0
            return FocusCheckResult(
                focused_goal=self.goal,
                active_class=w_cls,
                active_title=w_title,
                distracted=False,
            )

        self._streak += 1
        now = float(self._clock())
        nudged = False
        if (
            self._streak >= self.streak_threshold
            and (now - self._last_nudge_at) >= self.nudge_cooldown_s
        ):
            self._last_nudge_at = now
            nudged = True
            msg = f"'{matched}' detected during focus block: {self.goal}"
            if emit:
                emit_event(
                    "focus.nudge",
                    goal=self.goal,
                    matched_app=matched,
                    window_class=w_cls,
                    window_title=w_title,
                    streak=self._streak,
                    message=msg,
                )
            if notify:
                send_desktop_notification(f"Focus Guard · {self.goal}", msg)

        return FocusCheckResult(
            focused_goal=self.goal,
            active_class=w_cls,
            active_title=w_title,
            distracted=True,
            matched_app=matched,
            streak_count=self._streak,
            nudged=nudged,
        )
