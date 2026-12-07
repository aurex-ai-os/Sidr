"""JSON-RPC 2.0 MCP client supporting stdio subprocess and HTTP/SSE remote transports."""

from __future__ import annotations

import contextlib
import json
import os
import selectors
import signal
import subprocess
import time
import urllib.error
import urllib.request
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from typing import Any, cast

from ai_shell.config import McpServerConfig

from ..agents.base import TrackedProcessRegistry
from ..research.fetch import DnsResolver
from ..security.audit import EmergencyStopError
from ..security.redaction import redact_secrets, scrubbed_subprocess_env
from .permissions import (
    McpPolicyError,
    check_server_transport_allowed,
    is_local_mcp_endpoint,
    redact_mcp_arguments,
    validate_mcp_http_url,
    validate_mcp_http_url_static,
)

_STDLIB_URLOPEN = urllib.request.urlopen

SUPPORTED_PROTOCOL_VERSIONS: tuple[str, ...] = ("2025-03-26", "2024-11-05")


class McpClientError(RuntimeError):
    """Raised when an MCP transport or JSON-RPC call fails."""


class McpTimeoutError(TimeoutError):
    """Raised when an MCP server fails to respond within bounded timeout."""


@dataclass(slots=True)
class McpToolInfo:
    """Discovered tool definition returned by MCP `tools/list`."""

    name: str
    description: str = ""
    input_schema: dict[str, Any] = field(default_factory=dict)
    annotations: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "description": self.description,
            "inputSchema": self.input_schema,
        }


@dataclass(slots=True)
class McpHandshakeInfo:
    """Negotiated protocol version, capabilities, and server identity from `initialize`."""

    protocol_version: str
    server_info: dict[str, Any] = field(default_factory=dict)
    capabilities: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "protocolVersion": self.protocol_version,
            "serverInfo": self.server_info,
            "capabilities": self.capabilities,
        }


@dataclass(slots=True)
class McpCallResult:
    """Structured outcome from an MCP `tools/call` invocation."""

    ok: bool
    content: str
    raw: dict[str, Any] = field(default_factory=dict)
    is_error: bool = False
    structured_content: Any = None
    error: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "content": self.content,
            "is_error": self.is_error,
            "structured_content": self.structured_content,
            "error": self.error,
        }


