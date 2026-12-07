"""HMAC-SHA256 signed approval persistence, strict TTL expiration & replay protection."""

from __future__ import annotations

import fcntl
import hashlib
import hmac
import json
import os
import re
import secrets
import time
import uuid
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path
from typing import Any

DEFAULT_APPROVAL_TTL_S = 300.0


@dataclass(slots=True)
class DeferredToolRequest:
    """Represents a paused tool call awaiting user approval via the Dock AI Pill."""

    request_id: str
    tool_name: str
    tier: int
    summary: str
    args: dict[str, Any]
    diff_preview: str = ""
    created_at: float = field(default_factory=time.time)
    status: str = "pending"  # "pending" | "approved" | "denied" | "executed" | "expired" | ...
    prompt_context: str = ""
    tool_call_id: str = ""
    pydantic_messages_json: str = ""
    provider: str = ""
    model: str = ""
    conversation_id: str = ""
    args_digest: str = ""
    expires_at: float = 0.0
    hmac_sig: str = ""


@dataclass(slots=True)
class DeferredToolRequests:
    """Matches Pydantic AI V2 DeferredToolRequests surface cleanly in offline fallback."""

    approvals: list[DeferredToolRequest] = field(default_factory=list)


def compute_request_digest(tool_name: str, args: dict[str, Any], tier: int, summary: str) -> str:
    """Compute canonical SHA-256 digest binding tool, arguments, tier, and displayed summary."""
    payload = json.dumps(
        {"tool_name": tool_name, "args": args, "tier": int(tier), "summary": summary},
        sort_keys=True,
        ensure_ascii=False,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def load_or_create_hmac_key(key_path: Path) -> bytes:
    """Load or create a 32-byte installation-local secret key with mode 0600."""
    key_path.parent.mkdir(parents=True, exist_ok=True)
    if key_path.is_file():
        raw = key_path.read_bytes()
        if len(raw) >= 32:
            return raw[:32]
    key = secrets.token_bytes(32)
    tmp = key_path.with_name(key_path.name + ".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, key)
    finally:
        os.close(fd)
    os.chmod(tmp, 0o600)
    os.replace(tmp, key_path)
    return key


class ApprovalStore:
    """Manages HMAC-signed, TTL-bounded, single-use deferred approval requests."""

    def __init__(
        self,
        data_dir: Path,
        *,
        ttl_s: float = DEFAULT_APPROVAL_TTL_S,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.data_dir = data_dir
        self.approvals_dir = data_dir / "approvals"
        self.key_path = data_dir / ".approval_hmac.key"
        self.ttl_s = max(1.0, float(ttl_s))
        self.clock = clock or time.time
        self._hmac_key: bytes | None = None

    def ensure_dir(self) -> None:
        self.approvals_dir.mkdir(parents=True, exist_ok=True)

    def _get_hmac_key(self) -> bytes:
        if self._hmac_key is None:
            self._hmac_key = load_or_create_hmac_key(self.key_path)
        return self._hmac_key

    def request_path(self, request_id: str) -> Path:
        safe = re.sub(r"[^a-zA-Z0-9_-]", "", request_id)
        return self.approvals_dir / f"{safe}.json"

    @contextmanager
    def _lock_request(self, request_id: str) -> Iterator[None]:
        self.ensure_dir()
        safe = re.sub(r"[^a-zA-Z0-9_-]", "", request_id) or "default"
        lock_path = self.approvals_dir / f".{safe}.lock"
        with lock_path.open("a+b") as lock_fh:
            fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(lock_fh.fileno(), fcntl.LOCK_UN)

    def _canonical_seal_bytes(self, req: DeferredToolRequest) -> bytes:
        payload = json.dumps(
            {
                "request_id": req.request_id,
                "tool_name": req.tool_name,
                "tier": int(req.tier),
                "summary": req.summary,
                "args": req.args,
                "created_at": float(req.created_at),
                "expires_at": float(req.expires_at),
                "tool_call_id": req.tool_call_id,
                "args_digest": req.args_digest,
            },
            sort_keys=True,
            ensure_ascii=False,
            separators=(",", ":"),
        )
        return payload.encode("utf-8")

    def sign_request(self, req: DeferredToolRequest) -> str:
        key = self._get_hmac_key()
        return hmac.new(key, self._canonical_seal_bytes(req), hashlib.sha256).hexdigest()

    def create_and_save(
        self,
        *,
        tool_name: str,
        tier: int,
        args: dict[str, Any],
        summary: str,
        diff_preview: str = "",
        prompt_context: str = "",
        tool_call_id: str = "",
        pydantic_messages_json: str = "",
        provider: str = "",
        model: str = "",
        conversation_id: str = "",
    ) -> DeferredToolRequest:
        self.ensure_dir()
        now = float(self.clock())
        digest = compute_request_digest(tool_name, args, int(tier), summary)
        req = DeferredToolRequest(
            request_id=uuid.uuid4().hex[:12],
            tool_name=tool_name,
            tier=int(tier),
            summary=summary,
            args=args,
            diff_preview=diff_preview,
            created_at=now,
            status="pending",
            prompt_context=prompt_context,
            tool_call_id=tool_call_id,
            pydantic_messages_json=pydantic_messages_json,
            provider=provider,
            model=model,
            conversation_id=conversation_id,
            args_digest=digest,
            expires_at=now + self.ttl_s,
        )
        req.hmac_sig = self.sign_request(req)
        self.save_request(req)
        return req

    def save_request(self, req: DeferredToolRequest) -> None:
        self.ensure_dir()
        target = self.request_path(req.request_id)
        tmp = target.with_name(target.name + ".tmp")
        tmp.write_text(json.dumps(asdict(req), indent=2, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, target)

    def load_request(self, request_id: str) -> DeferredToolRequest | None:
        p = self.request_path(request_id)
        if not p.is_file():
            return None
        try:
            raw = json.loads(p.read_text(encoding="utf-8"))
            if not isinstance(raw, dict):
                return None
            valid_keys = {f.name for f in fields(DeferredToolRequest)}
            filtered = {k: v for k, v in raw.items() if k in valid_keys}
            return DeferredToolRequest(**filtered)
        except Exception:
            return None

    def list_pending(self) -> list[DeferredToolRequest]:
        if not self.approvals_dir.is_dir():
            return []
        now = float(self.clock())
        pending: list[DeferredToolRequest] = []
        for p in sorted(self.approvals_dir.glob("*.json")):
            req = self.load_request(p.stem)
            if req is None or req.status != "pending":
                continue
            if req.expires_at > 0 and now > req.expires_at:
                continue
            ok, _ = self.verify_integrity(req)
            if ok:
                pending.append(req)
        return pending

    def verify_integrity(self, req: DeferredToolRequest) -> tuple[bool, str]:
        """Verify canonical SHA-256 args_digest AND installation-local HMAC-SHA256 seal."""
        if not req.args_digest or not req.hmac_sig:
            return (False, "missing_signature")
        expected_digest = compute_request_digest(req.tool_name, req.args, req.tier, req.summary)
        if not hmac.compare_digest(req.args_digest, expected_digest):
            return (False, "args_digest_mismatch")
        expected_hmac = self.sign_request(req)
        if not hmac.compare_digest(req.hmac_sig, expected_hmac):
            return (False, "hmac_mismatch")
        return (True, "ok")

    def claim_resolution(
        self, request_id: str, *, approve: bool
    ) -> tuple[str, DeferredToolRequest | None, str]:
        """Atomically claim a pending approval request for single-use execution or denial.

        Returns `(outcome, request, reason)` where outcome is one of:
        `missing`, `already_resolved`, `tampered`, `expired`, `denied`, `approved`.
        """
        with self._lock_request(request_id):
            req = self.load_request(request_id)
            if req is None:
                return ("missing", None, f"Unknown request_id: {request_id}")
            if req.status != "pending":
                return ("already_resolved", req, f"Request {request_id} already {req.status}")

            integrity_ok, reason = self.verify_integrity(req)
            if not integrity_ok:
                req.status = "invalidated"
                self.save_request(req)
                return (
                    "tampered",
                    req,
                    f"Approval invalidated ({reason}): operation parameters changed after queuing.",
                )

            now = float(self.clock())
            if req.expires_at > 0 and now > req.expires_at:
                req.status = "expired"
                self.save_request(req)
                return (
                    "expired",
                    req,
                    f"Approval request {request_id} expired (TTL exceeded).",
                )

            if not approve:
                req.status = "denied"
                self.save_request(req)
                return ("denied", req, "Action denied by user.")

            req.status = "approved"
            self.save_request(req)
            return ("approved", req, "ok")

    def set_terminal_status(self, request_id: str, status: str) -> None:
        """Update post-claim status (`executed` or `failed`) atomically under lock."""
        with self._lock_request(request_id):
            req = self.load_request(request_id)
            if req is None:
                return
            req.status = status
            self.save_request(req)
