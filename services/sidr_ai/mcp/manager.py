"""MCP server lifecycle manager, health/reconnect tracking, and ToolRegistry bridge."""

from __future__ import annotations

import json
import re
import time
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any, Literal, cast

from pydantic import BaseModel, ConfigDict, Field, create_model

from ai_shell.config import (
    ActionTier,
    ConfigValidationError,
    McpServerConfig,
    ShellConfig,
    load_config,
    save_config,
)

from ..agents.base import TrackedProcessRegistry
from ..security.audit import EmergencyStopError
from ..security.redaction import redact_secrets
from ..tools.schemas import ToolExecutionContext, ToolHandler, ToolSpec
from .client import McpClient, McpToolInfo
from .permissions import (
    McpPolicyError,
    check_server_transport_allowed,
    check_tool_allowed,
    effective_tool_tier,
    redact_mcp_log_payload,
)

if TYPE_CHECKING:
    from ..security.broker import SafetyBroker
    from ..tools.registry import ToolRegistry

DEFAULT_MCP_JSON_PATH = Path.home() / ".config" / "sidr" / "mcp.json"


def _json_type_to_python(prop_schema: dict[str, Any]) -> type[Any]:
    jtype = prop_schema.get("type")
    if isinstance(jtype, list):
        non_null = [t for t in jtype if t != "null"]
        jtype = non_null[0] if non_null else "string"
    if jtype == "string":
        return str
    if jtype == "integer":
        return int
    if jtype == "number":
        return float
    if jtype == "boolean":
        return bool
    if jtype == "array":
        return list
    if jtype == "object":
        return dict
    return cast(type[Any], Any)


def _build_args_model_from_schema(
    registered_name: str, input_schema: dict[str, Any]
) -> type[BaseModel]:
    props = input_schema.get("properties")
    required = {
        str(r) for r in (input_schema.get("required") or []) if isinstance(r, str)
    }
    safe_cls_name = "McpArgs_" + re.sub(r"[^a-zA-Z0-9_]", "_", registered_name)

    if not isinstance(props, dict) or not props:
        return create_model(
            safe_cls_name,
            __config__=ConfigDict(extra="allow"),
        )

    extra_mode: Literal["forbid", "allow"] = (
        "forbid" if input_schema.get("additionalProperties") is False else "allow"
    )
    fields: dict[str, Any] = {}
    for prop_name, raw_prop in props.items():
        if not isinstance(prop_name, str) or not prop_name.isidentifier():
            continue
        prop_dict = raw_prop if isinstance(raw_prop, dict) else {}
        py_type = _json_type_to_python(prop_dict)
        desc = str(prop_dict.get("description") or "")
        if prop_name in required and "default" not in prop_dict:
            fields[prop_name] = (py_type, Field(..., description=desc))
        else:
            default_val = prop_dict.get("default")
            fields[prop_name] = (
                py_type | None if default_val is None else py_type,
                Field(default=default_val, description=desc),
            )

    if not fields:
        return create_model(
            safe_cls_name,
            __config__=ConfigDict(extra="allow"),
        )
    return create_model(
        safe_cls_name,
        __config__=ConfigDict(extra=extra_mode),
        **fields,
    )


