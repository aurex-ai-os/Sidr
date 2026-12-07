"""4-Tier SafetyBroker orchestrating policy, paths, HMAC approvals, sandboxing & audit."""

from __future__ import annotations

import hashlib
import json
import shutil
import time
from collections.abc import Callable, Iterable
from enum import IntEnum
from pathlib import Path
from typing import TYPE_CHECKING, Any

from ai_shell.config import ActionTier, ComputerUseConfig, ResearchConfig, ShellConfig
from sidr_ai import HAS_PYDANTIC_AI
from sidr_ai.developer.git_ops import git_prepare_commit
from sidr_ai.developer.workspace import resolve_confined_project_root
from sidr_ai.providers import collect_offline_diagnostics
from sidr_ai.providers.capabilities import ModelCapabilities
from sidr_ai.research.fetch import is_allowed_loopback_target, is_loopback_endpoint_url
from sidr_ai.tools.filesystem import build_unified_diff
from sidr_ai.tools.schemas import ToolExecutionContext

if TYPE_CHECKING:
    from sidr_ai.tools.registry import ToolRegistry

from .approvals import (
    DEFAULT_APPROVAL_TTL_S,
    ApprovalStore,
    DeferredToolRequest,
    DeferredToolRequests,
    compute_request_digest,
)
from .audit import AuditLogger, EmergencyStopError, EmergencyStopLatch
from .paths import SYSTEM_PROTECTED_ROOTS, PathPolicy
from .redaction import redact_payload, redact_secrets
from .sandbox import SandboxedShellExecutor, inspect_shell_command

_IMPORT_DEFAULT_DATA_DIR = Path.home() / ".local" / "share" / "sidr"
DEFAULT_DATA_DIR = _IMPORT_DEFAULT_DATA_DIR


def default_data_dir() -> Path:
    """Resolve Sidr data dir, honoring patched `DEFAULT_DATA_DIR` or dynamic `$HOME`."""
    if DEFAULT_DATA_DIR != _IMPORT_DEFAULT_DATA_DIR:
        return DEFAULT_DATA_DIR
    return Path.home() / ".local" / "share" / "sidr"


class ApprovalStrictness(IntEnum):
    """Configures which tiers pause for explicit human approval."""

    BALANCED = 1  # Tier 0-1 autonomous, Tier 2 requires approval, Tier 3 blocked
    STRICT = 0  # Only Tier 0 autonomous, Tier 1+ requires approval, Tier 3 blocked


