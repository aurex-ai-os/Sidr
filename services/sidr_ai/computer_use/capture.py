"""Ephemeral Wayland/Portal screen, window, and region capture helpers."""

from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
import tempfile
import uuid
from collections.abc import Callable, Iterator, Mapping
from contextlib import contextmanager
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Literal

from sidr_ai.security.redaction import scrubbed_subprocess_env

from .portals import (
    EnvironmentCapabilities,
    SubprocessRunner,
    WindowInfo,
    detect_capabilities,
    get_active_window,
    list_windows,
)

CaptureMode = Literal["region", "window", "screen"]
PortalCaptureHook = Callable[[Path, str, str], bool]

_GEOMETRY_RE = re.compile(r"^\d+,\d+\s+\d+x\d+$")


@dataclass(slots=True)
class CaptureResult:
    """Structured result of a Wayland/Portal screenshot operation."""

    ok: bool
    mode: str
    backend: str = ""
    image_path: str | None = None
    sha256: str = ""
    byte_size: int = 0
    geometry: str = ""
    window: dict[str, Any] | None = None
    retained: bool = False
    cleanup_performed: bool = False
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def is_valid_geometry(geometry: str) -> bool:
    """Validate `x,y wxh` geometry strings before passing to `grim -g`."""
    return bool(_GEOMETRY_RE.match(geometry.strip()))