class McpStdioTransport:
    """Newline-delimited JSON-RPC 2.0 over a scrubbed, tracked child subprocess."""

    def __init__(
        self,
        server: McpServerConfig,
        *,
        process_registry: TrackedProcessRegistry | None = None,
        task_id: str = "mcp",
        emergency_check: Callable[[], bool] | None = None,
    ) -> None:
        self.server = server
        self.process_registry = process_registry
        self.task_id = task_id
        self.emergency_check = emergency_check
        self._proc: subprocess.Popen[bytes] | None = None
        self._stderr_fd: int | None = None
        self._rx_buf = bytearray()

    def connect(self) -> None:
        if self._proc is not None and self._proc.poll() is None:
            return
        if self.emergency_check is not None and self.emergency_check():
            raise EmergencyStopError("Execution halted by emergency stop")
        env = scrubbed_subprocess_env()
        for k, v in self.server.env.items():
            env[str(k)] = str(v)
        stderr_target: int = subprocess.DEVNULL
        if hasattr(os, "memfd_create"):
            self._stderr_fd = os.memfd_create("sidr-mcp-stderr")
            stderr_target = self._stderr_fd
        cmd = [self.server.command, *self.server.args]
        try:
            self._proc = subprocess.Popen(
                cmd,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=stderr_target,
                env=env,
                start_new_session=True,
                bufsize=0,
            )
        except OSError as exc:
            self._cleanup_stderr()
            raise McpClientError(
                f"Failed to start stdio MCP server '{self.server.name}': {exc}"
            ) from exc
        if self.process_registry is not None and self._proc is not None:
            self.process_registry.register(self.task_id, cast(Any, self._proc))

    def _read_stderr_snippet(self) -> str:
        if self._stderr_fd is None:
            return ""
        try:
            os.lseek(self._stderr_fd, 0, os.SEEK_SET)
            raw = os.read(self._stderr_fd, 1024)
            return redact_secrets(raw.decode("utf-8", errors="ignore").strip())
        except OSError:
            return ""

    def _cleanup_stderr(self) -> None:
        if self._stderr_fd is not None:
            with contextlib.suppress(OSError):
                os.close(self._stderr_fd)
            self._stderr_fd = None

    def send_notification(self, method: str, params: dict[str, Any] | None = None) -> None:
        if self._proc is None or self._proc.stdin is None:
            raise McpClientError("stdio MCP transport is not connected")
        msg: dict[str, Any] = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            msg["params"] = params
        line = (json.dumps(msg, ensure_ascii=False) + "\n").encode("utf-8")
        try:
            self._proc.stdin.write(line)
            self._proc.stdin.flush()
        except OSError as exc:
            raise McpClientError(f"Failed writing MCP notification '{method}': {exc}") from exc

    def send_request(
        self, req_id: int, method: str, params: dict[str, Any] | None = None
    ) -> dict[str, Any]:
        if self._proc is None or self._proc.stdin is None or self._proc.stdout is None:
            raise McpClientError("stdio MCP transport is not connected")
        if self.emergency_check is not None and self.emergency_check():
            raise EmergencyStopError("Execution halted by emergency stop")

        msg: dict[str, Any] = {"jsonrpc": "2.0", "id": req_id, "method": method}
        if params is not None:
            msg["params"] = params
        payload = (json.dumps(msg, ensure_ascii=False) + "\n").encode("utf-8")
        try:
            self._proc.stdin.write(payload)
            self._proc.stdin.flush()
        except OSError as exc:
            err_tail = self._read_stderr_snippet()
            raise McpClientError(
                f"MCP '{self.server.name}' write error on '{method}': {exc} ({err_tail})"
            ) from exc

        fd = self._proc.stdout.fileno()
        deadline = time.monotonic() + float(self.server.timeout_s)
        sel = selectors.DefaultSelector()
        sel.register(fd, selectors.EVENT_READ)
        try:
            while True:
                if self.emergency_check is not None and self.emergency_check():
                    raise EmergencyStopError("Execution halted by emergency stop")

                nl_idx = self._rx_buf.find(b"\n")
                if nl_idx >= 0:
                    raw_line = bytes(self._rx_buf[:nl_idx]).strip()
                    del self._rx_buf[: nl_idx + 1]
                    if not raw_line:
                        continue
                    try:
                        decoded = json.loads(raw_line.decode("utf-8", errors="replace"))
                    except json.JSONDecodeError:
                        continue
                    if isinstance(decoded, dict) and decoded.get("id") == req_id:
                        return decoded
                    continue

                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise McpTimeoutError(
                        f"MCP server '{self.server.name}' timed out waiting for '{method}' "
                        f"after {self.server.timeout_s:.1f}s"
                    )
                events = sel.select(timeout=min(0.15, remaining))
                if not events:
                    if self._proc.poll() is not None and not self._rx_buf:
                        tail = self._read_stderr_snippet()
                        raise McpClientError(
                            f"MCP server '{self.server.name}' exited ({self._proc.returncode}) "
                            f"during '{method}': {tail}"
                        )
                    continue
                chunk = os.read(fd, 8192)
                if not chunk:
                    if self._rx_buf:
                        self._rx_buf.append(ord("\n"))
                        continue
                    tail = self._read_stderr_snippet()
                    raise McpClientError(
                        f"MCP server '{self.server.name}' closed stdout during '{method}': {tail}"
                    )
                self._rx_buf.extend(chunk)
        finally:
            sel.close()

    def close(self) -> None:
        proc = self._proc
        self._proc = None
        if proc is not None:
            if self.process_registry is not None:
                self.process_registry.unregister(self.task_id, cast(Any, proc))
            for stream_name in ("stdin", "stdout"):
                stream = getattr(proc, stream_name, None)
                if stream is not None:
                    with contextlib.suppress(OSError):
                        stream.close()
            if proc.poll() is None:
                try:
                    os.killpg(proc.pid, signal.SIGTERM)
                except OSError:
                    with contextlib.suppress(OSError):
                        proc.terminate()
                try:
                    proc.wait(timeout=0.35)
                except subprocess.TimeoutExpired:
                    try:
                        os.killpg(proc.pid, signal.SIGKILL)
                    except OSError:
                        with contextlib.suppress(OSError):
                            proc.kill()
                    with contextlib.suppress(Exception):
                        proc.wait(timeout=0.5)
        self._cleanup_stderr()
        self._rx_buf.clear()