def load_mcp_json_servers(
    path: Path | None = None,
) -> tuple[list[McpServerConfig], list[tuple[str, str]]]:
    """Load MCP server specs from ~/.config/sidr/mcp.json without spawning processes."""
    cfg_path = (path or DEFAULT_MCP_JSON_PATH).expanduser()
    if not cfg_path.is_file():
        return ([], [])
    try:
        raw = json.loads(cfg_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return ([], [("_mcp.json", f"Failed parsing {cfg_path}: {exc}")])

    servers_obj = raw.get("mcpServers") or raw.get("servers") or {}
    if not isinstance(servers_obj, dict):
        return ([], [("_mcp.json", "mcpServers must be a JSON object")])

    valid: list[McpServerConfig] = []
    invalid: list[tuple[str, str]] = []
    for name, spec in servers_obj.items():
        if not isinstance(spec, dict):
            invalid.append((str(name), "Server entry must be a JSON object"))
            continue
        transport = str(spec.get("transport") or "").strip()
        if not transport:
            transport = "streamable-http" if spec.get("url") else "stdio"
        tier_raw = spec.get("default_tier", int(ActionTier.IMPACTFUL))
        try:
            default_tier = ActionTier(int(tier_raw))
        except (TypeError, ValueError):
            invalid.append((str(name), f"Invalid default_tier: {tier_raw!r}"))
            continue
        args_raw = spec.get("args", [])
        env_raw = spec.get("env", {})
        headers_raw = spec.get("headers", {})
        allowed_raw = spec.get("allowed_tools", [])
        blocked_raw = spec.get("blocked_tools", [])
        try:
            srv = McpServerConfig(
                name=str(name),
                transport=transport,
                enabled=bool(spec.get("enabled", True)),
                command=str(spec.get("command") or ""),
                args=list(args_raw) if isinstance(args_raw, list) else ["<invalid>"],
                url=str(spec.get("url") or ""),
                env={str(k): str(v) for k, v in env_raw.items()}
                if isinstance(env_raw, dict)
                else {},
                headers={str(k): str(v) for k, v in headers_raw.items()}
                if isinstance(headers_raw, dict)
                else {},
                default_tier=default_tier,
                trusted=bool(spec.get("trusted", False)),
                allowed_tools=list(allowed_raw) if isinstance(allowed_raw, list) else [],
                blocked_tools=list(blocked_raw) if isinstance(blocked_raw, list) else [],
                timeout_s=float(spec.get("timeout_s", 15.0)),
                max_reconnects=int(spec.get("max_reconnects", 2)),
            )
            srv.validate()
            valid.append(srv)
        except (ConfigValidationError, TypeError, ValueError) as exc:
            invalid.append((str(name), str(exc)))
    return (valid, invalid)


@dataclass(slots=True)
class McpServerState:
    """Health, policy, and tool discovery snapshot for one MCP server."""

    name: str
    transport: str
    enabled: bool
    default_tier: int
    healthy: bool = False
    connected: bool = False
    blocked_reason: str = ""
    last_error: str = ""
    reconnect_attempts: int = 0
    last_checked_at: float = 0.0
    server_info: dict[str, Any] = field(default_factory=dict)
    tools: list[McpToolInfo] = field(default_factory=list)
    registered_tool_names: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "transport": self.transport,
            "enabled": self.enabled,
            "default_tier": self.default_tier,
            "healthy": self.healthy,
            "connected": self.connected,
            "blocked_reason": self.blocked_reason,
            "last_error": self.last_error,
            "reconnect_attempts": self.reconnect_attempts,
            "last_checked_at": self.last_checked_at,
            "server_info": dict(self.server_info),
            "tools": [t.to_dict() for t in self.tools],
            "registered_tool_names": list(self.registered_tool_names),
        }


