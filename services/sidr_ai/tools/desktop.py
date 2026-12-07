"""Registered Wayland/Hyprland computer-use tools and risk classifiers."""

from __future__ import annotations

import json
import shutil
import subprocess
import time
from collections.abc import Iterator
from contextlib import contextmanager
from typing import Any

from ai_shell.config import ActionTier, ComputerUseConfig
from sidr_ai.computer_use.atspi_tree import query_atspi_controls
from sidr_ai.computer_use.capture import capture_screen
from sidr_ai.computer_use.grounding import (
    is_hands_off_window,
    is_risky_click_label,
    norm1000_to_px,
    rematch_control,
    snap_to_control,
)
from sidr_ai.computer_use.input_control import perform_input_action, perform_window_action
from sidr_ai.computer_use.ocr import ocr_screen_capture
from sidr_ai.computer_use.portals import collect_desktop_context
from sidr_ai.computer_use.vision import analyze_screenshot
from sidr_ai.computer_use.zen_tabs import read_zen_firefox_tabs
from sidr_ai.security.redaction import redact_secrets
from sidr_ai.visual.beats import DrawBeat, DrawChoreography, ScreenMark

from .schemas import (
    ActInAppArgs,
    AnalyzeScreenArgs,
    CaptureScreenArgs,
    DesktopContextArgs,
    DesktopInputActionArgs,
    DesktopWindowActionArgs,
    DrawOnScreenArgs,
    OcrScreenArgs,
    SeePhotoArgs,
    ToolExecutionContext,
    ToolSpec,
)


def _cu_config(ctx: ToolExecutionContext) -> ComputerUseConfig:
    return ctx.computer_use_config if ctx.computer_use_config is not None else ComputerUseConfig()


@contextmanager
def _active_computer_use_session(
    ctx: ToolExecutionContext,
    *,
    tool_name: str,
    mode: str,
    summary: str,
) -> Iterator[dict[str, Any]]:
    state: dict[str, Any] = {"ok": True, "reason": "completed"}
    if ctx.emit_event is not None:
        ctx.emit_event(
            "computer_use.active",
            tool=tool_name,
            mode=mode,
            summary=summary,
        )
    try:
        yield state
    except Exception as exc:
        state["ok"] = False
        state["reason"] = str(exc)
        raise
    finally:
        if ctx.emit_event is not None:
            ctx.emit_event(
                "computer_use.stopped",
                tool=tool_name,
                mode=mode,
                ok=bool(state.get("ok", True)),
                reason=str(state.get("reason", "completed")),
            )