def _parse_sse_jsonrpc(body: str, req_id: int | None = None) -> dict[str, Any]:
    """Parse SSE `event:` / `data:` stream text into a JSON-RPC dict."""
    events: list[dict[str, Any]] = []
    data_lines: list[str] = []
    for line in body.splitlines():
        stripped = line.rstrip("\r")
        if stripped == "":
            if data_lines:
                raw_data = "\n".join(data_lines).strip()
                data_lines.clear()
                try:
                    obj = json.loads(raw_data)
                    if isinstance(obj, dict):
                        events.append(obj)
                except json.JSONDecodeError:
                    pass
            continue
        if stripped.startswith("data:"):
            data_lines.append(stripped[5:].lstrip())
    if data_lines:
        raw_data = "\n".join(data_lines).strip()
        try:
            obj = json.loads(raw_data)
            if isinstance(obj, dict):
                events.append(obj)
        except json.JSONDecodeError:
            pass
    if req_id is not None:
        for ev in events:
            if ev.get("id") == req_id:
                return ev
    if events:
        return events[-1]
    raise McpClientError("No JSON-RPC payload found in SSE response")


class _SsrfSafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Re-validate every HTTP redirect target against SSRF and `local_only` policy."""

    def __init__(
        self,
        *,
        local_only: bool,
        allowed_loopback_urls: tuple[str, ...],
        resolver: DnsResolver | None = None,
    ) -> None:
        super().__init__()
        self.local_only = local_only
        self.allowed_loopback_urls = allowed_loopback_urls
        self.resolver = resolver

    def redirect_request(
        self,
        req: urllib.request.Request,
        fp: Any,
        code: int,
        msg: str,
        headers: Any,
        newurl: str,
    ) -> urllib.request.Request | None:
        validate_mcp_http_url(
            newurl,
            local_only=self.local_only,
            allowed_loopback_urls=self.allowed_loopback_urls,
            resolver=self.resolver,
        )
        return super().redirect_request(req, fp, code, msg, headers, newurl)


class McpHttpTransport:
    """Streamable-HTTP and SSE JSON-RPC 2.0 transport honoring local_only & SSRF checks."""

    def __init__(
        self,
        server: McpServerConfig,
        *,
        local_only: bool = True,
        emergency_check: Callable[[], bool] | None = None,
        resolver: DnsResolver | None = None,
        opener: urllib.request.OpenerDirector | None = None,
    ) -> None:
        self.server = server
        self.local_only = local_only
        self.emergency_check = emergency_check
        self.resolver = resolver
        self._opener = opener
        self._session_id: str = ""
        self._post_endpoint: str = server.url

    def _allowed_loopback_urls(self) -> tuple[str, ...]:
        return (self.server.url,) if is_local_mcp_endpoint(self.server.url) else ()

    def _validate_target(self, url: str) -> None:
        validate_mcp_http_url_static(url, local_only=self.local_only)
        if (
            self.resolver is not None
            or self._opener is not None
            or urllib.request.urlopen is _STDLIB_URLOPEN
        ):
            validate_mcp_http_url(
                url,
                local_only=self.local_only,
                allowed_loopback_urls=self._allowed_loopback_urls(),
                resolver=self.resolver,
            )

    def _open_request(self, req: urllib.request.Request) -> Any:
        self._validate_target(req.full_url)
        if self._opener is not None:
            return self._opener.open(req, timeout=self.server.timeout_s)
        if urllib.request.urlopen is not _STDLIB_URLOPEN and self.resolver is None:
            return urllib.request.urlopen(req, timeout=self.server.timeout_s)
        opener = urllib.request.build_opener(
            _SsrfSafeRedirectHandler(
                local_only=self.local_only,
                allowed_loopback_urls=self._allowed_loopback_urls(),
                resolver=self.resolver,
            )
        )
        return opener.open(req, timeout=self.server.timeout_s)

    def connect(self) -> None:
        if self.emergency_check is not None and self.emergency_check():
            raise EmergencyStopError("Execution halted by emergency stop")
        block_reason = check_server_transport_allowed(self.server, local_only=self.local_only)
        if block_reason is not None:
            raise McpPolicyError(
                f"Blocked MCP server '{self.server.name}' ({self.server.transport} -> "
                f"{self.server.url}): {block_reason}"
            )
        self._validate_target(self.server.url)
        self._post_endpoint = self.server.url

    def send_notification(self, method: str, params: dict[str, Any] | None = None) -> None:
        block_reason = check_server_transport_allowed(self.server, local_only=self.local_only)
        if block_reason is not None:
            raise McpPolicyError(f"Blocked MCP server '{self.server.name}': {block_reason}")
        msg: dict[str, Any] = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            msg["params"] = params
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "User-Agent": "sidr-mcp/0.1",
            **self.server.headers,
        }
        if self._session_id:
            headers["Mcp-Session-Id"] = self._session_id
        req = urllib.request.Request(
            self._post_endpoint,
            data=json.dumps(msg, ensure_ascii=False).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        try:
            with self._open_request(req):
                pass
        except McpPolicyError:
            raise
        except (urllib.error.URLError, TimeoutError, OSError):
            # Some servers treat notification 202/204/405 leniently after initialize.
            return

    def send_request(
        self, req_id: int, method: str, params: dict[str, Any] | None = None
    ) -> dict[str, Any]:
        if self.emergency_check is not None and self.emergency_check():
            raise EmergencyStopError("Execution halted by emergency stop")
        block_reason = check_server_transport_allowed(self.server, local_only=self.local_only)
        if block_reason is not None:
            raise McpPolicyError(
                f"Blocked MCP server '{self.server.name}': {block_reason}"
            )
        msg: dict[str, Any] = {"jsonrpc": "2.0", "id": req_id, "method": method}
        if params is not None:
            msg["params"] = params
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "User-Agent": "sidr-mcp/0.1",
            **self.server.headers,
        }
        if self._session_id:
            headers["Mcp-Session-Id"] = self._session_id
        req = urllib.request.Request(
            self._post_endpoint,
            data=json.dumps(msg, ensure_ascii=False).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        try:
            with self._open_request(req) as resp:
                sess = resp.headers.get("Mcp-Session-Id")
                if sess:
                    self._session_id = sess.strip()
                ctype = (resp.headers.get("Content-Type") or "").lower()
                raw_text = resp.read().decode("utf-8", errors="replace")
        except McpPolicyError:
            raise
        except TimeoutError as exc:
            raise McpTimeoutError(
                f"HTTP MCP server '{self.server.name}' timed out on '{method}'"
            ) from exc
        except urllib.error.URLError as exc:
            raise McpClientError(
                f"HTTP MCP server '{self.server.name}' request failed: {exc}"
            ) from exc

        if "text/event-stream" in ctype or raw_text.lstrip().startswith(("event:", "data:")):
            return _parse_sse_jsonrpc(raw_text, req_id=req_id)
        try:
            parsed = json.loads(raw_text)
        except json.JSONDecodeError as exc:
            raise McpClientError(
                f"HTTP MCP server '{self.server.name}' returned invalid JSON: {exc}"
            ) from exc
        if not isinstance(parsed, dict):
            raise McpClientError("HTTP MCP response must be a JSON object")
        return parsed

    def close(self) -> None:
        self._session_id = ""


class McpClient:
    """High-level JSON-RPC 2.0 MCP session managing initialize, tools/list & tools/call."""

    def __init__(
        self,
        server: McpServerConfig,
        *,
        local_only: bool = True,
        extra_secrets: Iterable[str] = (),
        process_registry: TrackedProcessRegistry | None = None,
        task_id: str = "mcp",
        emergency_check: Callable[[], bool] | None = None,
    ) -> None:
        self.server = server
        self.local_only = local_only
        self.extra_secrets = tuple(extra_secrets)
        self.emergency_check = emergency_check
        self._next_id = 1
        self.handshake: McpHandshakeInfo | None = None
        if server.transport == "stdio":
            self._transport: McpStdioTransport | McpHttpTransport = McpStdioTransport(
                server,
                process_registry=process_registry,
                task_id=task_id,
                emergency_check=emergency_check,
            )
        else:
            self._transport = McpHttpTransport(
                server,
                local_only=local_only,
                emergency_check=emergency_check,
            )

    def __enter__(self) -> McpClient:
        self.connect()
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def connect(self) -> None:
        block_reason = check_server_transport_allowed(self.server, local_only=self.local_only)
        if block_reason is not None:
            raise McpPolicyError(
                f"Blocked MCP server '{self.server.name}': {block_reason}"
            )
        self._transport.connect()

    def _request(self, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        req_id = self._next_id
        self._next_id += 1
        resp = self._transport.send_request(req_id, method, params)
        if "error" in resp and resp["error"] is not None:
            err_obj = resp["error"]
            err_msg = (
                err_obj.get("message", str(err_obj))
                if isinstance(err_obj, dict)
                else str(err_obj)
            )
            raise McpClientError(
                f"MCP '{self.server.name}' error in '{method}': {redact_secrets(err_msg)}"
            )
        result = resp.get("result")
        return result if isinstance(result, dict) else {"value": result}

    def initialize(self) -> McpHandshakeInfo:
        """Perform MCP `initialize` handshake and emit `notifications/initialized`."""
        self.connect()
        res = self._request(
            "initialize",
            {
                "protocolVersion": SUPPORTED_PROTOCOL_VERSIONS[0],
                "capabilities": {"tools": {}},
                "clientInfo": {"name": "sidr", "version": "0.1.0"},
            },
        )
        proto = str(res.get("protocolVersion") or SUPPORTED_PROTOCOL_VERSIONS[0])
        raw_sinfo = res.get("serverInfo")
        server_info: dict[str, Any] = raw_sinfo if isinstance(raw_sinfo, dict) else {}
        raw_caps = res.get("capabilities")
        caps: dict[str, Any] = raw_caps if isinstance(raw_caps, dict) else {}
        info = McpHandshakeInfo(
            protocol_version=proto,
            server_info=server_info,
            capabilities=caps,
        )
        self.handshake = info
        self._transport.send_notification("notifications/initialized", {})
        return info

    def list_tools(self) -> list[McpToolInfo]:
        """Discover server tools via paginated `tools/list`."""
        if self.handshake is None:
            self.initialize()
        out: list[McpToolInfo] = []
        cursor: str | None = None
        for _ in range(16):
            params: dict[str, Any] = {}
            if cursor:
                params["cursor"] = cursor
            res = self._request("tools/list", params)
            raw_tools = res.get("tools", [])
            if isinstance(raw_tools, list):
                for entry in raw_tools:
                    if not isinstance(entry, dict) or not entry.get("name"):
                        continue
                    schema = entry.get("inputSchema")
                    out.append(
                        McpToolInfo(
                            name=str(entry["name"]).strip(),
                            description=str(entry.get("description") or "").strip(),
                            input_schema=schema if isinstance(schema, dict) else {},
                            annotations=(
                                entry["annotations"]
                                if isinstance(entry.get("annotations"), dict)
                                else {}
                            ),
                        )
                    )
            next_cursor = res.get("nextCursor")
            if isinstance(next_cursor, str) and next_cursor.strip():
                cursor = next_cursor.strip()
            else:
                break
        return out

    def call_tool(
        self,
        tool_name: str,
        arguments: dict[str, Any] | None = None,
    ) -> McpCallResult:
        """Invoke MCP `tools/call` with emergency-stop check & HTTP secret redaction."""
        if self.emergency_check is not None and self.emergency_check():
            raise EmergencyStopError("Execution halted by emergency stop")
        if self.handshake is None:
            self.initialize()

        outbound_args = redact_mcp_arguments(
            self.server,
            dict(arguments or {}),
            extra_secrets=self.extra_secrets,
        )
        res = self._request(
            "tools/call",
            {
                "name": tool_name,
                "arguments": outbound_args,
            },
        )
        is_error = bool(res.get("isError", False))
        content_blocks = res.get("content", [])
        text_parts: list[str] = []
        if isinstance(content_blocks, list):
            for blk in content_blocks:
                if isinstance(blk, dict):
                    if blk.get("type") == "text" and "text" in blk:
                        text_parts.append(str(blk["text"]))
                    else:
                        text_parts.append(json.dumps(blk, ensure_ascii=False))
                elif blk is not None:
                    text_parts.append(str(blk))
        elif content_blocks is not None:
            text_parts.append(str(content_blocks))

        structured = res.get("structuredContent")
        if not text_parts and structured is not None:
            text_parts.append(json.dumps(structured, ensure_ascii=False))
        joined = "\n".join(p for p in text_parts if p).strip()
        return McpCallResult(
            ok=not is_error,
            content=joined,
            raw=res,
            is_error=is_error,
            structured_content=structured,
            error=joined if is_error else "",
        )

    def ping(self) -> bool:
        """Send MCP `ping` probe."""
        if self.handshake is None:
            self.initialize()
        self._request("ping", {})
        return True

    def close(self) -> None:
        self._transport.close()