class McpManager:
    """Manages MCP server configs, bounded health probing, and ToolRegistry registration."""

    def __init__(
        self,
        *,
        config: ShellConfig | None = None,
        mcp_path: Path | None = None,
        local_only: bool | None = None,
        extra_secrets: Iterable[str] = (),
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.config = config if config is not None else ShellConfig()
        self.local_only = (
            bool(local_only)
            if local_only is not None
            else bool(self.config.safety.local_only)
        )
        self.extra_secrets = tuple(s for s in extra_secrets if len(s) >= 6)
        self.clock = clock or time.time
        self.process_registry = TrackedProcessRegistry()
        self.servers: dict[str, McpServerConfig] = {}
        self.states: dict[str, McpServerState] = {}
        self._tool_lookup: dict[str, tuple[str, str]] = {}

        effective_mcp_path = mcp_path
        if effective_mcp_path is None and self.config.integrations.mcp_config_path:
            effective_mcp_path = Path(self.config.integrations.mcp_config_path)

        json_servers, json_errors = load_mcp_json_servers(effective_mcp_path)
        for srv in json_servers:
            self.servers[srv.name] = srv
            self.states[srv.name] = McpServerState(
                name=srv.name,
                transport=srv.transport,
                enabled=srv.enabled,
                default_tier=int(srv.default_tier),
            )
        for err_name, err_msg in json_errors:
            self.states[err_name] = McpServerState(
                name=err_name,
                transport="unknown",
                enabled=False,
                default_tier=int(ActionTier.IMPACTFUL),
                healthy=False,
                last_error=redact_secrets(err_msg, extra_secrets=self.extra_secrets),
            )

        # ConfigStore / ShellConfig.integrations.mcp_servers takes precedence over mcp.json
        for srv in self.config.integrations.mcp_servers:
            try:
                srv.validate()
            except ConfigValidationError as exc:
                self.states[srv.name] = McpServerState(
                    name=srv.name,
                    transport=srv.transport,
                    enabled=False,
                    default_tier=int(ActionTier.IMPACTFUL),
                    healthy=False,
                    last_error=str(exc),
                )
                continue
            self.servers[srv.name] = srv
            self.states[srv.name] = McpServerState(
                name=srv.name,
                transport=srv.transport,
                enabled=srv.enabled,
                default_tier=int(srv.default_tier),
            )

    def server_summaries(self) -> list[dict[str, Any]]:
        """Lightweight metadata list compatible with ContextAssembler (0 processes spawned)."""
        out: list[dict[str, Any]] = []
        for srv in self.servers.values():
            st = self.states.get(srv.name)
            out.append(
                {
                    "name": srv.name,
                    "transport": srv.transport,
                    "enabled": srv.enabled,
                    "command": srv.command,
                    "args": list(srv.args),
                    "url": srv.url,
                    "default_tier": int(srv.default_tier),
                    "trusted": srv.trusted,
                    "allowed_tools": list(srv.allowed_tools),
                    "healthy": st.healthy if st else False,
                    "blocked_reason": st.blocked_reason if st else "",
                    "last_error": st.last_error if st else "",
                    "tools": [t.name for t in st.tools] if st else [],
                }
            )
        return out

    def check_policy(self, tool_name: str, args: dict[str, Any]) -> str | None:
        """SafetyBroker policy hook enforcing enablement, local_only & tool allowlists."""
        del args
        mapping = self._tool_lookup.get(tool_name)
        if mapping is None:
            return None
        srv_name, remote_tool = mapping
        srv = self.servers.get(srv_name)
        if srv is None:
            return f"BLOCKED: unknown MCP server '{srv_name}' for tool '{tool_name}'"
        transport_block = check_server_transport_allowed(srv, local_only=self.local_only)
        if transport_block is not None:
            return f"BLOCKED: MCP server '{srv.name}' denied ({transport_block})"
        tool_block = check_tool_allowed(srv, remote_tool)
        if tool_block is not None:
            return tool_block
        return None

    def _make_tool_handler(
        self,
        srv: McpServerConfig,
        remote_tool: str,
    ) -> ToolHandler:
        manager = self

        def _handler(args: dict[str, Any], ctx: ToolExecutionContext) -> dict[str, Any]:
            if ctx.is_emergency_stopped is not None and ctx.is_emergency_stopped():
                raise EmergencyStopError("Execution halted by emergency stop")

            eff_local_only = bool(ctx.local_only) or manager.local_only
            transport_block = check_server_transport_allowed(srv, local_only=eff_local_only)
            if transport_block is not None:
                return {
                    "ok": False,
                    "blocked": True,
                    "output": f"BLOCKED: MCP server '{srv.name}' denied ({transport_block})",
                    "server": srv.name,
                    "tool": remote_tool,
                }
            tool_block = check_tool_allowed(srv, remote_tool)
            if tool_block is not None:
                return {
                    "ok": False,
                    "blocked": True,
                    "output": tool_block,
                    "server": srv.name,
                    "tool": remote_tool,
                }

            all_secrets = tuple(dict.fromkeys([*manager.extra_secrets, *ctx.extra_secrets]))
            attempts = 1 + max(0, int(srv.max_reconnects))
            last_exc: Exception | None = None
            for attempt in range(attempts):
                client = McpClient(
                    srv,
                    local_only=eff_local_only,
                    extra_secrets=all_secrets,
                    process_registry=manager.process_registry,
                    task_id=f"mcp:{srv.name}",
                    emergency_check=ctx.is_emergency_stopped,
                )
                try:
                    client.initialize()
                    res = client.call_tool(remote_tool, args)
                    state = manager.states.get(srv.name)
                    if state is not None:
                        state.healthy = True
                        state.last_error = ""
                        state.reconnect_attempts = attempt
                        state.last_checked_at = float(manager.clock())
                    return {
                        "ok": res.ok,
                        "output": res.content or ("OK" if res.ok else res.error),
                        "server": srv.name,
                        "tool": remote_tool,
                        "is_error": res.is_error,
                        "backend": f"mcp:{srv.transport}",
                    }
                except (EmergencyStopError, McpPolicyError):
                    raise
                except Exception as exc:
                    last_exc = exc
                    if attempt + 1 < attempts:
                        continue
                finally:
                    client.close()

            err_clean = redact_secrets(
                str(last_exc or "Unknown MCP failure"), extra_secrets=all_secrets
            )
            state = manager.states.get(srv.name)
            if state is not None:
                state.healthy = False
                state.last_error = err_clean
                state.reconnect_attempts = attempts - 1
                state.last_checked_at = float(manager.clock())
            return {
                "ok": False,
                "output": f"MCP tool '{srv.name}.{remote_tool}' failed: {err_clean}",
                "server": srv.name,
                "tool": remote_tool,
                "backend": f"mcp:{srv.transport}",
            }

        return _handler

    def discover_server(
        self,
        srv: McpServerConfig,
        registry: ToolRegistry | None = None,
        *,
        broker: SafetyBroker | None = None,
    ) -> McpServerState:
        """Connect on-demand to `srv`, discover tools via tools/list, and close cleanly."""
        state = McpServerState(
            name=srv.name,
            transport=srv.transport,
            enabled=srv.enabled,
            default_tier=int(srv.default_tier),
            last_checked_at=float(self.clock()),
        )
        block_reason = check_server_transport_allowed(srv, local_only=self.local_only)
        if block_reason is not None:
            state.blocked_reason = block_reason
            state.healthy = False
            if broker is not None and block_reason == "blocked_by_local_only":
                broker.append_audit(
                    redact_mcp_log_payload(
                        {
                            "kind": "mcp_blocked",
                            "server": srv.name,
                            "transport": srv.transport,
                            "reason": block_reason,
                        },
                        extra_secrets=self.extra_secrets,
                    )
                )
            self.states[srv.name] = state
            return state

        attempts = 1 + max(0, int(srv.max_reconnects))
        last_exc: Exception | None = None
        for attempt in range(attempts):
            client = McpClient(
                srv,
                local_only=self.local_only,
                extra_secrets=self.extra_secrets,
                process_registry=self.process_registry,
                task_id=f"mcp:{srv.name}",
                emergency_check=broker.is_emergency_stopped if broker else None,
            )
            try:
                handshake = client.initialize()
                tools = client.list_tools()
                state.healthy = True
                state.connected = False  # Ephemeral stdio connection closed immediately
                state.reconnect_attempts = attempt
                state.server_info = handshake.server_info
                state.tools = tools

                for tool in tools:
                    if check_tool_allowed(srv, tool.name) is not None:
                        continue
                    reg_name = f"mcp.{srv.name}.{tool.name}"
                    self._tool_lookup[reg_name] = (srv.name, tool.name)
                    state.registered_tool_names.append(reg_name)
                    if registry is not None:
                        args_model = _build_args_model_from_schema(reg_name, tool.input_schema)
                        spec = ToolSpec(
                            name=reg_name,
                            description=tool.description or f"MCP tool {tool.name} on {srv.name}",
                            category="mcp",
                            parameters_model=args_model,
                            default_tier=effective_tool_tier(srv, tool.annotations),
                            handler=self._make_tool_handler(srv, tool.name),
                            read_only=int(srv.default_tier) == int(ActionTier.READ_ONLY),
                        )
                        registry.register(spec)
                if broker is not None:
                    broker.append_audit(
                        redact_mcp_log_payload(
                            {
                                "kind": "mcp_discovered",
                                "server": srv.name,
                                "transport": srv.transport,
                                "tools_count": len(state.registered_tool_names),
                            },
                            extra_secrets=self.extra_secrets,
                        )
                    )
                self.states[srv.name] = state
                return state
            except McpPolicyError as exc:
                state.blocked_reason = str(exc)
                state.last_error = redact_secrets(str(exc), extra_secrets=self.extra_secrets)
                self.states[srv.name] = state
                return state
            except Exception as exc:
                last_exc = exc
                state.reconnect_attempts = attempt
            finally:
                client.close()

        err_msg = redact_secrets(
            str(last_exc or "Discovery failed"), extra_secrets=self.extra_secrets
        )
        state.healthy = False
        state.last_error = err_msg
        if broker is not None:
            broker.append_audit(
                redact_mcp_log_payload(
                    {
                        "kind": "mcp_error",
                        "server": srv.name,
                        "transport": srv.transport,
                        "error": err_msg,
                    },
                    extra_secrets=self.extra_secrets,
                )
            )
        self.states[srv.name] = state
        return state

    def discover_and_register(
        self,
        registry: ToolRegistry,
        *,
        broker: SafetyBroker | None = None,
    ) -> dict[str, McpServerState]:
        """Discover all configured servers cleanly, isolating any crashing/broken server."""
        registry.unregister_prefix("mcp.")
        self._tool_lookup.clear()
        if broker is not None:
            broker.mcp_policy_check = self.check_policy
        for srv in self.servers.values():
            self.discover_server(srv, registry=registry, broker=broker)
        return dict(self.states)

    def test_server(self, name: str, *, broker: SafetyBroker | None = None) -> dict[str, Any]:
        """Run full initialize -> tools/list -> ping diagnostic against one configured server."""
        srv = self.servers.get(name.strip())
        if srv is None:
            return {"ok": False, "server": name, "error": f"Unknown MCP server: {name}"}

        block_reason = check_server_transport_allowed(srv, local_only=self.local_only)
        if block_reason is not None:
            return {
                "ok": False,
                "server": srv.name,
                "transport": srv.transport,
                "blocked": True,
                "reason": block_reason,
                "error": f"Blocked MCP server '{srv.name}': {block_reason}",
            }

        client = McpClient(
            srv,
            local_only=self.local_only,
            extra_secrets=self.extra_secrets,
            process_registry=self.process_registry,
            task_id=f"mcp-test:{srv.name}",
            emergency_check=broker.is_emergency_stopped if broker else None,
        )
        try:
            handshake = client.initialize()
            tools = client.list_tools()
            ping_ok = client.ping()
            allowed_tools = [t.name for t in tools if check_tool_allowed(srv, t.name) is None]
            return {
                "ok": True,
                "server": srv.name,
                "transport": srv.transport,
                "ping": ping_ok,
                "default_tier": int(srv.default_tier),
                "handshake": handshake.to_dict(),
                "tools": [t.to_dict() for t in tools],
                "allowed_tools": allowed_tools,
            }
        except Exception as exc:
            return {
                "ok": False,
                "server": srv.name,
                "transport": srv.transport,
                "error": redact_secrets(str(exc), extra_secrets=self.extra_secrets),
            }
        finally:
            client.close()

    def set_server_enabled(
        self,
        name: str,
        enabled: bool,
        *,
        config_path: Path | None = None,
    ) -> dict[str, Any]:
        """Persist enable/disable toggle for a configured MCP server in config.json."""
        cleaned = name.strip()
        cfg = load_config(config_path, fallback_on_error=config_path is None)
        found = False
        for srv in cfg.integrations.mcp_servers:
            if srv.name == cleaned:
                srv.enabled = bool(enabled)
                found = True
                break
        if not found:
            mem_srv = self.servers.get(cleaned)
            if mem_srv is None:
                return {"ok": False, "server": cleaned, "error": f"Unknown MCP server: {cleaned}"}
            cloned = McpServerConfig(
                name=mem_srv.name,
                transport=mem_srv.transport,
                enabled=bool(enabled),
                command=mem_srv.command,
                args=list(mem_srv.args),
                url=mem_srv.url,
                env=dict(mem_srv.env),
                headers=dict(mem_srv.headers),
                default_tier=mem_srv.default_tier,
                trusted=mem_srv.trusted,
                allowed_tools=list(mem_srv.allowed_tools),
                blocked_tools=list(mem_srv.blocked_tools),
                timeout_s=mem_srv.timeout_s,
                max_reconnects=mem_srv.max_reconnects,
            )
            cfg.integrations.mcp_servers.append(cloned)
        saved = save_config(cfg, config_path)
        if cleaned in self.servers:
            self.servers[cleaned].enabled = bool(enabled)
        if cleaned in self.states:
            self.states[cleaned].enabled = bool(enabled)
        return {
            "ok": True,
            "server": cleaned,
            "enabled": bool(enabled),
            "config_path": str(saved),
        }

    def abort_all(self) -> int:
        """Terminate all tracked active MCP subprocesses cleanly."""
        return self.process_registry.terminate_all()
