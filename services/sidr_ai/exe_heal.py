"""On-demand .exe auto-heal diagnostic analyzer & Right-Dock AI Buddy approval emitter."""

from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import time
from pathlib import Path
from typing import Any

from ai_shell.config import ActionTier

from .broker import SafetyBroker

AGENT_STATE_PATH = Path.home() / ".local" / "share" / "sidr" / "agent-state.json"
SHELL_QML_PATH = Path.home() / "projects" / "ai-native-shell" / "shell" / "shell.qml"

_MISSING_DLL_RE = re.compile(
    r"(?:import_dll\s+Library|Module\s+not\s+found|cannot\s+find)\s+([A-Za-z0-9_.-]+\.dll)",
    re.IGNORECASE,
)

DLL_WINETRICKS_MAP: dict[str, str] = {
    "vcruntime140.dll": "vcrun2022",
    "vcruntime140_1.dll": "vcrun2022",
    "msvcp140.dll": "vcrun2022",
    "concrt140.dll": "vcrun2022",
    "ucrtbase.dll": "vcrun2022",
    "api-ms-win-crt-runtime-l1-1-0.dll": "vcrun2022",
    "mfc140u.dll": "vcrun2022",
    "mfc140.dll": "vcrun2022",
    "vcruntime120.dll": "vcrun2013",
    "msvcr120.dll": "vcrun2013",
    "msvcp120.dll": "vcrun2013",
    "msvcr100.dll": "vcrun2010",
    "d3dcompiler_47.dll": "d3dcompiler_47",
    "d3dcompiler_43.dll": "d3dcompiler_43",
    "d3dx9_43.dll": "d3dx9",
    "d3dx9_42.dll": "d3dx9",
    "xinput1_3.dll": "xinput",
    "xaudio2_7.dll": "xact",
}


def extract_missing_dlls(stderr_text: str) -> list[str]:
    found: list[str] = []
    for m in _MISSING_DLL_RE.finditer(stderr_text or ""):
        dll = m.group(1).strip()
        if dll.lower() not in {x.lower() for x in found}:
            found.append(dll)
    return found


def _hybrid_run_cmd() -> str:
    repo_bin = Path(__file__).resolve().parents[2] / "bin" / "hybrid-run"
    if repo_bin.is_file():
        return str(repo_bin)
    return "hybrid-run"


def analyze_exe_failure(
    exe_path: str,
    exit_code: int,
    stderr_text: str = "",
    *,
    wine_installed: bool = True,
    dxvk_active: bool = False,
    disk_over_cap: bool = False,
    prefix_id: str = "",
) -> dict[str, Any]:
    """Analyze a failed hybrid-run invocation and propose a safe remediation."""
    exe_name = Path(exe_path).name or exe_path
    low_err = (stderr_text or "").lower()
    missing_dlls = extract_missing_dlls(stderr_text)
    hrun = _hybrid_run_cmd()

    if not wine_installed:
        return {
            "issue": "wine_missing",
            "title": f"Wine missing for {exe_name}",
            "summary": (
                "Wine is not installed. Install wine (e.g. sudo pacman -S wine) to run .exe."
            ),
            "fix_command": "",
            "diff_preview": (
                f"Target: {exe_path}\nMissing binary: wine / wine64\nExit code: {exit_code}"
            ),
            "missing_dlls": [],
        }

    if disk_over_cap or "ceiling" in low_err or "1024 mb" in low_err:
        fix_cmd = f"{shlex.quote(hrun)} --prune"
        return {
            "issue": "disk_cap",
            "title": "Wine prefix quota (1024 MB) reached",
            "summary": f"Prune unused .exe prefixes to free space for {exe_name}",
            "fix_command": fix_cmd,
            "diff_preview": (
                f"Target: {exe_path}\nAction: {fix_cmd}\n"
                "Reclaims inactive CoW prefixes under ~/.local/share/sidr/prefixes/"
            ),
            "missing_dlls": missing_dlls,
        }

    if missing_dlls:
        verbs: list[str] = []
        for dll in missing_dlls:
            v = DLL_WINETRICKS_MAP.get(dll.lower())
            if v and v not in verbs:
                verbs.append(v)
        slug = prefix_id or Path(exe_path).stem.lower()
        prefix_path = Path.home() / ".local" / "share" / "sidr" / "prefixes" / slug
        if verbs:
            verbs_str = " ".join(verbs)
            fix_cmd = f"WINEPREFIX={shlex.quote(str(prefix_path))} winetricks -q {verbs_str}"
            summary = f"Install missing {', '.join(missing_dlls[:2])} via winetricks ({verbs_str})"
        else:
            fix_cmd = f"WINEPREFIX={shlex.quote(str(prefix_path))} winetricks -q vcrun2022"
            summary = f"Missing DLL {', '.join(missing_dlls[:2])} — install vcrun2022 runtime"
        return {
            "issue": "missing_dll",
            "title": f"Missing DLL in {exe_name}",
            "summary": summary,
            "fix_command": fix_cmd,
            "diff_preview": (
                f"Executable: {exe_path}\n"
                f"Exit code: {exit_code}\n"
                f"Missing DLLs: {', '.join(missing_dlls)}\n"
                f"Proposed fix: {fix_cmd}"
            ),
            "missing_dlls": missing_dlls,
        }

    if dxvk_active or any(
        tok in low_err for tok in ("vulkan", "dxvk", "vkcreateinstance", "d3d11")
    ):
        fix_cmd = f"{shlex.quote(hrun)} --no-dxvk {shlex.quote(exe_path)}"
        return {
            "issue": "dxvk_fallback",
            "title": f"Graphics init failed in {exe_name}",
            "summary": f"Retry {exe_name} with wined3d OpenGL fallback (--no-dxvk)",
            "fix_command": fix_cmd,
            "diff_preview": f"Executable: {exe_path}\nExit code: {exit_code}\nFallback: {fix_cmd}",
            "missing_dlls": [],
        }

    if prefix_id:
        fix_cmd = f"{shlex.quote(hrun)} --prune {shlex.quote(prefix_id)}"
        summary = f"{exe_name} exited with code {exit_code} — reset prefix '{prefix_id}'"
    else:
        fix_cmd = f"{shlex.quote(hrun)} --no-dxvk {shlex.quote(exe_path)}"
        summary = f"{exe_name} exited with code {exit_code} — retry with wined3d"

    tail_snip = (stderr_text or "").strip()[-240:]
    return {
        "issue": "nonzero_exit",
        "title": f"{exe_name} failed (exit {exit_code})",
        "summary": summary,
        "fix_command": fix_cmd,
        "diff_preview": (
            f"Executable: {exe_path}\nExit code: {exit_code}\nProposed fix: {fix_cmd}"
            + (f"\n\nStderr:\n{tail_snip}" if tail_snip else "")
        ),
        "missing_dlls": [],
    }


