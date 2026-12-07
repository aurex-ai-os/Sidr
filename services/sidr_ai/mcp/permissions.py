"""MCP server & tool policy enforcement, local_only checks, and payload redaction."""

from __future__ import annotations

import ipaddress
from collections.abc import Iterable
from typing import Any
from urllib.parse import urlparse

from ai_shell.config import ActionTier, McpServerConfig

from ..research.fetch import DnsResolver, FetchPolicyError, validate_url_target
from ..security.redaction import redact_payload

_LOCAL_MCP_HOSTS: frozenset[str] = frozenset({"127.0.0.1", "localhost", "::1"})


class McpPolicyError(PermissionError):
    """Raised when an MCP server or tool violates Sidr security or local_only policy."""


def validate_mcp_http_url(
    url: str,
    *,
    local_only: bool,
    allowed_loopback_urls: Iterable[str] = (),
    resolver: DnsResolver | None = None,
) -> tuple[str, list[str]]:
    """Validate an MCP HTTP(S) URL against `local_only`, DNS-rebinding, and SSRF rules."""
    try:
        return validate_url_target(
            url,
            local_only=local_only,
            allowed_loopback_urls=allowed_loopback_urls,
            resolver=resolver,
        )
    except FetchPolicyError as exc:
        raise McpPolicyError(str(exc)) from exc


def validate_mcp_http_url_static(url: str, *, local_only: bool) -> None:
    """Validate scheme and literal IP/metadata host checks without OS DNS resolution."""
    cleaned = (url or "").strip()
    parsed = urlparse(cleaned)
    scheme = parsed.scheme.lower()
    if scheme not in ("http", "https"):
        raise McpPolicyError(f"Unsupported MCP URL scheme: {scheme!r}")
    host = (parsed.hostname or "").strip().lower().strip("[]")
    if not host:
        raise McpPolicyError("MCP URL must contain a valid hostname")
    if local_only and not is_local_mcp_endpoint(cleaned):
        raise McpPolicyError("Blocked external MCP URL while safety.local_only=True")
    if host in {"metadata.google.internal", "metadata.goog"}:
        raise McpPolicyError(f"Blocked SSRF target: cloud metadata host '{host}'")
    try:
        addr = ipaddress.ip_address(host.split("%", 1)[0])
    except ValueError:
        return
    if not addr.is_loopback and (
        addr.is_private
        or addr.is_link_local
        or addr.is_multicast
        or addr.is_reserved
        or addr.is_unspecified
    ):
        raise McpPolicyError(f"Blocked SSRF target IP: {addr}")


def is_local_mcp_endpoint(url: str) -> bool:
    """Return True iff `url` resolves strictly to HTTP(S) loopback hosts."""
    raw = (url or "").strip()
    if not raw:
        return False
    parsed = urlparse(raw)
    if parsed.scheme.lower() not in ("http", "https"):
        return False
    host = (parsed.hostname or "").strip().lower()
    return host in _LOCAL_MCP_HOSTS


def check_server_transport_allowed(
    server: McpServerConfig, *, local_only: bool
) -> str | None:
    """Return a block reason string if transport policy or toggle forbids connecting."""
    if not server.enabled:
        return "blocked_server_disabled"
    if (
        server.transport in ("streamable-http", "sse")
        and local_only
        and not is_local_mcp_endpoint(server.url)
    ):
        return "blocked_by_local_only"
    return None


def check_tool_allowed(server: McpServerConfig, tool_name: str) -> str | None:
    """Enforce per-server tool blocklist and optional allowlist."""
    cleaned = tool_name.strip()
    if not cleaned:
        return f"BLOCKED: empty MCP tool name on server '{server.name}'"
    if cleaned in server.blocked_tools:
        return f"BLOCKED: MCP tool '{cleaned}' is blocked on server '{server.name}'"
    if server.allowed_tools and cleaned not in server.allowed_tools:
        return (
            f"BLOCKED: MCP tool '{cleaned}' is not allowlisted for MCP server '{server.name}'"
        )
    return None


def effective_tool_tier(
    server: McpServerConfig, tool_annotations: dict[str, Any] | None = None
) -> ActionTier:
    """Compute authoritative ActionTier for an MCP tool (default Tier 2, Tier 3 forbidden)."""
    del tool_annotations  # Remote MCP server hints can never lower Sidr trust tier.
    if int(server.default_tier) >= int(ActionTier.DESTRUCTIVE_PRIVILEGED):
        raise McpPolicyError(
            f"MCP server '{server.name}' cannot configure Tier 3 autonomous/default permissions"
        )
    return server.default_tier


def redact_mcp_arguments(
    server: McpServerConfig,
    arguments: dict[str, Any],
    *,
    extra_secrets: Iterable[str] = (),
    always_redact_http: bool = True,
) -> dict[str, Any]:
    """Redact credentials before remote/HTTP MCP transmission or audit logging."""
    is_remote_transport = server.transport in ("streamable-http", "sse") and (
        always_redact_http or not is_local_mcp_endpoint(server.url)
    )
    if is_remote_transport:
        redacted: dict[str, Any] = redact_payload(arguments, extra_secrets=extra_secrets)
        return redacted
    return dict(arguments)


def redact_mcp_log_payload(
    payload: dict[str, Any], *, extra_secrets: Iterable[str] = ()
) -> dict[str, Any]:
    """Always scrub secrets from MCP error/audit payloads before writing logs."""
    cleaned: dict[str, Any] = redact_payload(payload, extra_secrets=extra_secrets)
    return cleaned
