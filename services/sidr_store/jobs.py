"""Manage detached Store jobs so the UI can poll, pause, resume, and cancel them."""

from __future__ import annotations

import contextlib
import json
import os
import signal
import subprocess
import uuid
from pathlib import Path
from typing import Any


def _jobs_dir(home_dir: Path | None = None) -> Path:
    home = (home_dir or Path.home()).expanduser()
    return home / ".local" / "state" / "sidr" / "store" / "jobs"


def start_job(
    action: str,
    target: str,
    *,
    engine: str = "",
    name: str = "",
    source: str = "",
    remote: str = "",
    home_dir: Path | None = None,
) -> dict[str, Any]:
    if action not in {"install", "uninstall"}:
        return {"ok": False, "error": "Unsupported Store job action"}
    jobs_dir = _jobs_dir(home_dir)
    jobs_dir.mkdir(parents=True, exist_ok=True)
    job_id = uuid.uuid4().hex
    job_dir = jobs_dir / job_id
    job_dir.mkdir(mode=0o700)
    log_path = job_dir / "output.jsonl"
    metadata = {
        "id": job_id,
        "action": action,
        "target": target,
        "engine": engine,
        "status": "running",
        "log": str(log_path),
    }
    (job_dir / "job.json").write_text(json.dumps(metadata), encoding="utf-8")
    sidr_bin = Path(__file__).resolve().parents[2] / "bin" / "sidr"
    cmd = [str(sidr_bin), "store", action, target, "--stream", "--json"]
    if engine:
        cmd.extend(["--engine", engine])
    if name:
        cmd.extend(["--name", name])
    if source:
        cmd.extend(["--source", source])
    if remote:
        cmd.extend(["--remote", remote])
    with log_path.open("ab") as log:
        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=log,
            stderr=log,
            start_new_session=True,
            close_fds=True,
        )
    metadata["pid"] = proc.pid
    (job_dir / "job.json").write_text(json.dumps(metadata), encoding="utf-8")
    return {"ok": True, "job": metadata}


def _read_job(job_id: str, home_dir: Path | None = None) -> tuple[Path, dict[str, Any]] | None:
    if not job_id or any(c not in "0123456789abcdef" for c in job_id.lower()):
        return None
    job_dir = _jobs_dir(home_dir) / job_id
    try:
        metadata = json.loads((job_dir / "job.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return job_dir, metadata


def job_status(job_id: str, *, home_dir: Path | None = None) -> dict[str, Any]:
    found = _read_job(job_id, home_dir)
    if not found:
        return {"ok": False, "error": "Store job not found"}
    job_dir, metadata = found
    try:
        lines = (
            (job_dir / "output.jsonl").read_text(encoding="utf-8", errors="replace").splitlines()
        )
    except OSError:
        lines = []
    for line in reversed(lines):
        try:
            obj = json.loads(line)
        except ValueError:
            continue
        if isinstance(obj, dict) and isinstance(obj.get("ok"), bool):
            metadata["status"] = "completed" if obj["ok"] else "failed"
            metadata["result"] = obj
            break
        if isinstance(obj, dict) and obj.get("event") == "progress":
            metadata["progress"] = obj
            break
    try:
        os.kill(int(metadata["pid"]), 0)
        if metadata.get("status") not in {"completed", "failed", "cancelled"}:
            metadata["status"] = metadata.get("status", "running")
    except (OSError, KeyError, ValueError):
        if metadata.get("status") not in {"completed", "failed", "cancelled"}:
            metadata["status"] = "cancelled" if metadata.get("status") == "cancelling" else "failed"
    return {"ok": True, "job": metadata}


def _signal_job_processes(pid: int, sig: signal.Signals) -> None:
    """Signal the job's process group and descendants that created their own groups."""
    descendants: list[int] = []
    pending = [pid]
    while pending:
        parent = pending.pop()
        try:
            children = Path(f"/proc/{parent}/task/{parent}/children").read_text().split()
        except OSError:
            continue
        for child in children:
            with contextlib.suppress(ValueError):
                child_pid = int(child)
                descendants.append(child_pid)
                pending.append(child_pid)
    os.killpg(pid, sig)
    for child_pid in reversed(descendants):
        try:
            if os.getpgid(child_pid) != pid:
                os.kill(child_pid, sig)
        except ProcessLookupError:
            pass


def control_job(job_id: str, action: str, *, home_dir: Path | None = None) -> dict[str, Any]:
    found = _read_job(job_id, home_dir)
    if not found:
        return {"ok": False, "error": "Store job not found"}
    job_dir, metadata = found
    try:
        pid = int(metadata["pid"])
        if action == "pause":
            _signal_job_processes(pid, signal.SIGSTOP)
            metadata["status"] = "paused"
        elif action == "resume":
            _signal_job_processes(pid, signal.SIGCONT)
            metadata["status"] = "running"
        elif action == "cancel":
            _signal_job_processes(pid, signal.SIGINT)
            metadata["status"] = "cancelling"
        else:
            return {"ok": False, "error": "Action must be pause, resume, or cancel"}
        (job_dir / "job.json").write_text(json.dumps(metadata), encoding="utf-8")
        return {"ok": True, "job": metadata}
    except (OSError, KeyError, ValueError) as exc:
        return {"ok": False, "error": f"Could not {action} Store job: {exc}"}