def _dispatch_to_shell(payload: dict[str, Any]) -> bool:
    if not SHELL_QML_PATH.is_file():
        return False
    try:
        res = subprocess.run(
            [
                "quickshell",
                "ipc",
                "-p",
                str(SHELL_QML_PATH),
                "call",
                "shell",
                "handleAiAgentEvent",
                json.dumps(payload, ensure_ascii=False),
            ],
            capture_output=True,
            text=True,
            timeout=1.5,
            check=False,
        )
        return res.returncode == 0
    except Exception:
        return False


def emit_exe_diagnostic_event(
    *,
    exe_path: str,
    exit_code: int,
    stderr_text: str = "",
    wine_installed: bool = True,
    dxvk_active: bool = False,
    disk_over_cap: bool = False,
    prefix_id: str = "",
    broker_data_dir: Path | None = None,
    state_path: Path | None = None,
    dispatch_ipc: bool = True,
) -> dict[str, Any]:
    """Queue a SafetyBroker fix request (when safe) and notify Right-Dock AI Buddy Pill."""
    diag = analyze_exe_failure(
        exe_path,
        exit_code,
        stderr_text,
        wine_installed=wine_installed,
        dxvk_active=dxvk_active,
        disk_over_cap=disk_over_cap,
        prefix_id=prefix_id,
    )
    fix_cmd = str(diag.get("fix_command") or "").strip()
    broker = SafetyBroker(data_dir=broker_data_dir)
    request_id = ""
    state = "error"
    tier = int(ActionTier.IMPACTFUL)

    if fix_cmd and broker.classify_shell(fix_cmd) < ActionTier.DESTRUCTIVE_PRIVILEGED:
        req = broker.queue_approval(
            tool_name="run_shell",
            args={"command": fix_cmd},
            summary=str(diag["summary"]),
            diff_preview=str(diag["diff_preview"]),
            prompt_context=f"hybrid-run auto-heal for {exe_path} (exit {exit_code})",
        )
        request_id = req.request_id
        state = "approval"
        tier = req.tier

    payload: dict[str, Any] = {
        "session": "exe-heal",
        "state": state,
        "source": "hybrid-run",
        "tool": "hybrid-run" if state == "error" else "run_shell",
        "summary": str(diag["summary"]),
        "diff_preview": str(diag["diff_preview"]),
        "request_id": request_id,
        "tier": tier,
        "issue": diag["issue"],
        "missing_dlls": diag["missing_dlls"],
        "ts": time.time(),
    }

    target_state = state_path or AGENT_STATE_PATH
    target_state.parent.mkdir(parents=True, exist_ok=True)
    tmp = target_state.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp, target_state)

    ipc_ok = _dispatch_to_shell(payload) if dispatch_ipc else False
    return {"ok": True, "ipc_delivered": ipc_ok, "diagnostic": diag, "payload": payload}
