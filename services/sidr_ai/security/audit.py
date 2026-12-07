"""Tamper-evident hash-chained JSONL audit log and persistent emergency-stop latch."""

from __future__ import annotations

import fcntl
import hashlib
import hmac
import json
import os
import time
from collections.abc import Callable, Iterable
from pathlib import Path
from typing import Any

from . import approvals as _approvals
from .redaction import redact_payload, redact_secrets


class EmergencyStopError(PermissionError):
    """Raised immediately whenever Sidr's persistent emergency-stop latch is engaged."""


class EmergencyStopLatch:
    """File-backed persistent kill switch halting active tool/agent execution until cleared."""

    def __init__(
        self,
        data_dir: Path,
        *,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.data_dir = data_dir
        self.latch_path = data_dir / "emergency_stop.json"
        self.clock = clock or time.time

    def is_stopped(self) -> bool:
        if not self.latch_path.is_file():
            return False
        try:
            raw = json.loads(self.latch_path.read_text(encoding="utf-8"))
            return bool(raw.get("stopped", True))
        except Exception:
            # Fail closed on unreadable/corrupt stop latch
            return True

    def status(self) -> dict[str, Any]:
        if not self.latch_path.is_file():
            return {"stopped": False}
        try:
            raw = json.loads(self.latch_path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                return {"stopped": bool(raw.get("stopped", True)), **raw}
        except Exception:
            pass
        return {"stopped": True, "reason": "corrupt_latch_fail_closed"}

    def trigger(
        self, reason: str = "Emergency stop triggered", *, triggered_by: str = "cli"
    ) -> dict[str, Any]:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        payload: dict[str, Any] = {
            "stopped": True,
            "reason": str(reason or "Emergency stop triggered"),
            "triggered_by": triggered_by,
            "triggered_at": float(self.clock()),
        }
        tmp = self.latch_path.with_name(self.latch_path.name + ".tmp")
        tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, self.latch_path)
        return payload

    def clear(self, *, cleared_by: str = "cli") -> dict[str, Any]:
        was_stopped = self.is_stopped()
        if self.latch_path.exists():
            self.latch_path.unlink(missing_ok=True)
        return {
            "stopped": False,
            "was_stopped": was_stopped,
            "cleared_by": cleared_by,
            "cleared_at": float(self.clock()),
        }

    def assert_active(self) -> None:
        if self.is_stopped():
            st = self.status()
            reason = st.get("reason", "Emergency stop active")
            raise EmergencyStopError(
                f"Execution halted by emergency stop ({reason}). Run `sidr stop --clear` to resume."
            )


class AuditLogger:
    """Append-only HMAC-chained JSONL audit log with secret redaction and integrity checks."""

    GENESIS_HASH = "GENESIS"

    def __init__(
        self,
        data_dir: Path,
        *,
        extra_secrets: Iterable[str] = (),
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.data_dir = data_dir
        self.audit_path = data_dir / "audit.jsonl"
        self.key_path = data_dir / ".approval_hmac.key"
        self.extra_secrets = tuple(extra_secrets)
        self.clock = clock or time.time
        self._hmac_key: bytes | None = None

    def _get_hmac_key(self) -> bytes:
        if self._hmac_key is None:
            self._hmac_key = _approvals.load_or_create_hmac_key(self.key_path)
        return self._hmac_key

    def _entry_digest(self, body: dict[str, Any]) -> str:
        payload = json.dumps(body, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
        return hmac.new(self._get_hmac_key(), payload.encode("utf-8"), hashlib.sha256).hexdigest()

    def _read_tail_state(self) -> tuple[int, str]:
        if not self.audit_path.is_file():
            return (0, self.GENESIS_HASH)
        last_line = ""
        line_count = 0
        try:
            with self.audit_path.open("r", encoding="utf-8", errors="ignore") as fh:
                for raw in fh:
                    stripped = raw.strip()
                    if stripped:
                        last_line = stripped
                        line_count += 1
        except OSError:
            return (0, self.GENESIS_HASH)
        if not last_line:
            return (0, self.GENESIS_HASH)
        try:
            parsed = json.loads(last_line)
            seq = int(parsed.get("seq", line_count))
            prev = str(parsed.get("entry_hash", "")).strip() or hashlib.sha256(
                last_line.encode("utf-8")
            ).hexdigest()
            return (seq, prev)
        except Exception:
            return (line_count, hashlib.sha256(last_line.encode("utf-8")).hexdigest())

    def append(
        self, event: dict[str, Any], *, pydantic_ai_available: bool = False
    ) -> dict[str, Any]:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        lock_path = self.data_dir / ".audit.lock"
        with lock_path.open("a+b") as lock_fh:
            fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX)
            try:
                last_seq, prev_hash = self._read_tail_state()
                scrubbed_event = redact_payload(event, extra_secrets=self.extra_secrets)
                record_body: dict[str, Any] = {
                    "seq": last_seq + 1,
                    "ts": float(self.clock()),
                    "prev_hash": prev_hash,
                    "pydantic_ai": pydantic_ai_available,
                    **scrubbed_event,
                }
                # Redact JSON string once more to eliminate cross-field secret concatenation leaks
                raw_body_str = redact_secrets(
                    json.dumps(record_body, ensure_ascii=False), extra_secrets=self.extra_secrets
                )
                canonical_body: dict[str, Any] = json.loads(raw_body_str)
                entry_hash = self._entry_digest(canonical_body)
                final_record = {**canonical_body, "entry_hash": entry_hash}
                line = json.dumps(final_record, ensure_ascii=False)
                with self.audit_path.open("a", encoding="utf-8") as fh:
                    fh.write(line + "\n")
                return final_record
            finally:
                fcntl.flock(lock_fh.fileno(), fcntl.LOCK_UN)

    def verify_chain(self) -> tuple[bool, list[str]]:
        """Verify sequence continuity, prev_hash chain links, and HMAC signatures."""
        if not self.audit_path.is_file():
            return (True, [])
        errors: list[str] = []
        expected_prev = self.GENESIS_HASH
        expected_seq = 1
        try:
            lines = self.audit_path.read_text(encoding="utf-8").splitlines()
        except OSError as exc:
            return (False, [f"read_error: {exc}"])

        for idx, raw in enumerate(lines, start=1):
            stripped = raw.strip()
            if not stripped:
                continue
            try:
                rec = json.loads(stripped)
            except json.JSONDecodeError:
                errors.append(f"line {idx}: invalid JSON")
                return (False, errors)

            seq = rec.get("seq")
            prev_hash = rec.get("prev_hash")
            entry_hash = rec.get("entry_hash")
            if seq != expected_seq:
                errors.append(f"line {idx}: expected seq {expected_seq}, got {seq}")
            if prev_hash != expected_prev:
                errors.append(f"line {idx}: prev_hash mismatch")
            if not isinstance(entry_hash, str) or not entry_hash:
                errors.append(f"line {idx}: missing entry_hash")
            else:
                body = {k: v for k, v in rec.items() if k != "entry_hash"}
                expected_hash = self._entry_digest(body)
                if not hmac.compare_digest(entry_hash, expected_hash):
                    errors.append(f"line {idx}: entry_hash HMAC mismatch")
            expected_prev = str(entry_hash or "")
            expected_seq += 1

        return (len(errors) == 0, errors)