def _classify_capture_tier(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    del ctx
    mode = str(args.get("mode", "region")).lower()
    if mode == "screen":
        return ActionTier.IMPACTFUL
    return ActionTier.REVERSIBLE


def _classify_ocr_tier(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    del ctx
    mode = str(args.get("mode", "region")).lower()
    if mode == "screen":
        return ActionTier.IMPACTFUL
    return ActionTier.REVERSIBLE


def _classify_analyze_tier(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    caps = ctx.model_capabilities
    is_cloud = bool(args.get("allow_cloud")) or (caps is not None and not caps.is_local)
    if is_cloud or str(args.get("mode", "region")).lower() == "screen":
        return ActionTier.IMPACTFUL
    return ActionTier.REVERSIBLE


def _classify_window_action_tier(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    del ctx
    action = str(args.get("action", "focus")).lower()
    if action in ("focus", "workspace"):
        return ActionTier.REVERSIBLE
    return ActionTier.IMPACTFUL


def _classify_input_action_tier(args: dict[str, Any], ctx: ToolExecutionContext) -> ActionTier:
    del args, ctx
    return ActionTier.IMPACTFUL


def _desktop_context_handler(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    cu = _cu_config(ctx)
    if not cu.enabled:
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: computer_use is disabled (computer_use.enabled=false).",
        }
    payload = collect_desktop_context(
        include_windows=bool(args.get("include_windows", True)),
        include_workspaces=bool(args.get("include_workspaces", True)),
        include_capabilities=bool(args.get("include_capabilities", False)),
    )
    tabs = read_zen_firefox_tabs(max_tabs=12)
    if tabs:
        payload["browser_tabs"] = tabs
    return {
        "ok": True,
        "output": json.dumps(payload, ensure_ascii=False),
        "data": payload,
    }


def _capture_screen_handler(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    cu = _cu_config(ctx)
    if not cu.enabled:
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: computer_use is disabled (computer_use.enabled=false).",
        }
    mode = str(args.get("mode", "region"))
    with _active_computer_use_session(
        ctx,
        tool_name="capture_screen",
        mode=mode,
        summary=f"Capturing screen ({mode})",
    ) as session_state:
        res, _ = capture_screen(
            mode=mode,  # type: ignore[arg-type]
            geometry=str(args.get("geometry", "")),
            window_target=str(args.get("window_target", "")),
            retain_screenshots=cu.retain_screenshots,
            data_dir=ctx.data_dir,
        )
        session_state["ok"] = res.ok
        session_state["reason"] = "completed" if res.ok else (res.error or "capture_failed")
    return {
        "ok": res.ok,
        "backend": res.backend,
        "output": json.dumps(res.to_dict(), ensure_ascii=False),
        "data": res.to_dict(),
    }


def _ocr_screen_handler(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cu = _cu_config(ctx)
    if not cu.enabled:
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: computer_use is disabled (computer_use.enabled=false).",
        }
    mode = str(args.get("mode", "region"))
    with _active_computer_use_session(
        ctx,
        tool_name="ocr_screen",
        mode=mode,
        summary=f"Local OCR ({mode})",
    ) as session_state:
        res = ocr_screen_capture(
            mode=mode,  # type: ignore[arg-type]
            geometry=str(args.get("geometry", "")),
            window_target=str(args.get("window_target", "")),
            lang=str(args.get("language", "eng")),
            retain_screenshots=cu.retain_screenshots,
            data_dir=ctx.data_dir,
            extra_secrets=ctx.extra_secrets,
        )
        session_state["ok"] = res.ok
        session_state["reason"] = "completed" if res.ok else (res.error or "ocr_failed")
    return {
        "ok": res.ok,
        "backend": res.backend,
        "output": res.text if res.ok else res.error,
        "data": res.to_dict(),
    }


def _analyze_screen_handler(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    cu = _cu_config(ctx)
    mode = str(args.get("mode", "region"))
    allow_cloud = bool(args.get("allow_cloud", False)) or bool(ctx.preapproved)
    with _active_computer_use_session(
        ctx,
        tool_name="analyze_screen",
        mode=mode,
        summary=f"Vision analysis ({mode})",
    ) as session_state:
        res = analyze_screenshot(
            prompt=str(args.get("prompt", "")),
            capabilities=ctx.model_capabilities,
            local_only=ctx.local_only,
            allow_cloud_vision=cu.allow_cloud_vision,
            computer_use_enabled=cu.enabled,
            user_consent=allow_cloud,
            mode=mode,  # type: ignore[arg-type]
            geometry=str(args.get("geometry", "")),
            window_target=str(args.get("window_target", "")),
            retain_screenshots=cu.retain_screenshots,
            data_dir=ctx.data_dir,
            extra_secrets=ctx.extra_secrets,
        )
        session_state["ok"] = res.ok
        session_state["reason"] = "completed" if res.ok else (res.reason or res.error)
    return {
        "ok": res.ok,
        "blocked": res.blocked,
        "backend": res.capture_backend,
        "output": res.summary if res.ok else res.error,
        "data": res.to_dict(),
    }


def _desktop_window_action_handler(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    cu = _cu_config(ctx)
    if not cu.enabled:
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: computer_use is disabled (computer_use.enabled=false).",
        }
    action = str(args.get("action", "focus"))
    with _active_computer_use_session(
        ctx,
        tool_name="desktop_window_action",
        mode=action,
        summary=f"Window action ({action})",
    ) as session_state:
        res = perform_window_action(
            action=action,  # type: ignore[arg-type]
            target=str(args.get("target", "")),
            workspace=str(args.get("workspace", "")),
            x=int(args.get("x", 0)),
            y=int(args.get("y", 0)),
            width=int(args.get("width", 0)),
            height=int(args.get("height", 0)),
            emergency_check=ctx.is_emergency_stopped,
        )
        session_state["ok"] = bool(res.get("ok"))
        session_state["reason"] = "completed" if res.get("ok") else str(res.get("error", "failed"))
    return {
        "ok": bool(res.get("ok")),
        "backend": str(res.get("backend", "hyprctl")),
        "output": json.dumps(res, ensure_ascii=False),
        "data": res,
    }


def _desktop_input_action_handler(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    cu = _cu_config(ctx)
    if not cu.enabled:
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: computer_use is disabled (computer_use.enabled=false).",
        }
    if not cu.allow_input_control:
        return {
            "ok": False,
            "blocked": True,
            "output": (
                "BLOCKED: desktop input injection is disabled "
                "(computer_use.allow_input_control=false)."
            ),
        }
    action = str(args.get("action", "click"))
    with _active_computer_use_session(
        ctx,
        tool_name="desktop_input_action",
        mode=action,
        summary=f"Desktop input ({action})",
    ) as session_state:
        res = perform_input_action(
            action=action,  # type: ignore[arg-type]
            x=args.get("x"),
            y=args.get("y"),
            x2=args.get("x2"),
            y2=args.get("y2"),
            text=str(args.get("text", "")),
            key=str(args.get("key", "")),
            scroll_delta=int(args.get("scroll_delta", 0)),
            target_class=str(args.get("target_class", "")),
            target_title=str(args.get("target_title", "")),
            target_address=str(args.get("target_address", "")),
            control_label=str(args.get("control_label", "")),
            allow_risky=bool(args.get("allow_risky", False)) or bool(ctx.preapproved),
            emergency_check=ctx.is_emergency_stopped,
        )
        session_state["ok"] = bool(res.get("ok"))
        session_state["reason"] = "completed" if res.get("ok") else str(res.get("error", "failed"))
    return {
        "ok": bool(res.get("ok")),
        "backend": str(res.get("backend", "")),
        "output": json.dumps(res, ensure_ascii=False),
        "data": res,
    }


def _draw_on_screen_handler(
    args: dict[str, Any], ctx: ToolExecutionContext
) -> dict[str, Any]:
    action = str(args.get("action", "draw")).strip().lower()
    if action == "clear":
        ipc_payload: dict[str, Any] = {
            "type": "screen.annotation",
            "active": False,
            "regions": [],
            "actions": [],
            "timeline": [],
        }
        if ctx.emit_event is not None:
            ctx.emit_event(
                "screen.annotation", **{k: v for k, v in ipc_payload.items() if k != "type"}
            )
        return {
            "ok": True,
            "cleared": True,
            "output": "Cleared screen annotations.",
            "data": ipc_payload,
        }

    raw_beats = list(args.get("beats") or [])
    raw_marks = list(args.get("marks") or [])
    beats: list[DrawBeat] = []
    if raw_beats:
        for idx, rb in enumerate(raw_beats, start=1):
            bd = dict(rb)
            bd.setdefault("beat_id", f"b{idx}")
            beats.append(DrawBeat.model_validate(bd))
    elif raw_marks:
        marks = [
            ScreenMark.model_validate({"id": mk.get("id") or f"p{idx}", **mk})
            for idx, mk in enumerate(raw_marks, start=1)
        ]
        beats.append(DrawBeat(beat_id="b1", marks=marks))

    choreo = DrawChoreography(
        title=str(args.get("title") or "Screen Annotation"),
        beats=beats,
        keep_marks=bool(args.get("keep_marks", False)),
    )
    ipc_payload = choreo.to_ipc_payload(active=True)
    if ctx.emit_event is not None:
        ctx.emit_event(
            "screen.annotation", **{k: v for k, v in ipc_payload.items() if k != "type"}
        )
    return {
        "ok": True,
        "output": (
            f"Rendered {len(ipc_payload['regions'])} screen mark(s) "
            f"across {len(choreo.beats)} beat(s)."
        ),
        "data": ipc_payload,
    }


def _see_photo_handler(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    raw_path = str(args.get("image_path") or "").strip()
    if not raw_path:
        return {"ok": False, "output": "image_path is required."}
    try:
        path_res = ctx.path_policy.resolve_path(raw_path, working_dir=ctx.working_dir)
    except Exception as exc:
        return {"ok": False, "blocked": True, "output": f"Blocked path: {exc}"}
    if path_res.is_blocked_for_read:
        return {
            "ok": False,
            "blocked": True,
            "output": f"Blocked sensitive path ({path_res.matched_rule})",
        }
    resolved = path_res.canonical
    if not resolved.is_file():
        return {"ok": False, "output": f"Image file not found: {resolved}"}

    suffix = resolved.suffix.lower()
    if suffix not in (".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif", ".svg"):
        return {"ok": False, "output": f"Unsupported image format: {suffix or 'unknown'}"}

    size_bytes = resolved.stat().st_size
    ocr_text = ""
    tess_bin = shutil.which("tesseract")
    if tess_bin:
        try:
            proc = subprocess.run(
                [tess_bin, str(resolved), "stdout", "--psm", "6"],
                capture_output=True,
                text=True,
                timeout=8.0,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                ocr_text = redact_secrets(proc.stdout.strip(), extra_secrets=ctx.extra_secrets)[
                    :2000
                ]
        except Exception:
            ocr_text = ""

    cu = _cu_config(ctx)
    summary = f"Photo inspected: {resolved.name} ({size_bytes} bytes)"
    if ocr_text:
        summary += f"\nDetected text:\n{ocr_text}"
    elif ctx.local_only or not (cu.allow_cloud_vision and bool(args.get("allow_cloud", False))):
        summary += " (local metadata/OCR inspection; cloud vision disabled)."
    return {
        "ok": True,
        "output": summary,
        "data": {
            "path": str(resolved),
            "size_bytes": size_bytes,
            "ocr_text": ocr_text,
            "prompt": str(args.get("prompt") or ""),
        },
    }


def _act_in_app_handler(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
    cu = _cu_config(ctx)
    target_title = str(args.get("target_title") or "").strip()
    target_class = str(args.get("target_class") or "").strip()
    dry_run = bool(args.get("dry_run", False))
    allow_risky = bool(args.get("allow_risky", False)) or bool(ctx.preapproved)

    if is_hands_off_window(target_class, target_title):
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: hands-off protected password/authentication window.",
        }
    if not dry_run and (not cu.enabled or not cu.allow_input_control):
        return {
            "ok": False,
            "blocked": True,
            "output": "BLOCKED: computer_use or allow_input_control is disabled.",
        }

    steps = list(args.get("steps") or [])[:12]
    controls = query_atspi_controls(app_hint=target_title)
    executed_steps: list[dict[str, Any]] = []

    if not dry_run:
        perform_window_action(
            action="focus",
            target=target_class or f"title:{target_title}",
            emergency_check=ctx.is_emergency_stopped,
        )

    for idx, step in enumerate(steps, start=1):
        if ctx.is_emergency_stopped is not None and ctx.is_emergency_stopped():
            return {
                "ok": False,
                "aborted": True,
                "output": f"Aborted at step {idx} due to emergency stop.",
                "data": {"steps": executed_steps},
            }
        kind = str(step.get("action") or step.get("kind") or "click").lower()
        hint = str(step.get("control") or step.get("label") or "").strip()
        if hint and not allow_risky and is_risky_click_label(hint):
            return {
                "ok": False,
                "blocked": True,
                "risky_click": True,
                "output": f"BLOCKED risky step {idx} ('{hint}' requires confirmation).",
                "data": {"steps": executed_steps},
            }
        if kind == "wait":
            ms = max(0, min(5000, int(step.get("ms") or 200)))
            if not dry_run:
                time.sleep(ms / 1000.0)
            executed_steps.append({"step": idx, "action": "wait", "ms": ms, "ok": True})
            continue

        x_norm = float(step.get("x_norm", 500.0))
        y_norm = float(step.get("y_norm", 500.0))
        matched_ctrl = None
        if hint and controls:
            matched_ctrl = rematch_control(hint, controls, role=str(step.get("role") or ""))
        if matched_ctrl is None and controls and "x_norm" in step and "y_norm" in step:
            x_norm, y_norm, matched_ctrl = snap_to_control(
                x_norm, y_norm, controls, target_hint=hint
            )
        elif matched_ctrl is not None:
            x_norm, y_norm = matched_ctrl.center_norm1000()

        px, py = norm1000_to_px(x_norm, y_norm)
        if dry_run:
            executed_steps.append(
                {
                    "step": idx,
                    "action": kind,
                    "x_norm": x_norm,
                    "y_norm": y_norm,
                    "px": px,
                    "py": py,
                    "matched_control": matched_ctrl.name if matched_ctrl else "",
                    "ok": True,
                    "dry_run": True,
                }
            )
            continue

        res = perform_input_action(
            action=kind,  # type: ignore[arg-type]
            x=px,
            y=py,
            x2=step.get("x2"),
            y2=step.get("y2"),
            text=str(step.get("text") or ""),
            key=str(step.get("key") or ""),
            scroll_delta=int(step.get("scroll_delta") or 0),
            target_class=target_class,
            target_title=target_title,
            control_label=hint,
            allow_risky=allow_risky,
            emergency_check=ctx.is_emergency_stopped,
        )
        executed_steps.append({"step": idx, "action": kind, **res})
        if not res.get("ok"):
            return {
                "ok": False,
                "output": f"Step {idx} ({kind}) failed: {res.get('error', 'unknown')}",
                "data": {"steps": executed_steps},
            }

    return {
        "ok": True,
        "output": f"Executed {len(executed_steps)} grounded step(s) in '{target_title}'.",
        "data": {"target": target_title, "steps": executed_steps},
    }


DESKTOP_TOOLS: tuple[ToolSpec, ...] = (
    ToolSpec(
        name="desktop_context",
        description=(
            "Inspect active window, open windows, workspaces, and Wayland/Hyprland capabilities."
        ),
        category="computer_use",
        parameters_model=DesktopContextArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=lambda _args, _ctx: ActionTier.READ_ONLY,
        handler=_desktop_context_handler,
        read_only=True,
    ),
    ToolSpec(
        name="capture_screen",
        description=(
            "Capture a region/window (Tier 1) or full desktop screen (Tier 2) ephemerally."
        ),
        category="computer_use",
        parameters_model=CaptureScreenArgs,
        default_tier=ActionTier.REVERSIBLE,
        risk_classifier=_classify_capture_tier,
        handler=_capture_screen_handler,
        read_only=True,
    ),
    ToolSpec(
        name="ocr_screen",
        description=(
            "Run local tesseract OCR on a captured region, window, or screen with redaction."
        ),
        category="computer_use",
        parameters_model=OcrScreenArgs,
        default_tier=ActionTier.REVERSIBLE,
        risk_classifier=_classify_ocr_tier,
        handler=_ocr_screen_handler,
        read_only=True,
    ),
    ToolSpec(
        name="analyze_screen",
        description=(
            "Analyze screen content with a vision-capable model enforcing local_only and "
            "cloud consent policies."
        ),
        category="computer_use",
        parameters_model=AnalyzeScreenArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_analyze_tier,
        handler=_analyze_screen_handler,
        read_only=True,
    ),
    ToolSpec(
        name="desktop_window_action",
        description="Focus, switch workspace, move, or resize windows cleanly via Hyprland IPC.",
        category="computer_use",
        parameters_model=DesktopWindowActionArgs,
        default_tier=ActionTier.REVERSIBLE,
        risk_classifier=_classify_window_action_tier,
        handler=_desktop_window_action_handler,
        read_only=False,
    ),
    ToolSpec(
        name="desktop_input_action",
        description=(
            "Guarded Tier 2 pointer/keyboard input injection with target-window verification "
            "and mid-sequence abort checks."
        ),
        category="computer_use",
        parameters_model=DesktopInputActionArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=_classify_input_action_tier,
        handler=_desktop_input_action_handler,
        read_only=False,
    ),
    ToolSpec(
        name="draw_on_screen",
        description=(
            "Render or incrementally update timed screen annotation marks & walkthrough actions "
            "on the desktop overlay."
        ),
        category="computer_use",
        parameters_model=DrawOnScreenArgs,
        default_tier=ActionTier.READ_ONLY,
        risk_classifier=lambda _args, _ctx: ActionTier.READ_ONLY,
        handler=_draw_on_screen_handler,
        read_only=True,
    ),
    ToolSpec(
        name="see_photo",
        description=(
            "Inspect a local photo or image file via PathPolicy + local OCR while honoring "
            "local_only and cloud consent rules."
        ),
        category="computer_use",
        parameters_model=SeePhotoArgs,
        default_tier=ActionTier.REVERSIBLE,
        risk_classifier=lambda _args, _ctx: ActionTier.REVERSIBLE,
        handler=_see_photo_handler,
        read_only=True,
    ),
    ToolSpec(
        name="act_in_app",
        description=(
            "Execute bounded multi-step UI automation inside a target app with AT-SPI2/OCR "
            "grounding, hands-off window blocks, and risky-click confirmation."
        ),
        category="computer_use",
        parameters_model=ActInAppArgs,
        default_tier=ActionTier.IMPACTFUL,
        risk_classifier=lambda _args, _ctx: ActionTier.IMPACTFUL,
        handler=_act_in_app_handler,
        read_only=False,
    ),
)
