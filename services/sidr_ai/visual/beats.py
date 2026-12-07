"""Clean-room visual choreography, 22 screen marks, 7 action steps & incremental edit ops."""

from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

MARK_KINDS: tuple[str, ...] = (
    "ring",
    "box",
    "arrow",
    "crosshair",
    "underline",
    "highlight",
    "step",
    "line",
    "dim",
    "callout",
    "sketch",
    "freehand",
    "spot",
    "pulse",
    "badge",
    "bracket",
    "wipe",
    "tag",
    "path",
    "dot",
    "wave",
    "beam",
)

DrawMarkKind = Literal[
    "ring",
    "box",
    "arrow",
    "crosshair",
    "underline",
    "highlight",
    "step",
    "line",
    "dim",
    "callout",
    "sketch",
    "freehand",
    "spot",
    "pulse",
    "badge",
    "bracket",
    "wipe",
    "tag",
    "path",
    "dot",
    "wave",
    "beam",
]

DrawActionKind = Literal[
    "wait",
    "click",
    "hotkey",
    "type",
    "hover",
    "scroll",
    "notice",
]

ColorRole = Literal["accent", "info", "good", "warn", "critical"]


class _ChoreoModel(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class ScreenMark(_ChoreoModel):
    """Normalized [0..1] overlay mark compatible with Quickshell ScreenAnnotationOverlay."""

    id: str = Field(default="p1", min_length=1, max_length=32)
    kind: DrawMarkKind = "box"
    x: float = Field(default=0.5, ge=0.0, le=1.0)
    y: float = Field(default=0.5, ge=0.0, le=1.0)
    w: float = Field(default=0.12, ge=0.0, le=1.0)
    h: float = Field(default=0.08, ge=0.0, le=1.0)
    x2: float | None = Field(default=None, ge=0.0, le=1.0)
    y2: float | None = Field(default=None, ge=0.0, le=1.0)
    label: str = Field(default="", max_length=120)
    note: str = Field(default="", max_length=240)
    color_role: ColorRole = "accent"
    step_num: int | None = Field(default=None, ge=1, le=99)
    beat_ms: int = Field(default=320, ge=0, le=30000)
    points: list[tuple[float, float]] = Field(default_factory=list, max_length=128)
    target_control: str = Field(default="", max_length=120)

    def to_overlay_region(self) -> dict[str, Any]:
        """Serialize into flat region dictionary consumed by `ScreenAnnotationOverlay.qml`."""
        sev_map = {
            "accent": "info",
            "info": "info",
            "good": "good",
            "warn": "warn",
            "critical": "critical",
        }
        out: dict[str, Any] = {
            "id": self.id,
            "kind": self.kind,
            "x": round(self.x, 4),
            "y": round(self.y, 4),
            "width": round(max(0.01, self.w), 4),
            "height": round(max(0.01, self.h), 4),
            "label": self.label or self.id,
            "note": self.note,
            "severity": sev_map.get(self.color_role, "info"),
            "color_role": self.color_role,
            "beat_ms": self.beat_ms,
        }
        if self.x2 is not None and self.y2 is not None:
            out["x2"] = round(self.x2, 4)
            out["y2"] = round(self.y2, 4)
        if self.step_num is not None:
            out["step_num"] = self.step_num
        if self.points:
            out["points"] = [[round(px, 4), round(py, 4)] for px, py in self.points]
        if self.target_control:
            out["target_control"] = self.target_control
        return out


class DrawAction(_ChoreoModel):
    """Interactive walkthrough cue attached to a choreography beat."""

    kind: DrawActionKind = "notice"
    label: str = Field(default="", max_length=120)
    x: float | None = Field(default=None, ge=0.0, le=1.0)
    y: float | None = Field(default=None, ge=0.0, le=1.0)
    keys: str = Field(default="", max_length=64)
    text: str = Field(default="", max_length=240)
    ms: int = Field(default=0, ge=0, le=60000)


class DrawEditOp(_ChoreoModel):
    """Incremental mutation referencing existing mark IDs (`p1`, `p2`, ...)."""

    op: Literal["add", "update", "remove", "clear"]
    mark_id: str = Field(default="", max_length=32)
    mark: ScreenMark | None = None
    patch: dict[str, Any] = Field(default_factory=dict)

    @model_validator(mode="after")
    def _check_op_fields(self) -> DrawEditOp:
        if self.op == "add" and self.mark is None:
            raise ValueError("DrawEditOp(op='add') requires `mark`")
        if self.op in ("update", "remove") and not self.mark_id:
            raise ValueError(f"DrawEditOp(op='{self.op}') requires `mark_id`")
        return self


class DrawBeat(_ChoreoModel):
    """Single timed beat in a multi-step visual explanation or guided walkthrough."""

    beat_id: str = Field(default="b1", min_length=1, max_length=32)
    pause_ms: int = Field(default=600, ge=0, le=60000)
    narration: str = Field(default="", max_length=400)
    wait_for_user: bool = False
    persist: bool = False
    marks: list[ScreenMark] = Field(default_factory=list, max_length=32)
    edits: list[DrawEditOp] = Field(default_factory=list, max_length=32)
    actions: list[DrawAction] = Field(default_factory=list, max_length=12)


def apply_edit_ops(
    existing: list[ScreenMark],
    ops: list[DrawEditOp],
) -> list[ScreenMark]:
    """Return a new ordered mark list after applying `ops` cleanly without mutating `existing`."""
    current: list[ScreenMark] = [m.model_copy(deep=True) for m in existing]
    for op in ops:
        if op.op == "clear":
            current.clear()
        elif op.op == "remove":
            current = [m for m in current if m.id != op.mark_id]
        elif op.op == "add" and op.mark is not None:
            current = [m for m in current if m.id != op.mark.id]
            current.append(op.mark.model_copy(deep=True))
        elif op.op == "update":
            updated: list[ScreenMark] = []
            for m in current:
                if m.id == op.mark_id:
                    merged = {**m.model_dump(), **op.patch}
                    updated.append(ScreenMark.model_validate(merged))
                else:
                    updated.append(m)
            current = updated
    return current


class DrawChoreography(_ChoreoModel):
    """Complete multi-beat annotation script ready for IPC emission to ScreenAnnotationOverlay."""

    scene_id: str = Field(default="scene-1", min_length=1, max_length=64)
    title: str = Field(default="Screen Walkthrough", min_length=1, max_length=160)
    beats: list[DrawBeat] = Field(default_factory=list, max_length=24)
    keep_marks: bool = False

    def compile_timeline(self) -> list[dict[str, Any]]:
        """Resolve progressive beats & incremental edits into timestamped overlay frames."""
        frames: list[dict[str, Any]] = []
        active: list[ScreenMark] = []
        offset_ms = 0
        for idx, beat in enumerate(self.beats):
            if beat.edits:
                active = apply_edit_ops(active, beat.edits)
            if beat.marks:
                if beat.persist or beat.edits:
                    existing_ids = {m.id for m in active}
                    for mk in beat.marks:
                        if mk.id in existing_ids:
                            active = [
                                mk.model_copy(deep=True) if x.id == mk.id else x for x in active
                            ]
                        else:
                            active.append(mk.model_copy(deep=True))
                else:
                    active = [m.model_copy(deep=True) for m in beat.marks]
            frames.append(
                {
                    "beat_index": idx,
                    "beat_id": beat.beat_id,
                    "at_ms": offset_ms,
                    "pause_ms": beat.pause_ms,
                    "wait_for_user": beat.wait_for_user,
                    "narration": beat.narration,
                    "marks": [m.to_overlay_region() for m in active],
                    "actions": [a.model_dump() for a in beat.actions],
                }
            )
            offset_ms += beat.pause_ms
        return frames

    def final_marks(self) -> list[dict[str, Any]]:
        """Return serialized marks from the final beat (or empty if no beats)."""
        timeline = self.compile_timeline()
        if not timeline:
            return []
        marks: list[dict[str, Any]] = timeline[-1]["marks"]
        return marks

    def to_ipc_payload(self, *, active: bool = True) -> dict[str, Any]:
        """Build Quickshell IPC payload driving `ScreenAnnotationOverlay.qml`."""
        timeline = self.compile_timeline()
        regions = timeline[-1]["marks"] if timeline else []
        actions = timeline[-1]["actions"] if timeline else []
        wait_user = bool(timeline[-1]["wait_for_user"]) if timeline else False
        return {
            "type": "screen.annotation",
            "active": active,
            "scene_id": self.scene_id,
            "title": self.title,
            "keep_marks": self.keep_marks,
            "wait_for_user": wait_user,
            "regions": regions,
            "actions": actions,
            "timeline": timeline,
        }