def _resolve_target_window(
    window_target: str = "",
    *,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> WindowInfo | None:
    needle = window_target.strip().lower()
    if not needle:
        return get_active_window(hyprctl_bin=hyprctl_bin, env=env, runner=runner)

    for win in list_windows(hyprctl_bin=hyprctl_bin, env=env, runner=runner):
        if (
            needle == win.address.lower()
            or needle in win.window_class.lower()
            or needle in win.title.lower()
        ):
            return win
    return None


@contextmanager
def ephemeral_capture_file(
    *,
    retain: bool = False,
    retain_dir: Path | None = None,
    suffix: str = ".png",
) -> Iterator[Path]:
    """Yield a screenshot path, deleting `/tmp` ephemeral files unless retained."""
    if retain:
        dest_dir = retain_dir or (Path.home() / ".local" / "share" / "sidr" / "captures")
        dest_dir.mkdir(parents=True, exist_ok=True)
        target = dest_dir / f"sidr-cu-{uuid.uuid4().hex[:12]}{suffix}"
        yield target
        return

    fd, raw_path = tempfile.mkstemp(prefix="sidr-cu-", suffix=suffix)
    os.close(fd)
    target = Path(raw_path)
    try:
        yield target
    finally:
        target.unlink(missing_ok=True)


def _run_capture_to_path(
    dest_path: Path,
    *,
    mode: CaptureMode,
    geometry: str = "",
    window_target: str = "",
    portal_hook: PortalCaptureHook | None = None,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
    capabilities: EnvironmentCapabilities | None = None,
) -> tuple[bool, str, str, WindowInfo | None, str]:
    """Execute backend capture into `dest_path`.

    Returns `(ok, backend, resolved_geometry, window_info, error)`.
    """
    active_env = env if env is not None else os.environ
    finder = which_fn if which_fn is not None else shutil.which
    caps = capabilities or detect_capabilities(
        env=active_env, which_fn=finder, probe_portals=False, runner=runner
    )

    if not caps.wayland_display and portal_hook is None:
        return (False, "", "", None, "Wayland display is unavailable (WAYLAND_DISPLAY unset)")

    resolved_win: WindowInfo | None = None
    resolved_geom = geometry.strip()
    if resolved_geom and not is_valid_geometry(resolved_geom):
        return (False, "", resolved_geom, None, f"Invalid capture geometry: {resolved_geom}")

    if mode == "window":
        resolved_win = _resolve_target_window(
            window_target, hyprctl_bin=finder("hyprctl"), env=active_env, runner=runner
        )
        if resolved_win is None or not resolved_win.geometry:
            return (
                False,
                "",
                "",
                resolved_win,
                "Could not resolve target window geometry via hyprctl",
            )
        resolved_geom = resolved_win.geometry

    clean_env = scrubbed_subprocess_env(dict(active_env))
    run_fn = runner if runner is not None else subprocess.run

    if mode == "region" and not resolved_geom:
        slurp_bin = finder("slurp")
        if not slurp_bin:
            return (
                False,
                "",
                "",
                None,
                "Region geometry omitted and `slurp` is unavailable for interactive selection",
            )
        try:
            s_proc = run_fn(
                [slurp_bin],
                capture_output=True,
                text=True,
                timeout=30.0,
                check=False,
                env=clean_env,
            )
        except Exception as exc:
            return (False, "", "", None, f"Region selection failed: {exc}")
        if s_proc.returncode != 0 or not (s_proc.stdout or "").strip():
            return (False, "", "", None, "Region selection cancelled or failed")
        resolved_geom = s_proc.stdout.strip()
        if not is_valid_geometry(resolved_geom):
            return (False, "", resolved_geom, None, f"Invalid slurp geometry: {resolved_geom}")

    # An injected portal hook is an explicit backend choice (and is used by
    # tests and callers with their own portal session), so don't gate it on a
    # second capability probe. The production hook itself reports failures.
    if portal_hook is not None:
        try:
            ok_portal = portal_hook(dest_path, mode, resolved_geom)
            if ok_portal and dest_path.is_file() and dest_path.stat().st_size > 0:
                return (True, "xdg-portal-screencast", resolved_geom, resolved_win, "")
        except Exception as exc:
            return (False, "xdg-portal-screencast", resolved_geom, resolved_win, str(exc))

    grim_bin = finder("grim")
    if not grim_bin:
        return (
            False,
            "",
            resolved_geom,
            resolved_win,
            "No native capture backend available (`grim` not installed)",
        )

    cmd = [grim_bin]
    if resolved_geom:
        cmd.extend(["-g", resolved_geom])
    cmd.append(str(dest_path))

    try:
        g_proc = run_fn(
            cmd,
            capture_output=True,
            text=True,
            timeout=10.0,
            check=False,
            env=clean_env,
        )
    except Exception as exc:
        return (False, "grim", resolved_geom, resolved_win, f"`grim` execution failed: {exc}")

    if g_proc.returncode != 0 or not dest_path.is_file():
        err = (g_proc.stderr or g_proc.stdout or f"grim exited {g_proc.returncode}").strip()
        return (False, "grim", resolved_geom, resolved_win, err)

    return (True, "grim", resolved_geom, resolved_win, "")


def capture_screen(
    *,
    mode: CaptureMode = "region",
    geometry: str = "",
    window_target: str = "",
    retain_screenshots: bool = False,
    data_dir: Path | None = None,
    portal_hook: PortalCaptureHook | None = None,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
    consumer: Callable[[Path], Any] | None = None,
) -> tuple[CaptureResult, Any]:
    """Capture desktop/window/region ephemerally unless `retain_screenshots=True`.

    Returns `(CaptureResult, consumer_output)` and immediately cleans up `/tmp` capture files
    when `retain_screenshots` is False.
    """
    retain_dir = (data_dir / "captures") if data_dir is not None else None
    with ephemeral_capture_file(retain=retain_screenshots, retain_dir=retain_dir) as img_path:
        ok, backend, resolved_geom, win, err = _run_capture_to_path(
            img_path,
            mode=mode,
            geometry=geometry,
            window_target=window_target,
            portal_hook=portal_hook,
            env=env,
            which_fn=which_fn,
            runner=runner,
        )
        if not ok:
            res = CaptureResult(
                ok=False,
                mode=mode,
                backend=backend,
                geometry=resolved_geom,
                window=win.to_dict() if win is not None else None,
                retained=retain_screenshots,
                cleanup_performed=not retain_screenshots,
                error=err,
            )
            return (res, None)

        raw_bytes = img_path.read_bytes()
        sha = hashlib.sha256(raw_bytes).hexdigest()
        consumer_out = consumer(img_path) if consumer is not None else None
        res = CaptureResult(
            ok=True,
            mode=mode,
            backend=backend,
            image_path=str(img_path) if retain_screenshots else None,
            sha256=sha,
            byte_size=len(raw_bytes),
            geometry=resolved_geom,
            window=win.to_dict() if win is not None else None,
            retained=retain_screenshots,
            cleanup_performed=not retain_screenshots,
        )
    return (res, consumer_out)


def capture_pen_circle(
    x: int,
    y: int,
    width: int,
    height: int,
    *,
    retain_screenshots: bool = False,
    data_dir: Path | None = None,
    portal_hook: PortalCaptureHook | None = None,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    runner: SubprocessRunner | None = None,
    consumer: Callable[[Path], Any] | None = None,
) -> tuple[CaptureResult, Any]:
    """Capture a bounded pen/lasso region circled on the screen annotation overlay."""
    rx = max(0, int(x))
    ry = max(0, int(y))
    rw = max(8, int(width))
    rh = max(8, int(height))
    geom = f"{rx},{ry} {rw}x{rh}"
    return capture_screen(
        mode="region",
        geometry=geom,
        retain_screenshots=retain_screenshots,
        data_dir=data_dir,
        portal_hook=portal_hook,
        env=env,
        which_fn=which_fn,
        runner=runner,
        consumer=consumer,
    )
