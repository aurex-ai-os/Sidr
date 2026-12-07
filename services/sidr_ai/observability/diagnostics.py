"""Runtime diagnostics across SQLite DBs, SafetyBroker, ShellConfig, and host backends."""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import shutil
import sqlite3
import tarfile
import time
from pathlib import Path
from typing import Any

from ai_shell.config import ConfigValidationError, ShellConfig, default_config_path, load_config

from ..computer_use import detect_capabilities
from ..omniroute import SIDR_DATA_DIR
from ..security import SafetyBroker, extract_secrets_from_env_file
from ..security.redaction import redact_secrets
from ..voice import discover_audio_devices

SECRETS_ENV_PATH = Path.home() / ".config" / "sidr" / "secrets.env"

_DB_SPECS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("memory.db", ("memories", "memories_fts")),
    ("tasks.db", ("tasks", "task_steps")),
    ("documents.db", ("documents", "doc_chunks", "doc_chunks_fts")),
    ("automation.db", ("routines", "routine_runs", "trigger_state")),
)


def _sqlite_sidecar_bytes(db_path: Path) -> int:
    total = 0
    for suffix in ("", "-wal", "-shm"):
        candidate = Path(f"{db_path}{suffix}") if suffix else db_path
        if candidate.is_file():
            with contextlib.suppress(OSError):
                total += candidate.stat().st_size
    return total


def check_sqlite_db(
    db_path: Path,
    expected_tables: tuple[str, ...] = (),
) -> dict[str, Any]:
    """Inspect a SQLite database read-only without creating empty files."""
    if not db_path.exists():
        return {
            "path": str(db_path),
            "exists": False,
            "status": "uninitialized",
            "ok": True,
            "size_bytes": 0,
            "journal_mode": None,
            "tables": [],
            "missing_tables": [],
        }

    size_bytes = _sqlite_sidecar_bytes(db_path)
    conn: sqlite3.Connection | None = None
    try:
        uri = f"file:{db_path.resolve(strict=False)}?mode=ro"
        conn = sqlite3.connect(uri, uri=True, timeout=2.0)
        jm_row = conn.execute("PRAGMA journal_mode").fetchone()
        journal_mode = str(jm_row[0]).lower() if jm_row and jm_row[0] is not None else "unknown"
        ic_row = conn.execute("PRAGMA quick_check(1)").fetchone()
        integrity_ok = bool(ic_row and str(ic_row[0]).lower() == "ok")
        table_rows = conn.execute(
            "SELECT name FROM sqlite_master WHERE type IN ('table', 'view') ORDER BY name"
        ).fetchall()
        tables = [str(r[0]) for r in table_rows]
        missing = [t for t in expected_tables if t not in tables]
        row_counts: dict[str, int] = {}
        for tbl in expected_tables:
            if tbl in tables and not tbl.endswith("_fts"):
                cnt_row = conn.execute(f'SELECT COUNT(*) FROM "{tbl}"').fetchone()
                row_counts[tbl] = int(cnt_row[0]) if cnt_row else 0
        ok = integrity_ok and not missing
        status = "healthy" if ok else ("schema_incomplete" if integrity_ok else "corrupt")
        return {
            "path": str(db_path),
            "exists": True,
            "status": status,
            "ok": ok,
            "size_bytes": size_bytes,
            "journal_mode": journal_mode,
            "tables": tables,
            "missing_tables": missing,
            "row_counts": row_counts,
        }
    except sqlite3.Error as exc:
        return {
            "path": str(db_path),
            "exists": True,
            "status": "error",
            "ok": False,
            "size_bytes": size_bytes,
            "journal_mode": None,
            "tables": [],
            "missing_tables": list(expected_tables),
            "error": redact_secrets(str(exc)),
        }
    finally:
        if conn is not None:
            conn.close()


def _has_module(mod_name: str) -> bool:
    return importlib.util.find_spec(mod_name) is not None


