"""4-Tier safety broker, DeferredToolRequests pause/resume, snapshots & JSONL audit log."""

from __future__ import annotations

import difflib
import hashlib
import json
import os
import re
import shutil
import subprocess
import time
import uuid
from dataclasses import asdict, dataclass, field
from enum import IntEnum
from pathlib import Path
from typing import Any

from ai_shell.config import ActionTier

from . import HAS_PYDANTIC_AI
from .memory import redact_secrets

DEFAULT_DATA_DIR = Path.home() / ".local" / "share" / "sidr"

# Tier 3 patterns strictly blocked under all autonomy & approval modes
_BLOCKED_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(r"(?:^|\s|;|&|\|)sudo\b"),
    re.compile(r"(?:^|\s|;|&|\|)doas\b"),
    re.compile(r"(?:^|\s|;|&|\|)su\s"),
    re.compile(r"\brm\s+-[^\n]*r[^\n]*f[^\n]*\s+/(?:\s|$|\*)"),
    re.compile(r"\bmkfs(?:\.[a-z0-9]+)?\b"),
    re.compile(r"\bdd\s+[^\n]*of=/dev/"),
    re.compile(r":\(\)\s*\{\s*:\|:\s*&\s*\}\s*;:"),
    re.compile(r">\s*/dev/sd[a-z]"),
)

# Read-only shell prefixes allowed at Tier 0
_SAFE_READONLY_CMDS: frozenset[str] = frozenset(
    {
        "uname",
        "uptime",
        "df",
        "free",
        "ls",
        "cat",
        "head",
        "tail",
        "wc",
        "pwd",
        "whoami",
        "date",
        "hyprctl",
        "systemctl",
        "wpctl",
        "nmcli",
        "rg",
        "fd",
        "ps",
        "nvidia-smi",
        "playerctl",
        "quickshell",
    }
)


class ApprovalStrictness(IntEnum):
    """Configures which tiers pause for explicit human approval."""

    BALANCED = 1  # Tier 0-1 autonomous, Tier 2 requires approval, Tier 3 blocked
    STRICT = 0  # Only Tier 0 autonomous, Tier 1+ requires approval, Tier 3 blocked


def build_unified_diff(
    target_path: Path,
    new_content: str = "",
    *,
    replace_target: str = "",
    replacement: str = "",
    max_lines: int = 40,
) -> str:
    """Produce a compact unified diff preview (+ / - lines) for the Dock Approval Card."""
    old_lines: list[str] = []
    if target_path.is_file():
        try:
            old_text = target_path.read_text(encoding="utf-8", errors="replace")
            old_lines = old_text.splitlines()
        except OSError:
            old_lines = []
    else:
        old_text = ""

    if replace_target:
        new_text = old_text.replace(replace_target, replacement, 1) if old_text else replacement
    else:
        new_text = new_content

    new_lines = new_text.splitlines()
    diff = list(
        difflib.unified_diff(
            old_lines,
            new_lines,
            fromfile=f"a/{target_path.name}",
            tofile=f"b/{target_path.name}",
            n=2,
            lineterm="",
        )
    )
    if not diff:
        return "\n".join(f"+ {ln}" for ln in new_lines[:max_lines])
    return "\n".join(diff[:max_lines])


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
    status: str = "pending"  # "pending" | "approved" | "denied" | "executed"
    prompt_context: str = ""
    tool_call_id: str = ""
    pydantic_messages_json: str = ""
    provider: str = ""
    model: str = ""
    conversation_id: str = ""
    args_digest: str = ""