class SafetyBroker:
    """Central policy enforcement point for all Sidr tools, approvals, sandboxing & audits."""

    def __init__(
        self,
        data_dir: Path | None = None,
        strictness: str = "balanced",
        *,
        config: ShellConfig | None = None,
        working_dir: Path | None = None,
        approval_ttl_s: float = DEFAULT_APPROVAL_TTL_S,
        sandbox_mode: str = "auto",
        shell_timeout_s: float = 12.0,
        max_output_chars: int = 12000,
        clock: Callable[[], float] | None = None,
        registry: ToolRegistry | None = None,
        extra_secrets: Iterable[str] = (),
    ) -> None:
        self.data_dir = (data_dir or default_data_dir()).expanduser()
        self.approvals_dir = self.data_dir / "approvals"
        self.snapshots_dir = self.data_dir / "snapshots"
        self.audit_path = self.data_dir / "audit.jsonl"
        self.clock = clock or time.time
        self.config = config
        self.strictness = (
            ApprovalStrictness.STRICT
            if strictness.lower() == "strict"
            else ApprovalStrictness.BALANCED
        )
        self.working_dir = (working_dir or Path.cwd()).expanduser().resolve(strict=False)
        self.extra_secrets: set[str] = {s for s in extra_secrets if len(s) >= 6}

        protected_roots: tuple[str, ...] = SYSTEM_PROTECTED_ROOTS
        if config is not None:
            merged_roots = list(SYSTEM_PROTECTED_ROOTS)
            for rp in config.safety.protected_paths:
                if rp not in merged_roots:
                    merged_roots.append(rp)
            protected_roots = tuple(merged_roots)
            self.local_only = bool(config.safety.local_only)
            self.audit_log_enabled = bool(config.safety.audit_log_enabled)
            self.max_autonomous_tier = min(
                ActionTier(int(self.strictness)),
                config.safety.max_autonomous_tier,
            )
        else:
            self.local_only = True
            self.audit_log_enabled = True
            self.max_autonomous_tier = ActionTier(int(self.strictness))

        self.computer_use: ComputerUseConfig = (
            config.computer_use if config is not None else ComputerUseConfig()
        )
        self.research: ResearchConfig = (
            config.research if config is not None else ResearchConfig()
        )
        self.selected_model_capabilities: ModelCapabilities | None = None
        self.event_sink: Callable[..., Any] | None = None
        self.mcp_policy_check: Callable[[str, dict[str, Any]], str | None] | None = None

        self.path_policy = PathPolicy(
            protected_roots=protected_roots,
            working_dir=self.working_dir,
        )
        self.shell_executor = SandboxedShellExecutor(
            working_dir=self.working_dir,
            timeout_s=shell_timeout_s,
            max_output_chars=max_output_chars,
            sandbox_mode=sandbox_mode,
        )
        self.approval_store = ApprovalStore(
            self.data_dir, ttl_s=approval_ttl_s, clock=self.clock
        )
        self.emergency_stop = EmergencyStopLatch(self.data_dir, clock=self.clock)
        self.audit_logger = AuditLogger(
            self.data_dir, extra_secrets=self.extra_secrets, clock=self.clock
        )
        if registry is not None:
            self.registry = registry
        else:
            from sidr_ai.tools.registry import create_default_registry

            self.registry = create_default_registry()

    def set_extra_secrets(self, secrets: Iterable[str]) -> None:
        self.extra_secrets.update(s for s in secrets if len(s) >= 6)
        self.audit_logger.extra_secrets = tuple(self.extra_secrets)

    def ensure_dirs(self) -> None:
        self.approvals_dir.mkdir(parents=True, exist_ok=True)
        self.snapshots_dir.mkdir(parents=True, exist_ok=True)

    def _tool_context(self, *, preapproved: bool = False) -> ToolExecutionContext:
        return ToolExecutionContext(
            path_policy=self.path_policy,
            shell_executor=self.shell_executor,
            create_snapshot=self.create_snapshot,
            collect_diagnostics=collect_offline_diagnostics,
            working_dir=self.working_dir,
            computer_use_config=self.computer_use,
            research_config=self.research,
            local_only=self.local_only,
            data_dir=self.data_dir,
            extra_secrets=tuple(self.extra_secrets),
            allowed_project_roots=(
                tuple(self.config.agents.allowed_project_roots)
                if self.config is not None
                else ()
            ),
            is_emergency_stopped=self.is_emergency_stopped,
            model_capabilities=self.selected_model_capabilities,
            emit_event=self.event_sink,
            preapproved=preapproved,
        )

    def check_tool_policy(self, tool_name: str, args: dict[str, Any]) -> str | None:
        """Return a block reason string if hard config policy forbids `tool_name`."""
        if tool_name.startswith("mcp.") and self.mcp_policy_check is not None:
            mcp_block = self.mcp_policy_check(tool_name, args)
            if mcp_block is not None:
                return mcp_block
        research_tools = {
            "web_search",
            "fetch_webpage",
            "research_topic",
            "index_documents",
            "search_documents",
        }
        if tool_name.startswith("dev_"):
            allowed_roots = (
                tuple(self.config.agents.allowed_project_roots)
                if self.config is not None
                else ()
            )
            raw_root = str(args.get("project_root", "") or "").strip()
            try:
                resolve_confined_project_root(
                    raw_root or self.working_dir,
                    path_policy=self.path_policy,
                    working_dir=self.working_dir,
                    allowed_project_roots=allowed_roots,
                )
            except (PermissionError, FileNotFoundError, ValueError) as exc:
                return f"BLOCKED (scope): {exc}"
        if tool_name in research_tools:
            if not self.research.enabled:
                return "BLOCKED: research subsystem is disabled (research.enabled=false)."
            if self.local_only and tool_name == "fetch_webpage":
                url = str(args.get("url", ""))
                allowed_loopback = (
                    (self.research.searxng_url,)
                    if (
                        self.research.searxng_url
                        and is_loopback_endpoint_url(self.research.searxng_url)
                    )
                    else ()
                )
                if not is_allowed_loopback_target(url, allowed_loopback):
                    return (
                        "BLOCKED: external web fetch denied while safety.local_only=true "
                        "(only configured loopback SearXNG endpoints are permitted)."
                    )
            if self.local_only and tool_name == "web_search":
                req_prov = str(
                    args.get("provider") or self.research.search_provider or "auto"
                ).strip().lower()
                if req_prov in ("duckduckgo", "brave"):
                    return (
                        f"BLOCKED: external web search provider '{req_prov}' denied "
                        "(safety.local_only=true)."
                    )
                if not (
                    self.research.searxng_url
                    and is_loopback_endpoint_url(self.research.searxng_url)
                ):
                    return (
                        "BLOCKED: external web search denied while safety.local_only=true "
                        "(configure a loopback research.searxng_url or disable local_only)."
                    )
        desktop_tools = {
            "desktop_context",
            "capture_screen",
            "ocr_screen",
            "analyze_screen",
            "desktop_window_action",
            "desktop_input_action",
        }
        if tool_name not in desktop_tools:
            return None
        if not self.computer_use.enabled:
            return "BLOCKED: computer_use is disabled (computer_use.enabled=false)."
        if tool_name == "desktop_input_action" and not self.computer_use.allow_input_control:
            return (
                "BLOCKED: desktop input injection is disabled "
                "(computer_use.allow_input_control=false)."
            )
        if tool_name == "analyze_screen":
            caps = self.selected_model_capabilities
            if bool(args.get("allow_cloud")) and (
                self.local_only or not self.computer_use.allow_cloud_vision
            ):
                why = "safety.local_only=true" if self.local_only else "allow_cloud_vision=false"
                return f"BLOCKED: cloud vision analysis disabled ({why})."
            if caps is not None:
                # Lazy import breaks tools -> computer_use -> security -> vision cycle
                from sidr_ai.computer_use.vision import validate_vision_policy

                ok, reason = validate_vision_policy(
                    caps,
                    local_only=self.local_only,
                    allow_cloud_vision=self.computer_use.allow_cloud_vision,
                    computer_use_enabled=self.computer_use.enabled,
                    user_consent=True,
                )
                if not ok:
                    return f"BLOCKED: vision analysis denied ({reason})."
        return None

    # ------------------------------------------------------------------
    # Audit & Emergency Stop
    # ------------------------------------------------------------------
    def append_audit(self, event: dict[str, Any]) -> None:
        if not self.audit_log_enabled:
            return
        self.ensure_dirs()
        self.audit_logger.append(event, pydantic_ai_available=HAS_PYDANTIC_AI)

    def verify_audit_log(self) -> tuple[bool, list[str]]:
        return self.audit_logger.verify_chain()

    def is_emergency_stopped(self) -> bool:
        return self.emergency_stop.is_stopped()

    def emergency_stop_status(self) -> dict[str, Any]:
        return self.emergency_stop.status()

    def ensure_not_stopped(self) -> None:
        self.emergency_stop.assert_active()

    def trigger_emergency_stop(
        self, reason: str = "Emergency stop triggered", *, triggered_by: str = "cli"
    ) -> dict[str, Any]:
        self.ensure_dirs()
        state = self.emergency_stop.trigger(reason, triggered_by=triggered_by)
        self.append_audit(
            {
                "kind": "emergency_stop_triggered",
                "reason": state.get("reason", ""),
                "triggered_by": triggered_by,
            }
        )
        return state

    def clear_emergency_stop(self, *, cleared_by: str = "cli") -> dict[str, Any]:
        state = self.emergency_stop.clear(cleared_by=cleared_by)
        self.append_audit(
            {
                "kind": "emergency_stop_cleared",
                "was_stopped": state.get("was_stopped", False),
                "cleared_by": cleared_by,
            }
        )
        return state

    # ------------------------------------------------------------------
    # Risk Classification & Snapshots
    # ------------------------------------------------------------------
    def is_tier3_blocked(self, command: str) -> str | None:
        inspection = inspect_shell_command(
            command, path_policy=self.path_policy, working_dir=self.working_dir
        )
        return inspection.blocked_reason

    def classify_shell(self, command: str) -> ActionTier:
        return inspect_shell_command(
            command, path_policy=self.path_policy, working_dir=self.working_dir
        ).tier

    def classify_tool(self, tool_name: str, args: dict[str, Any]) -> ActionTier:
        if self.registry.get(tool_name) is not None:
            return self.registry.classify(tool_name, args, self._tool_context())
        if tool_name in ("list_dir", "active_window", "read_memory"):
            return ActionTier.READ_ONLY
        if tool_name in ("notify", "copy_clipboard", "set_wallpaper"):
            return ActionTier.REVERSIBLE
        return ActionTier.IMPACTFUL

    def requires_approval(self, tier: ActionTier) -> bool:
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            raise PermissionError("Tier 3 privileged/destructive action is strictly blocked")
        return tier > self.max_autonomous_tier

    def create_snapshot(self, file_path: Path) -> Path | None:
        canonical = file_path.expanduser().resolve(strict=False)
        if not canonical.is_file():
            return None
        self.ensure_dirs()
        ts = time.strftime("%Y%m%d-%H%M%S", time.gmtime(self.clock()))
        digest = hashlib.sha256(str(canonical).encode()).hexdigest()[:8]
        snap = self.snapshots_dir / f"{ts}_{digest}_{canonical.name}"
        shutil.copy2(canonical, snap)
        self.append_audit({"kind": "snapshot", "source": str(canonical), "snapshot": str(snap)})
        return snap

    # ------------------------------------------------------------------
    # HMAC-Protected Approvals & Single-Use Resolution
    # ------------------------------------------------------------------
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
        self.ensure_not_stopped()
        tier = self.classify_tool(tool_name, args)
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            self.append_audit(
                {"kind": "blocked", "tool": tool_name, "tier": int(tier), "summary": summary}
            )
            raise PermissionError(f"Tier 3 blocked: {summary}")
        self.ensure_dirs()
        req = self.approval_store.create_and_save(
            tool_name=tool_name,
            tier=int(tier),
            args=args,
            summary=summary,
            diff_preview=diff_preview,
            prompt_context=prompt_context,
            tool_call_id=tool_call_id,
            pydantic_messages_json=pydantic_messages_json,
            provider=provider,
            model=model,
            conversation_id=conversation_id,
        )
        self.append_audit(
            {
                "kind": "approval_queued",
                "request_id": req.request_id,
                "tool": tool_name,
                "tier": req.tier,
                "expires_at": req.expires_at,
                "summary": summary,
            }
        )
        return req

    def _request_path(self, request_id: str) -> Path:
        return self.approval_store.request_path(request_id)

    def _save_request(self, req: DeferredToolRequest) -> None:
        self.approval_store.save_request(req)

    def load_request(self, request_id: str) -> DeferredToolRequest | None:
        return self.approval_store.load_request(request_id)

    def list_pending(self) -> list[DeferredToolRequest]:
        return self.approval_store.list_pending()

    def verify_request_integrity(self, req: DeferredToolRequest) -> bool:
        """Return True iff the request passes SHA-256 digest AND HMAC signature verification."""
        ok, _ = self.approval_store.verify_integrity(req)
        return ok

    def claim_approval(
        self, request_id: str, *, approve: bool
    ) -> tuple[str, DeferredToolRequest | None, str]:
        """Atomically verify & claim a pending request before execution/resumption."""
        if approve:
            self.ensure_not_stopped()
        outcome, req, reason = self.approval_store.claim_resolution(request_id, approve=approve)
        if outcome == "tampered" and req is not None:
            self.append_audit(
                {"kind": "approval_tampered", "request_id": req.request_id, "tool": req.tool_name}
            )
        elif outcome == "expired" and req is not None:
            self.append_audit(
                {"kind": "approval_expired", "request_id": req.request_id, "tool": req.tool_name}
            )
        elif outcome == "denied" and req is not None:
            self.append_audit(
                {"kind": "approval_denied", "request_id": req.request_id, "tool": req.tool_name}
            )
        elif outcome == "approved" and req is not None:
            self.append_audit(
                {"kind": "approval_granted", "request_id": req.request_id, "tool": req.tool_name}
            )
        return (outcome, req, reason)

    def set_request_terminal_status(self, request_id: str, status: str) -> None:
        self.approval_store.set_terminal_status(request_id, status)

    def resolve_approval(self, request_id: str, approve: bool) -> dict[str, Any]:
        if approve and self.is_emergency_stopped():
            st = self.emergency_stop_status()
            return {
                "ok": False,
                "approved": False,
                "stopped": True,
                "request_id": request_id,
                "error": f"Execution halted by emergency stop ({st.get('reason', 'stopped')}).",
            }

        outcome, req, reason = self.claim_approval(request_id, approve=approve)
        if outcome in ("missing", "already_resolved"):
            resp: dict[str, Any] = {
                "ok": False,
                "error": reason,
                "request_id": request_id,
            }
            if req is not None:
                resp["status"] = req.status
            return resp

        if outcome in ("tampered", "expired") and req is not None:
            return {
                "ok": False,
                "approved": False,
                "request_id": req.request_id,
                "tool": req.tool_name,
                "status": req.status,
                "error": reason,
            }

        if outcome == "denied" and req is not None:
            return {
                "ok": True,
                "approved": False,
                "request_id": req.request_id,
                "tool": req.tool_name,
                "output": "Action denied by user.",
            }

        assert req is not None
        if req.args.get("external_hook"):
            return {
                "ok": True,
                "approved": True,
                "request_id": req.request_id,
                "tool": req.tool_name,
                "output": f"Approved external CLI hook ({req.tool_name})",
            }

        res = self.execute_tool(req.tool_name, req.args, preapproved=True)
        self.set_request_terminal_status(req.request_id, "executed" if res.get("ok") else "failed")
        return {
            "ok": bool(res.get("ok")),
            "approved": True,
            "request_id": req.request_id,
            "tool": req.tool_name,
            "output": res.get("output", ""),
            "snapshot": res.get("snapshot", ""),
        }

    # ------------------------------------------------------------------
    # Unified Registry-Backed Tool Execution
    # ------------------------------------------------------------------
    def _build_approval_summary(self, tool_name: str, args: dict[str, Any]) -> tuple[str, str]:
        if tool_name in ("write_file", "edit_file"):
            res = self.path_policy.resolve_path(
                str(args.get("path", "")), working_dir=self.working_dir
            )
            diff = build_unified_diff(
                res.canonical,
                new_content=str(args.get("content", "")),
                replace_target=str(args.get("target", "")),
                replacement=str(args.get("replacement", "")),
            )
            return (f"Modify file {res.canonical}", diff)
        if tool_name == "dev_git_commit":
            allowed_roots = (
                tuple(self.config.agents.allowed_project_roots)
                if self.config is not None
                else ()
            )
            try:
                preview = git_prepare_commit(
                    str(args.get("project_root", "") or "").strip() or self.working_dir,
                    str(args.get("message", "") or ""),
                    stage_paths=list(args.get("stage_paths") or []),
                    stage_all=bool(args.get("stage_all", False)),
                    force=bool(args.get("force", False)),
                    amend=bool(args.get("amend", False)),
                    path_policy=self.path_policy,
                    working_dir=self.working_dir,
                    allowed_project_roots=allowed_roots,
                    extra_secrets=self.extra_secrets,
                )
                return (
                    str(preview.get("summary") or f"Git commit: {args.get('message', '')}"),
                    str(preview.get("diff_preview") or ""),
                )
            except Exception as exc:
                return (f"Git commit preview ({args.get('message', '')}): {exc}", "")
        if tool_name == "dev_git_branch":
            action = str(args.get("action", "create"))
            branch_name = str(args.get("branch_name", ""))
            return (f"Git branch {action}: {branch_name}".strip(), "")
        if tool_name == "dev_run_tests":
            cmd = str(args.get("command", "") or args.get("kind", "auto"))
            return (f"Run developer command ({cmd})", "")
        if tool_name == "run_shell":
            return (f"Run command: {args.get('command', '')}", "")
        if tool_name == "read_file":
            res = self.path_policy.resolve_path(
                str(args.get("path", "")), working_dir=self.working_dir
            )
            return (f"Read protected path {res.canonical}", "")
        return (f"{tool_name}: " + json.dumps(args, ensure_ascii=False)[:180], "")

    def execute_tool(
        self,
        tool_name: str,
        args: dict[str, Any],
        *,
        preapproved: bool = False,
        prompt_context: str = "",
        conversation_id: str = "",
        redact_output: bool = False,
    ) -> dict[str, Any]:
        self.ensure_not_stopped()

        spec = self.registry.get(tool_name)
        if spec is None:
            return {"ok": False, "output": f"Unsupported tool: {tool_name}"}

        validated_args = self.registry.validate_args(tool_name, args)
        policy_block = self.check_tool_policy(tool_name, validated_args)
        if policy_block is not None:
            self.append_audit(
                {
                    "kind": "blocked",
                    "tool": tool_name,
                    "reason": policy_block,
                    "args": validated_args,
                }
            )
            return {"ok": False, "blocked": True, "output": policy_block}

        tier = self.classify_tool(tool_name, validated_args)
        if tier >= ActionTier.DESTRUCTIVE_PRIVILEGED:
            self.append_audit(
                {
                    "kind": "blocked",
                    "tool": tool_name,
                    "tier": int(tier),
                    "args": validated_args,
                }
            )
            raise PermissionError("Tier 3 privileged/destructive action is strictly blocked")

        if not preapproved and self.requires_approval(tier):
            summary, diff = self._build_approval_summary(tool_name, validated_args)
            req = self.queue_approval(
                tool_name=tool_name,
                args=validated_args,
                summary=summary,
                diff_preview=diff,
                prompt_context=prompt_context,
                conversation_id=conversation_id,
            )
            return {"ok": True, "deferred": True, "request": req}

        result = self.registry.execute(
            tool_name, validated_args, self._tool_context(preapproved=preapproved)
        )
        audit_entry: dict[str, Any] = {
            "kind": "tool_exec",
            "tool": tool_name,
            "tier": int(tier),
        }
        for key in ("path", "snapshot", "command", "returncode", "backend"):
            if key in result and result[key] != "":
                audit_entry[key] = result[key]
        if tool_name == "code_eval":
            audit_entry["expr"] = str(validated_args.get("expression", ""))[:200]
        self.append_audit(audit_entry)

        if redact_output and "output" in result and isinstance(result["output"], str):
            result["output"] = redact_secrets(result["output"], extra_secrets=self.extra_secrets)
        return result


__all__ = [
    "ApprovalStrictness",
    "ApprovalStore",
    "AuditLogger",
    "DEFAULT_APPROVAL_TTL_S",
    "DEFAULT_DATA_DIR",
    "DeferredToolRequest",
    "DeferredToolRequests",
    "EmergencyStopError",
    "EmergencyStopLatch",
    "PathPolicy",
    "SafetyBroker",
    "SandboxedShellExecutor",
    "build_unified_diff",
    "compute_request_digest",
    "inspect_shell_command",
    "redact_payload",
    "redact_secrets",
]