def collect_runtime_health(
    *,
    config_path: Path | None = None,
    data_dir: Path | None = None,
) -> dict[str, Any]:
    """Collect structured runtime health across config, SQLite DBs, Security & subsystems."""
    resolved_cfg_path = (config_path or default_config_path()).expanduser()
    resolved_data_dir = (data_dir or SIDR_DATA_DIR).expanduser()

    config_exists = resolved_cfg_path.is_file()
    config_valid = True
    config_error = ""
    cfg: ShellConfig
    try:
        cfg = load_config(path=config_path, fallback_on_error=False)
    except ConfigValidationError as exc:
        config_valid = False
        config_error = redact_secrets(str(exc))
        cfg = load_config(path=config_path, fallback_on_error=True)
    except Exception as exc:  # pragma: no cover - defensive guard
        config_valid = False
        config_error = redact_secrets(str(exc))
        cfg = ShellConfig()

    databases: dict[str, dict[str, Any]] = {}
    total_db_bytes = 0
    all_dbs_ok = True
    for filename, expected_tables in _DB_SPECS:
        info = check_sqlite_db(resolved_data_dir / filename, expected_tables=expected_tables)
        databases[filename] = info
        total_db_bytes += int(info.get("size_bytes", 0))
        if not bool(info.get("ok", False)):
            all_dbs_ok = False

    env_secrets = extract_secrets_from_env_file(SECRETS_ENV_PATH)
    broker = SafetyBroker(config=cfg, data_dir=resolved_data_dir, extra_secrets=env_secrets)
    emergency_stop = broker.emergency_stop_status()
    audit_exists = broker.audit_path.is_file()
    audit_ok, audit_errors = broker.verify_audit_log() if audit_exists else (True, [])
    pending_count = len(broker.list_pending())
    hmac_key_path = broker.approval_store.key_path
    hmac_key_exists = hmac_key_path.is_file()
    hmac_key_mode_ok = True
    if hmac_key_exists:
        try:
            mode = hmac_key_path.stat().st_mode & 0o777
            hmac_key_mode_ok = (mode & 0o077) == 0
        except OSError:
            hmac_key_mode_ok = False

    caps = detect_capabilities()
    audio = discover_audio_devices()

    python_deps = {
        "pydantic": _has_module("pydantic"),
        "pydantic_ai": _has_module("pydantic_ai"),
        "httpx": _has_module("httpx"),
    }
    binaries = {
        "quickshell": shutil.which("quickshell") is not None,
        "hyprctl": shutil.which("hyprctl") is not None,
        "bwrap": shutil.which("bwrap") is not None,
        "notify_send": shutil.which("notify-send") is not None,
    }

    overall_ok = bool(config_valid and all_dbs_ok and audit_ok)
    issues: list[str] = []
    if not config_valid:
        issues.append(f"config: {config_error or 'invalid'}")
    for fname, dinfo in databases.items():
        if not bool(dinfo.get("ok", False)):
            issues.append(f"{fname}: {dinfo.get('status', 'error')}")
    if not audit_ok:
        first_err = audit_errors[0] if audit_errors else "chain verification failed"
        issues.append(f"audit_log: {first_err}")

    if not overall_ok:
        status_label = "degraded"
    elif bool(emergency_stop.get("stopped", False)):
        status_label = "stopped"
    else:
        status_label = "healthy"

    return {
        "ok": overall_ok,
        "status": status_label,
        "issues": issues,
        "config": {
            "path": str(resolved_cfg_path),
            "exists": config_exists,
            "valid": config_valid,
            "error": config_error,
            "schema_version": cfg.schema_version,
            "ai_enabled": cfg.ai_enabled,
            "local_only": cfg.safety.local_only,
            "provider": cfg.ai.provider,
            "failover_enabled": cfg.ai.failover_enabled,
            "automation_enabled": cfg.automation.enabled,
            "computer_use_enabled": cfg.computer_use.enabled,
            "voice_enabled": cfg.voice.enabled,
        },
        "data_dir": str(resolved_data_dir),
        "databases": databases,
        "total_db_bytes": total_db_bytes,
        "security": {
            "emergency_stop": emergency_stop,
            "local_only": cfg.safety.local_only,
            "max_autonomous_tier": int(cfg.safety.max_autonomous_tier),
            "pending_approvals": pending_count,
            "hmac_key_present": hmac_key_exists,
            "hmac_key_mode_ok": hmac_key_mode_ok,
            "audit_log_exists": audit_exists,
            "audit_log_ok": audit_ok,
            "audit_errors": [redact_secrets(err) for err in audit_errors[:10]],
        },
        "subsystems": {
            "python_deps": python_deps,
            "binaries": binaries,
            "computer_use": caps.to_dict(),
            "voice": {
                "backend": audio.backend,
                "source_count": len(audio.sources),
                "sink_count": len(audio.sinks),
            },
        },
    }


def create_diagnostic_bundle(
    output_path: Path | None = None,
    *,
    config_path: Path | None = None,
    data_dir: Path | None = None,
) -> Path:
    """Package secret-redacted `doctor.json`, `config.json`, and audit tail into `.tar.gz`."""
    resolved_cfg = (config_path or default_config_path()).expanduser()
    resolved_data = (data_dir or SIDR_DATA_DIR).expanduser()
    out = (
        output_path.expanduser()
        if output_path is not None
        else (resolved_data / f"sidr-diagnostics-{int(time.time())}.tar.gz")
    )
    out.parent.mkdir(parents=True, exist_ok=True)

    health = collect_runtime_health(config_path=resolved_cfg, data_dir=resolved_data)
    files_to_pack: dict[str, str] = {
        "doctor.json": redact_secrets(json.dumps(health, indent=2, ensure_ascii=False)),
    }
    if resolved_cfg.is_file():
        files_to_pack["config.json"] = redact_secrets(
            resolved_cfg.read_text(encoding="utf-8", errors="replace")
        )
    audit_path = resolved_data / "audit.jsonl"
    if audit_path.is_file():
        tail_lines = audit_path.read_text(encoding="utf-8", errors="replace").splitlines()[-200:]
        files_to_pack["audit-tail.jsonl"] = redact_secrets("\n".join(tail_lines) + "\n")

    with tarfile.open(out, "w:gz") as tf:
        for arcname, text_content in files_to_pack.items():
            raw = text_content.encode("utf-8")
            ti = tarfile.TarInfo(name=arcname)
            ti.size = len(raw)
            ti.mode = 0o600
            tf.addfile(ti, io.BytesIO(raw))
    return out
