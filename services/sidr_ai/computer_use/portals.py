"""Capability detection, XDG Desktop Portal probing, and Hyprland window metadata."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from collections.abc import Callable, Mapping
from dataclasses import asdict, dataclass, field
from typing import Any

from sidr_ai.security.redaction import scrubbed_subprocess_env

SubprocessRunner = Callable[..., subprocess.CompletedProcess[str]]


@dataclass(slots=True)
class PortalDiagnostics:
    """Status of org.freedesktop.portal.Desktop ScreenCast and RemoteDesktop interfaces."""

    dbus_session_present: bool = False
    gdbus_available: bool = False
    portal_reachable: bool = False
    screencast_available: bool = False
    remotedesktop_available: bool = False
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(slots=True)
class EnvironmentCapabilities:
    """Structured desktop capability diagnostics for Wayland / Hyprland / Portals."""

    wayland_display: str = ""
    hyprland_signature: str = ""
    xdg_current_desktop: str = ""
    xdg_session_type: str = ""
    hyprctl_available: bool = False
    grim_available: bool = False
    slurp_available: bool = False
    tesseract_available: bool = False
    ydotool_available: bool = False
    wtype_available: bool = False
    gdbus_available: bool = False
    portals: PortalDiagnostics = field(default_factory=PortalDiagnostics)
    capture_backends: list[str] = field(default_factory=list)
    input_backends: list[str] = field(default_factory=list)
    unsupported_reasons: list[str] = field(default_factory=list)

    @property
    def ready_for_capture(self) -> bool:
        return bool(self.wayland_display) and bool(self.capture_backends)

    @property
    def ready_for_ocr(self) -> bool:
        return self.ready_for_capture and self.tesseract_available

    @property
    def ready_for_input(self) -> bool:
        return bool(self.wayland_display) and bool(self.input_backends)

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["ready_for_capture"] = self.ready_for_capture
        data["ready_for_ocr"] = self.ready_for_ocr
        data["ready_for_input"] = self.ready_for_input
        return data


@dataclass(slots=True)
class WindowInfo:
    """Normalized metadata for a desktop window (primarily from `hyprctl -j`)."""

    address: str = ""
    window_class: str = ""
    initial_class: str = ""
    title: str = ""
    workspace_id: int | None = None
    workspace_name: str = ""
    x: int = 0
    y: int = 0
    width: int = 0
    height: int = 0
    pid: int | None = None
    focused: bool = False
    floating: bool = False
    fullscreen: bool = False

    @property
    def geometry(self) -> str:
        """Return `grim -g` compatible geometry (`x,y wxh`) when dimensions are valid."""
        if self.width > 0 and self.height > 0:
            return f"{self.x},{self.y} {self.width}x{self.height}"
        return ""

    @classmethod
    def from_hypr_dict(cls, raw: Mapping[str, Any]) -> WindowInfo:
        ws = raw.get("workspace")
        ws_id: int | None = None
        ws_name = ""
        if isinstance(ws, Mapping):
            raw_id = ws.get("id")
            if isinstance(raw_id, int) and not isinstance(raw_id, bool):
                ws_id = raw_id
            ws_name = str(ws.get("name", ""))
        at = raw.get("at")
        size = raw.get("size")
        x = int(at[0]) if isinstance(at, (list, tuple)) and len(at) >= 2 else 0
        y = int(at[1]) if isinstance(at, (list, tuple)) and len(at) >= 2 else 0
        w = int(size[0]) if isinstance(size, (list, tuple)) and len(size) >= 2 else 0
        h = int(size[1]) if isinstance(size, (list, tuple)) and len(size) >= 2 else 0
        raw_pid = raw.get("pid")
        pid = int(raw_pid) if isinstance(raw_pid, int) and not isinstance(raw_pid, bool) else None
        raw_fs = raw.get("fullscreen", False)
        return cls(
            address=str(raw.get("address", "")),
            window_class=str(raw.get("class", "")),
            initial_class=str(raw.get("initialClass", "")),
            title=str(raw.get("title", "")),
            workspace_id=ws_id,
            workspace_name=ws_name,
            x=x,
            y=y,
            width=w,
            height=h,
            pid=pid,
            focused=bool(raw.get("focusHistoryID", 1) == 0 or raw.get("focused", False)),
            floating=bool(raw.get("floating", False)),
            fullscreen=bool(raw_fs),
        )

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["geometry"] = self.geometry
        return data


@dataclass(slots=True)
class WorkspaceInfo:
    """Normalized metadata for a desktop workspace."""

    id: int
    name: str
    monitor: str = ""
    windows: int = 0
    last_window_title: str = ""

    @classmethod
    def from_hypr_dict(cls, raw: Mapping[str, Any]) -> WorkspaceInfo:
        raw_id = raw.get("id", 0)
        ws_id = int(raw_id) if isinstance(raw_id, int) and not isinstance(raw_id, bool) else 0
        raw_win = raw.get("windows", 0)
        win_cnt = int(raw_win) if isinstance(raw_win, int) and not isinstance(raw_win, bool) else 0
        return cls(
            id=ws_id,
            name=str(raw.get("name", ws_id)),
            monitor=str(raw.get("monitor", "")),
            windows=win_cnt,
            last_window_title=str(raw.get("lastwindowtitle", "")),
        )

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _run_clean(
    cmd: list[str],
    *,
    timeout_s: float = 2.0,
    runner: SubprocessRunner | None = None,
    env: Mapping[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    clean_env = scrubbed_subprocess_env(dict(env) if env is not None else None)
    fn = runner if runner is not None else subprocess.run
    return fn(
        cmd,
        capture_output=True,
        text=True,
        timeout=timeout_s,
        check=False,
        env=clean_env,
    )


def probe_xdg_portals(
    *,
    gdbus_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> PortalDiagnostics:
    """Probe XDG Desktop Portal ScreenCast and RemoteDesktop D-Bus interfaces cleanly."""
    active_env = env if env is not None else os.environ
    dbus_addr = str(active_env.get("DBUS_SESSION_BUS_ADDRESS", "")).strip()
    resolved_gdbus = gdbus_bin if gdbus_bin is not None else shutil.which("gdbus")
    diag = PortalDiagnostics(
        dbus_session_present=bool(dbus_addr),
        gdbus_available=bool(resolved_gdbus),
    )
    if not dbus_addr:
        diag.error = "DBUS_SESSION_BUS_ADDRESS is not set"
        return diag
    if not resolved_gdbus:
        diag.error = "gdbus CLI is not installed"
        return diag

    try:
        proc = _run_clean(
            [
                resolved_gdbus,
                "introspect",
                "--session",
                "--dest",
                "org.freedesktop.portal.Desktop",
                "--object-path",
                "/org/freedesktop/portal/desktop",
            ],
            timeout_s=1.8,
            runner=runner,
            env=active_env,
        )
    except Exception as exc:
        diag.error = f"D-Bus portal probe failed: {exc}"
        return diag

    if proc.returncode != 0:
        diag.error = (proc.stderr or proc.stdout or f"gdbus exited {proc.returncode}").strip()
        return diag

    out = proc.stdout or ""
    diag.portal_reachable = True
    diag.screencast_available = "org.freedesktop.portal.ScreenCast" in out
    diag.remotedesktop_available = "org.freedesktop.portal.RemoteDesktop" in out
    return diag


def detect_capabilities(
    *,
    env: Mapping[str, str] | None = None,
    which_fn: Callable[[str], str | None] | None = None,
    probe_portals: bool = True,
    runner: SubprocessRunner | None = None,
) -> EnvironmentCapabilities:
    """Inspect active Wayland/Hyprland/portal/OCR/input binaries without raising."""
    active_env = env if env is not None else os.environ
    finder = which_fn if which_fn is not None else shutil.which

    wayland_display = str(active_env.get("WAYLAND_DISPLAY", "")).strip()
    hypr_sig = str(active_env.get("HYPRLAND_INSTANCE_SIGNATURE", "")).strip()
    xdg_desktop = str(active_env.get("XDG_CURRENT_DESKTOP", "")).strip()
    xdg_session = str(active_env.get("XDG_SESSION_TYPE", "")).strip()

    hyprctl_path = finder("hyprctl")
    grim_path = finder("grim")
    slurp_path = finder("slurp")
    tesseract_path = finder("tesseract")
    ydotool_path = finder("ydotool")
    wtype_path = finder("wtype")
    gdbus_path = finder("gdbus")

    portals = (
        probe_xdg_portals(gdbus_bin=gdbus_path, env=active_env, runner=runner)
        if probe_portals
        else PortalDiagnostics(
            dbus_session_present=bool(active_env.get("DBUS_SESSION_BUS_ADDRESS")),
            gdbus_available=bool(gdbus_path),
        )
    )

    capture_backends: list[str] = []
    if portals.screencast_available:
        capture_backends.append("xdg-portal-screencast")
    if grim_path:
        capture_backends.append("grim")

    input_backends: list[str] = []
    if portals.remotedesktop_available:
        input_backends.append("xdg-portal-remotedesktop")
    if wtype_path:
        input_backends.append("wtype")
    if ydotool_path:
        input_backends.append("ydotool")
    if hyprctl_path and hypr_sig:
        input_backends.append("hyprctl")

    reasons: list[str] = []
    if not wayland_display:
        reasons.append("WAYLAND_DISPLAY is not active")
    if not capture_backends:
        reasons.append("No capture backend available (need grim or XDG ScreenCast portal)")
    if not tesseract_path:
        reasons.append("tesseract CLI not installed (local OCR unavailable)")
    if not hyprctl_path or not hypr_sig:
        reasons.append("Hyprland IPC unavailable (missing hyprctl or HYPRLAND_INSTANCE_SIGNATURE)")
    if not input_backends:
        reasons.append("No pointer/keyboard backend available (need RemoteDesktop/wtype/ydotool)")

    return EnvironmentCapabilities(
        wayland_display=wayland_display,
        hyprland_signature=hypr_sig,
        xdg_current_desktop=xdg_desktop,
        xdg_session_type=xdg_session,
        hyprctl_available=bool(hyprctl_path),
        grim_available=bool(grim_path),
        slurp_available=bool(slurp_path),
        tesseract_available=bool(tesseract_path),
        ydotool_available=bool(ydotool_path),
        wtype_available=bool(wtype_path),
        gdbus_available=bool(gdbus_path),
        portals=portals,
        capture_backends=capture_backends,
        input_backends=input_backends,
        unsupported_reasons=reasons,
    )


def _query_hyprctl_json(
    subcommand: str,
    *,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> Any | None:
    active_env = env if env is not None else os.environ
    bin_path = hyprctl_bin if hyprctl_bin is not None else shutil.which("hyprctl")
    if not bin_path or not active_env.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return None
    try:
        proc = _run_clean(
            [bin_path, "-j", subcommand], timeout_s=1.8, runner=runner, env=active_env
        )
    except Exception:
        return None
    if proc.returncode != 0 or not (proc.stdout or "").strip():
        return None
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError:
        return None


def get_active_window(
    *,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> WindowInfo | None:
    """Query active window metadata via `hyprctl -j activewindow`."""
    parsed = _query_hyprctl_json(
        "activewindow", hyprctl_bin=hyprctl_bin, env=env, runner=runner
    )
    if not isinstance(parsed, Mapping) or not parsed:
        return None
    win = WindowInfo.from_hypr_dict(parsed)
    if not win.address and not win.window_class and not win.title:
        return None
    win.focused = True
    return win


def list_windows(
    *,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> list[WindowInfo]:
    """List open desktop windows via `hyprctl -j clients`."""
    parsed = _query_hyprctl_json("clients", hyprctl_bin=hyprctl_bin, env=env, runner=runner)
    if not isinstance(parsed, list):
        return []
    return [WindowInfo.from_hypr_dict(item) for item in parsed if isinstance(item, Mapping)]


def get_workspaces(
    *,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> list[WorkspaceInfo]:
    """List desktop workspaces via `hyprctl -j workspaces`."""
    parsed = _query_hyprctl_json("workspaces", hyprctl_bin=hyprctl_bin, env=env, runner=runner)
    if not isinstance(parsed, list):
        return []
    return [WorkspaceInfo.from_hypr_dict(item) for item in parsed if isinstance(item, Mapping)]


def collect_desktop_context(
    *,
    include_windows: bool = True,
    include_workspaces: bool = True,
    include_capabilities: bool = False,
    hyprctl_bin: str | None = None,
    env: Mapping[str, str] | None = None,
    runner: SubprocessRunner | None = None,
) -> dict[str, Any]:
    """Gather Tier-0 read-only Hyprland window, workspace, and capability metadata."""
    active = get_active_window(hyprctl_bin=hyprctl_bin, env=env, runner=runner)
    payload: dict[str, Any] = {
        "ok": True,
        "active_window": active.to_dict() if active is not None else None,
    }
    if include_windows:
        wins = list_windows(hyprctl_bin=hyprctl_bin, env=env, runner=runner)
        payload["windows"] = [w.to_dict() for w in wins]
        payload["window_count"] = len(wins)
    if include_workspaces:
        wss = get_workspaces(hyprctl_bin=hyprctl_bin, env=env, runner=runner)
        payload["workspaces"] = [ws.to_dict() for ws in wss]
        payload["workspace_count"] = len(wss)
    if include_capabilities:
        caps = detect_capabilities(env=env, probe_portals=True, runner=runner)
        payload["capabilities"] = caps.to_dict()
    return payload