def compute_request_digest(tool_name: str, args: dict[str, Any], tier: int, summary: str) -> str:
    """Compute canonical SHA-256 digest binding tool, arguments, tier, and displayed summary."""
    payload = json.dumps(
        {"tool_name": tool_name, "args": args, "tier": int(tier), "summary": summary},
        sort_keys=True,
        ensure_ascii=False,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


@dataclass(slots=True)
class DeferredToolRequests:
    """Matches Pydantic AI V2 DeferredToolRequests surface cleanly in offline fallback."""

    approvals: list[DeferredToolRequest] = field(default_factory=list)


class SafetyBroker:
    """Enforces 4-tier safety, atomic pre-write snapshots, deferred approvals, and audit logging."""

    def __init__(
        self,
        data_dir: Path | None = None,
        strictness: str = "balanced",
    ) -> None:
        self.data_dir = (data_dir or DEFAULT_DATA_DIR).expanduser()
        self.approvals_dir = self.data_dir / "approvals"
        self.snapshots_dir = self.data_dir / "snapshots"
        self.audit_path = self.data_dir / "audit.jsonl"
        self.strictness = (
            ApprovalStrictness.STRICT
            if strictness.lower() == "strict"
            else ApprovalStrictness.BALANCED
        )

    def ensure_dirs(self) -> None:
        self.approvals_dir.mkdir(parents=True, exist_ok=True)
        self.snapshots_dir.mkdir(parents=True, exist_ok=True)

    def append_audit(self, event: dict[str, Any]) -> None:
        self.ensure_dirs()
        record = {"ts": time.time(), "pydantic_ai": HAS_PYDANTIC_AI, **event}
        serialized = redact_secrets(json.dumps(record, ensure_ascii=False))
        with self.audit_path.open("a", encoding="utf-8") as fh:
            fh.write(serialized + "\n")

    @staticmethod
    def is_tier3_blocked(command: str) -> str | None:
        low = command.strip().lower()
        for pat in _BLOCKED_PATTERNS:
            if pat.search(low):
                return f"Blocked Tier 3 privileged/destructive pattern: {pat.pattern}"
        return None

    def classify_shell(self, command: str) -> ActionTier:
        if self.is_tier3_blocked(command):
            return ActionTier.DESTRUCTIVE_PRIVILEGED
        stripped = command.strip()
        if not stripped:
            return ActionTier.READ_ONLY
        first = stripped.split()[0].rsplit("/", 1)[-1]
        if any(tok in stripped for tok in ("&&", "||", ";", "|", ">", "<", "$(", "`")):
            return ActionTier.IMPACTFUL
        if first in _SAFE_READONLY_CMDS:
            if first == "systemctl" and any(
                mut in stripped for mut in ("start", "stop", "restart", "enable", "disable")
            ):
                return ActionTier.IMPACTFUL
            if first == "hyprctl" and "dispatch" in stripped:
                return ActionTier.REVERSIBLE
            if first == "quickshell" and "ipc" in stripped and "call" in stripped:
                return ActionTier.REVERSIBLE
            return ActionTier.READ_ONLY
        return ActionTier.IMPACTFUL

    def classify_tool(self, tool_name: str, args: dict[str, Any]) -> ActionTier:
        if tool_name in (
            "read_file",
            "list_dir",
            "system_diagnostics",
            "active_window",
            "read_memory",
        ):
            return ActionTier.READ_ONLY
        if tool_name in ("notify", "copy_clipboard", "set_wallpaper"):
            return ActionTier.REVERSIBLE
        if tool_name in ("write_file", "edit_file"):
            target = str(args.get("path", "")).strip()
            if target.startswith(("/etc", "/usr", "/boot", "/var", "/root")):
                return ActionTier.DESTRUCTIVE_PRIVILEGED
            return ActionTier.IMPACTFUL
        if tool_name == "run_shell":
            return self.classify_shell(str(args.get("command", "")))
        return ActionTier.IMPACTFUL

    def requires_approval(self, tier: ActionTier) -> bool:
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            raise PermissionError("Tier 3 privileged/destructive action is strictly blocked")
        if self.strictness == ApprovalStrictness.STRICT:
            return tier >= ActionTier.REVERSIBLE
        return tier >= ActionTier.IMPACTFUL

    def create_snapshot(self, file_path: Path) -> Path | None:
        if not file_path.is_file():
            return None
        self.ensure_dirs()
        ts = time.strftime("%Y%m%d-%H%M%S")
        digest = hashlib.sha256(str(file_path).encode()).hexdigest()[:8]
        snap = self.snapshots_dir / f"{ts}_{digest}_{file_path.name}"
        shutil.copy2(file_path, snap)
        self.append_audit({"kind": "snapshot", "source": str(file_path), "snapshot": str(snap)})
        return snap

    def queue_approval(
        self,
        tool_name: str,
        args: dict[str, Any],
        summary: str,
        diff_preview: str = "",
        prompt_context: str = "",
        *,
        tool_call_id: str = "",
        pydantic_messages_json: str = "",
        provider: str = "",
        model: str = "",
        conversation_id: str = "",
    ) -> DeferredToolRequest:
        tier = self.classify_tool(tool_name, args)
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            self.append_audit(
                {"kind": "blocked", "tool": tool_name, "tier": int(tier), "summary": summary}
            )
            raise PermissionError(f"Tier 3 blocked: {summary}")
        self.ensure_dirs()
        digest = compute_request_digest(tool_name, args, int(tier), summary)
        req = DeferredToolRequest(
            request_id=uuid.uuid4().hex[:12],
            tool_name=tool_name,
            tier=int(tier),
            summary=summary,
            args=args,
            diff_preview=diff_preview,
            prompt_context=prompt_context,
            tool_call_id=tool_call_id,
            pydantic_messages_json=pydantic_messages_json,
            provider=provider,
            model=model,
            conversation_id=conversation_id,
            args_digest=digest,
        )
        self._save_request(req)
        self.append_audit(
            {
                "kind": "approval_queued",
                "request_id": req.request_id,
                "tool": tool_name,
                "tier": req.tier,
                "summary": summary,
            }
        )
        return req

    def _request_path(self, request_id: str) -> Path:
        safe = re.sub(r"[^a-zA-Z0-9_-]", "", request_id)
        return self.approvals_dir / f"{safe}.json"

    def _save_request(self, req: DeferredToolRequest) -> None:
        self.ensure_dirs()
        target = self._request_path(req.request_id)
        tmp = target.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(asdict(req), indent=2, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, target)

    def load_request(self, request_id: str) -> DeferredToolRequest | None:
        p = self._request_path(request_id)
        if not p.is_file():
            return None
        try:
            raw = json.loads(p.read_text(encoding="utf-8"))
            return DeferredToolRequest(**raw)
        except Exception:
            return None

    def list_pending(self) -> list[DeferredToolRequest]:
        if not self.approvals_dir.is_dir():
            return []
        pending: list[DeferredToolRequest] = []
        for p in sorted(self.approvals_dir.glob("*.json")):
            try:
                raw = json.loads(p.read_text(encoding="utf-8"))
                req = DeferredToolRequest(**raw)
                if req.status == "pending":
                    pending.append(req)
            except Exception:
                continue
        return pending

    def verify_request_integrity(self, req: DeferredToolRequest) -> bool:
        """Return True iff the request still matches its queued tool/args/tier/summary digest."""
        if not req.args_digest:
            return False
        expected = compute_request_digest(req.tool_name, req.args, req.tier, req.summary)
        return req.args_digest == expected

    def resolve_approval(self, request_id: str, approve: bool) -> dict[str, Any]:
        req = self.load_request(request_id)
        if req is None:
            return {
                "ok": False,
                "error": f"Unknown request_id: {request_id}",
                "request_id": request_id,
            }
        if req.status != "pending":
            return {
                "ok": False,
                "error": f"Request {request_id} already {req.status}",
                "request_id": request_id,
                "status": req.status,
            }

        if not approve:
            req.status = "denied"
            self._save_request(req)
            self.append_audit(
                {"kind": "approval_denied", "request_id": req.request_id, "tool": req.tool_name}
            )
            return {
                "ok": True,
                "approved": False,
                "request_id": req.request_id,
                "tool": req.tool_name,
                "output": "Action denied by user.",
            }

        if not self.verify_request_integrity(req):
            req.status = "invalidated"
            self._save_request(req)
            self.append_audit(
                {
                    "kind": "approval_tampered",
                    "request_id": req.request_id,
                    "tool": req.tool_name,
                }
            )
            return {
                "ok": False,
                "approved": False,
                "request_id": req.request_id,
                "tool": req.tool_name,
                "error": "Approval invalidated: operation parameters changed after queuing.",
            }

        req.status = "approved"
        self._save_request(req)
        self.append_audit(
            {"kind": "approval_granted", "request_id": req.request_id, "tool": req.tool_name}
        )
        if req.args.get("external_hook"):
            return {
                "ok": True,
                "approved": True,
                "request_id": req.request_id,
                "tool": req.tool_name,
                "output": f"Approved external CLI hook ({req.tool_name})",
            }
        res = self.execute_tool(req.tool_name, req.args, preapproved=True)
        req.status = "executed" if res.get("ok") else "failed"
        self._save_request(req)
        return {
            "ok": bool(res.get("ok")),
            "approved": True,
            "request_id": req.request_id,
            "tool": req.tool_name,
            "output": res.get("output", ""),
            "snapshot": res.get("snapshot", ""),
        }

    def execute_tool(
        self,
        tool_name: str,
        args: dict[str, Any],
        *,
        preapproved: bool = False,
        prompt_context: str = "",
    ) -> dict[str, Any]:
        tier = self.classify_tool(tool_name, args)
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            raise PermissionError("Tier 3 privileged/destructive action is strictly blocked")

        if not preapproved and self.requires_approval(tier):
            summary = f"{tool_name}: " + json.dumps(args, ensure_ascii=False)[:180]
            diff = ""
            if tool_name in ("write_file", "edit_file"):
                target_p = Path(str(args.get("path", ""))).expanduser()
                summary = f"Modify file {target_p}"
                diff = build_unified_diff(
                    target_p,
                    new_content=str(args.get("content", "")),
                    replace_target=str(args.get("target", "")),
                    replacement=str(args.get("replacement", "")),
                )
            elif tool_name == "run_shell":
                summary = f"Run command: {args.get('command', '')}"
            req = self.queue_approval(
                tool_name=tool_name,
                args=args,
                summary=summary,
                diff_preview=diff,
                prompt_context=prompt_context,
            )
            return {"ok": True, "deferred": True, "request": req}

        if tool_name == "read_file":
            p = Path(str(args.get("path", ""))).expanduser()
            if not p.is_file():
                return {"ok": False, "output": f"File not found: {p}"}
            txt = p.read_text(encoding="utf-8", errors="replace")[:16000]
            self.append_audit({"kind": "tool_exec", "tool": "read_file", "path": str(p)})
            return {"ok": True, "output": txt}

        if tool_name == "write_file":
            p = Path(str(args.get("path", ""))).expanduser()
            content = str(args.get("content", ""))
            snap = self.create_snapshot(p)
            p.parent.mkdir(parents=True, exist_ok=True)
            tmp = p.with_name(p.name + ".sidr-tmp")
            tmp.write_text(content, encoding="utf-8")
            os.replace(tmp, p)
            self.append_audit(
                {
                    "kind": "tool_exec",
                    "tool": "write_file",
                    "path": str(p),
                    "snapshot": str(snap) if snap else "",
                }
            )
            return {
                "ok": True,
                "output": f"Wrote {len(content)} chars to {p}",
                "snapshot": str(snap) if snap else "",
            }

        if tool_name == "edit_file":
            p = Path(str(args.get("path", ""))).expanduser()
            if not p.is_file():
                return {"ok": False, "output": f"File not found: {p}"}
            target_str = str(args.get("target", ""))
            replacement = str(args.get("replacement", ""))
            raw = p.read_text(encoding="utf-8")
            if target_str not in raw:
                return {"ok": False, "output": "Target text not found in file"}
            snap = self.create_snapshot(p)
            updated = raw.replace(target_str, replacement, 1)
            tmp = p.with_name(p.name + ".sidr-tmp")
            tmp.write_text(updated, encoding="utf-8")
            os.replace(tmp, p)
            self.append_audit(
                {
                    "kind": "tool_exec",
                    "tool": "edit_file",
                    "path": str(p),
                    "snapshot": str(snap) if snap else "",
                }
            )
            return {
                "ok": True,
                "output": f"Edited {p}",
                "snapshot": str(snap) if snap else "",
            }

        if tool_name == "run_shell":
            cmd = str(args.get("command", "")).strip()
            blocked = self.is_tier3_blocked(cmd)
            if blocked:
                raise PermissionError(blocked)
            proc = subprocess.run(
                ["sh", "-c", cmd],
                capture_output=True,
                text=True,
                timeout=12,
                check=False,
            )
            combined = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
            self.append_audit(
                {
                    "kind": "tool_exec",
                    "tool": "run_shell",
                    "command": cmd,
                    "returncode": proc.returncode,
                }
            )
            return {
                "ok": proc.returncode == 0,
                "output": combined.strip()[:12000] or f"(exit {proc.returncode})",
            }

        return {"ok": False, "output": f"Unsupported tool: {tool_name}"}
