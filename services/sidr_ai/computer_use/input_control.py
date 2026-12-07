"""Guarded Wayland/Hyprland window management and pointer/keyboard injection."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from collections.abc import Callable, Mapping
from typing import Any, Literal

from sidr_ai.security.redaction import scrubbed_subprocess_env

from .grounding import is_hands_off_window, is_risky_click_label
from .portals import SubprocessRunner, WindowInfo, get_active_window, list_windows
from .verification import WindowTargetSpec, verify_and_execute_guarded

WindowActionType = Literal["focus", "workspace", "move", "resize"]
InputActionType = Literal[
    "click",
    "double_click",
    "right_click",
    "move",
    "drag",
    "scroll",
    "type",
    "key",
]

RemoteDesktopHook = Callable[[str, dict[str, Any]], dict[str, Any]]
_SAFE_TARGET_RE = re.compile(r"^[A-Za-z0-9_.:+\-/\s]+$")


def _run_cmd(
    cmd: list[str],
    *,
    runner: SubprocessRunner | None = None,
    env: Mapping[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    clean_env = scrubbed_subprocess_env(dict(env) if env is not None else None)
    fn = runner if runner is not None else subprocess.run
    return fn(cmd, capture_output=True, text=True, timeout=4.0, check=False, env=clean_env)


def _select_window_selector(target: str) -> str:
    cleaned = target.strip()
    if cleaned.startswith("address:") or cleaned.startswith("class:") or cleaned.startswith(
        "title:"
    ):
        return cleaned
    if cleaned.startswith("0x"):
        return f"address:{cleaned}"
    return f"class:^({re.escape(cleaned)})$"


def perform_window_action(
    action: WindowActionType,
    *,
    target: str = "",
    workspace: str = "",
    x: int = 0,
    y: int = 0,
    width: int = 0,
    height: int = 0,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
    emergency_check: Callable[[], bool] | None = None,
    get_window_fn: Callable[[], WindowInfo | None] | None = None,
) -> dict[str, Any]:
    """Execute a Hyprland `hyprctl dispatch` window/workspace action with verification."""
    active_env = env if env is not None else os.environ
    resolved_hyprctl = hyprctl_bin if hyprctl_bin is not None else shutil.which("hyprctl")
    if not resolved_hyprctl or not active_env.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return {
            "ok": False,
            "backend": "hyprctl",
            "error": "Hyprland IPC unavailable (`hyprctl` or session missing)",
        }

    if target and not _SAFE_TARGET_RE.match(target):
        return {"ok": False, "backend": "hyprctl", "error": "Unsafe characters in window target"}
    if workspace and not _SAFE_TARGET_RE.match(workspace):
        return {"ok": False, "backend": "hyprctl", "error": "Unsafe characters in workspace"}

    dispatch_args: list[str]
    if action == "focus":
        if not target.strip():
            return {"ok": False, "backend": "hyprctl", "error": "target required for focus"}
        dispatch_args = ["focuswindow", _select_window_selector(target)]
    elif action == "workspace":
        if not workspace.strip():
            return {"ok": False, "backend": "hyprctl", "error": "workspace required"}
        dispatch_args = ["workspace", workspace.strip()]
    elif action == "move":
        if target.strip():
            # Move target window to specified workspace or moveactive coordinates
            if workspace.strip():
                dispatch_args = [
                    "movetoworkspacesilent",
                    f"{workspace.strip()},{_select_window_selector(target)}",
                ]
            else:
                sel = _select_window_selector(target)
                dispatch_args = ["movewindowpixel", f"exact {x} {y},{sel}"]
        else:
            dispatch_args = ["moveactive", f"exact {x} {y}"]
    elif action == "resize":
        if width <= 0 or height <= 0:
            return {
                "ok": False,
                "backend": "hyprctl",
                "error": "width and height must be positive for resize",
            }
        if target.strip():
            dispatch_args = [
                "resizewindowpixel",
                f"exact {width} {height},{_select_window_selector(target)}",
            ]
        else:
            dispatch_args = ["resizeactive", f"exact {width} {height}"]
    else:
        return {"ok": False, "backend": "hyprctl", "error": f"Unsupported action: {action}"}

    def _window_reader() -> WindowInfo | None:
        if get_window_fn is not None:
            return get_window_fn()
        return get_active_window(hyprctl_bin=resolved_hyprctl, env=active_env, runner=runner)

    def _do_dispatch(abort_check: Callable[[], str | None]) -> dict[str, Any]:
        if abort_check() is not None:
            return {"ok": False, "backend": "hyprctl", "aborted": True}
        try:
            proc = _run_cmd(
                [resolved_hyprctl, "dispatch", *dispatch_args],
                runner=runner,
                env=active_env,
            )
        except Exception as exc:
            return {"ok": False, "backend": "hyprctl", "error": str(exc)}
        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout or f"hyprctl exited {proc.returncode}").strip()
            return {"ok": False, "backend": "hyprctl", "error": err}
        return {
            "ok": True,
            "backend": "hyprctl",
            "action": action,
            "dispatch": dispatch_args,
            "known_windows": len(
                list_windows(hyprctl_bin=resolved_hyprctl, env=active_env, runner=runner)
            ),
        }

    ok, action_res, ver = verify_and_execute_guarded(
        _do_dispatch,
        target=None,
        get_window_fn=_window_reader,
        emergency_check=emergency_check,
        allow_focus_change=True,
    )
    return {
        **action_res,
        "ok": ok,
        "verification": ver.to_dict(),
    }


def _select_input_backend(
    action: InputActionType,
    *,
    portal_hook: RemoteDesktopHook | None,
    which_fn: Callable[[str], str | None],
) -> tuple[str, str | None]:
    if portal_hook is not None:
        return ("xdg-portal-remotedesktop", None)
    ydotool_bin = which_fn("ydotool")
    wtype_bin = which_fn("wtype")
    if action in ("type", "key"):
        if wtype_bin:
            return ("wtype", wtype_bin)
        if ydotool_bin:
            return ("ydotool", ydotool_bin)
        return ("", None)
    if ydotool_bin:
        return ("ydotool", ydotool_bin)
    return ("", None)


def _execute_input_steps(
    action: InputActionType,
    *,
    backend: str,
    bin_path: str | None,
    portal_hook: RemoteDesktopHook | None,
    x: int | None,
    y: int | None,
    x2: int | None = None,
    y2: int | None = None,
    text: str,
    key: str,
    scroll_delta: int,
    abort_check: Callable[[], str | None],
    runner: SubprocessRunner | None,
    env: Mapping[str, str],
) -> dict[str, Any]:
    if abort_check() is not None:
        return {"ok": False, "backend": backend, "aborted": True}

    if backend == "xdg-portal-remotedesktop" and portal_hook is not None:
        return portal_hook(
            action,
            {
                "x": x,
                "y": y,
                "x2": x2,
                "y2": y2,
                "text": text,
                "key": key,
                "scroll_delta": scroll_delta,
            },
        )

    assert bin_path is not None
    if action == "type":
        if not text:
            return {"ok": False, "backend": backend, "error": "text is required for type"}
        # Type in bounded chunks checking abort_check between chunks to catch window switches
        chunk_size = 24
        for idx in range(0, len(text), chunk_size):
            reason = abort_check()
            if reason is not None:
                return {"ok": False, "backend": backend, "aborted": True, "abort_reason": reason}
            chunk = text[idx : idx + chunk_size]
            cmd = [bin_path, chunk] if backend == "wtype" else [bin_path, "type", chunk]
            proc = _run_cmd(cmd, runner=runner, env=env)
            if proc.returncode != 0:
                return {
                    "ok": False,
                    "backend": backend,
                    "error": (proc.stderr or proc.stdout or f"exit {proc.returncode}").strip(),
                }
        return {"ok": True, "backend": backend, "typed_chars": len(text)}

    if action == "key":
        if not key.strip():
            return {"ok": False, "backend": backend, "error": "key is required for key action"}
        cmd = (
            [bin_path, "-k", key.strip()]
            if backend == "wtype"
            else [bin_path, "key", key.strip()]
        )
        proc = _run_cmd(cmd, runner=runner, env=env)
        if proc.returncode != 0:
            return {
                "ok": False,
                "backend": backend,
                "error": (proc.stderr or proc.stdout or f"exit {proc.returncode}").strip(),
            }
        return {"ok": True, "backend": backend, "key": key.strip()}

    # Pointer operations via ydotool
    if x is not None and y is not None:
        reason = abort_check()
        if reason is not None:
            return {"ok": False, "backend": backend, "aborted": True, "abort_reason": reason}
        move_proc = _run_cmd(
            [bin_path, "mousemove", "--absolute", "-x", str(x), "-y", str(y)],
            runner=runner,
            env=env,
        )
        if move_proc.returncode != 0:
            return {
                "ok": False,
                "backend": backend,
                "error": (move_proc.stderr or move_proc.stdout or "mousemove failed").strip(),
            }

    if action == "move":
        if x is None or y is None:
            return {"ok": False, "backend": backend, "error": "x and y required for move"}
        return {"ok": True, "backend": backend, "x": x, "y": y}

    reason = abort_check()
    if reason is not None:
        return {"ok": False, "backend": backend, "aborted": True, "abort_reason": reason}

    if action == "drag":
        if x is None or y is None or x2 is None or y2 is None:
            return {"ok": False, "backend": backend, "error": "x, y, x2, y2 required for drag"}
        drag_cmds = (
            [bin_path, "mousedown", "0xC0"],
            [bin_path, "mousemove", "--absolute", "-x", str(x2), "-y", str(y2)],
            [bin_path, "mouseup", "0xC0"],
        )
        for dcmd in drag_cmds:
            if abort_check() is not None:
                _run_cmd([bin_path, "mouseup", "0xC0"], runner=runner, env=env)
                return {"ok": False, "backend": backend, "aborted": True}
            dproc = _run_cmd(dcmd, runner=runner, env=env)
            if dproc.returncode != 0:
                _run_cmd([bin_path, "mouseup", "0xC0"], runner=runner, env=env)
                return {
                    "ok": False,
                    "backend": backend,
                    "error": (dproc.stderr or dproc.stdout or "drag step failed").strip(),
                }
        return {
            "ok": True,
            "backend": backend,
            "action": "drag",
            "x": x,
            "y": y,
            "x2": x2,
            "y2": y2,
        }

    if action in ("click", "double_click", "right_click"):
        code = "0xC1" if action == "right_click" else "0xC0"
        repeats = 2 if action == "double_click" else 1
        cmd = [bin_path, "click", "--repeat", str(repeats), code]
    elif action == "scroll":
        cmd = [bin_path, "mousemove", "--wheel", "-y", str(scroll_delta or -3)]
    else:
        return {"ok": False, "backend": backend, "error": f"Unsupported input action: {action}"}

    proc = _run_cmd(cmd, runner=runner, env=env)
    if proc.returncode != 0:
        return {
            "ok": False,
            "backend": backend,
            "error": (proc.stderr or proc.stdout or f"exit {proc.returncode}").strip(),
        }
    return {"ok": True, "backend": backend, "action": action, "x": x, "y": y}


def perform_input_action(
    action: InputActionType,
    *,
    x: int | None = None,
    y: int | None = None,
    x2: int | None = None,
    y2: int | None = None,
    text: str = "",
    key: str = "",
    scroll_delta: int = 0,
    target_class: str = "",
    target_title: str = "",
    target_address: str = "",
    control_label: str = "",
    allow_risky: bool = False,
    portal_hook: RemoteDesktopHook | None = None,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
    emergency_check: Callable[[], bool] | None = None,
    get_window_fn: Callable[[], WindowInfo | None] | None = None,
) -> dict[str, Any]:
    """Perform pointer/keyboard input after verifying target window & mid-sequence stability."""
    active_env = env if env is not None else os.environ
    finder = which_fn if which_fn is not None else shutil.which

    def _window_reader() -> WindowInfo | None:
        if get_window_fn is not None:
            return get_window_fn()
        return get_active_window(hyprctl_bin=finder("hyprctl"), env=active_env, runner=runner)

    if is_hands_off_window(target_class, target_title):
        return {
            "ok": False,
            "blocked": True,
            "backend": "",
            "error": "BLOCKED: hands-off protected password/authentication window.",
        }
    if control_label and not allow_risky and is_risky_click_label(control_label):
        return {
            "ok": False,
            "blocked": True,
            "risky_click": True,
            "backend": "",
            "error": (
                f"BLOCKED risky UI control '{control_label}' "
                "(requires explicit confirmation)."
            ),
        }

    if not active_env.get("WAYLAND_DISPLAY") and portal_hook is None:
        return {
            "ok": False,
            "backend": "",
            "error": "Wayland display unavailable for desktop input control",
        }

    backend, bin_path = _select_input_backend(action, portal_hook=portal_hook, which_fn=finder)
    if not backend:
        return {
            "ok": False,
            "backend": "",
            "error": (
                f"No Wayland input backend installed for action '{action}' "
                "(need RemoteDesktop portal, wtype, or ydotool)"
            ),
        }

    target_spec = WindowTargetSpec(
        window_class=target_class,
        title_contains=target_title,
        address=target_address,
    )

    def _run_guarded(abort_check: Callable[[], str | None]) -> dict[str, Any]:
        return _execute_input_steps(
            action,
            backend=backend,
            bin_path=bin_path,
            portal_hook=portal_hook,
            x=x,
            y=y,
            x2=x2,
            y2=y2,
            text=text,
            key=key,
            scroll_delta=scroll_delta,
            abort_check=abort_check,
            runner=runner,
            env=active_env,
        )

    ok, action_res, ver = verify_and_execute_guarded(
        _run_guarded,
        target=target_spec if target_spec.has_constraints else None,
        get_window_fn=_window_reader,
        emergency_check=emergency_check,
        allow_focus_change=False,
    )
    return {
        **action_res,
        "ok": ok,
        "verification": ver.to_dict(),
    }
