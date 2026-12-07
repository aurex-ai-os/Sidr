"""Central ToolRegistry coordinating typed schemas, risk classification & Pydantic-AI binding."""

from __future__ import annotations

from collections.abc import Callable
from typing import Any

from pydantic import ValidationError

from ai_shell.config import ActionTier
from sidr_ai import HAS_PYDANTIC_AI

from .desktop import DESKTOP_TOOLS
from .developer import DEVELOPER_TOOLS
from .filesystem import FILESYSTEM_TOOLS
from .research import RESEARCH_TOOLS
from .schemas import ToolExecutionContext, ToolSpec
from .shell import SHELL_TOOLS
from .system import SYSTEM_TOOLS


class ToolRegistry:
    """Authoritative registry for Sidr tools; every invocation routes through SafetyBroker."""

    def __init__(self, specs: tuple[ToolSpec, ...] = ()) -> None:
        self._tools: dict[str, ToolSpec] = {}
        for spec in specs:
            self.register(spec)

    def register(self, spec: ToolSpec) -> None:
        self._tools[spec.name] = spec

    def unregister(self, name: str) -> bool:
        return self._tools.pop(name, None) is not None

    def unregister_prefix(self, prefix: str) -> int:
        keys = [k for k in self._tools if k.startswith(prefix)]
        for key in keys:
            self._tools.pop(key, None)
        return len(keys)

    def get(self, name: str) -> ToolSpec | None:
        return self._tools.get(name)

    def list_tools(self) -> list[ToolSpec]:
        return list(self._tools.values())

    def tool_names(self) -> tuple[str, ...]:
        return tuple(self._tools.keys())

    def schemas_json(self) -> list[dict[str, Any]]:
        """Return structured JSON schema definitions for registered tools."""
        return [
            {
                "name": spec.name,
                "description": spec.description,
                "category": spec.category,
                "default_tier": int(spec.default_tier),
                "read_only": spec.read_only,
                "parameters": spec.parameters_model.model_json_schema(),
            }
            for spec in self._tools.values()
        ]

    def validate_args(self, name: str, raw_args: dict[str, Any]) -> dict[str, Any]:
        spec = self._tools.get(name)
        if spec is None:
            raise KeyError(f"Unknown tool: {name}")
        try:
            validated = spec.parameters_model.model_validate(raw_args)
            return validated.model_dump()
        except ValidationError as exc:
            raise ValueError(str(exc)) from exc

    def classify(
        self, name: str, args: dict[str, Any], ctx: ToolExecutionContext
    ) -> ActionTier:
        spec = self._tools.get(name)
        if spec is None:
            return ActionTier.IMPACTFUL
        if spec.risk_classifier is not None:
            return spec.risk_classifier(args, ctx)
        return spec.default_tier

    def execute(
        self, name: str, args: dict[str, Any], ctx: ToolExecutionContext
    ) -> dict[str, Any]:
        spec = self._tools.get(name)
        if spec is None:
            return {"ok": False, "output": f"Unsupported tool: {name}"}
        validated = self.validate_args(name, args)
        return spec.handler(validated, ctx)

    def to_pydantic_tools(
        self, *, redact_output: bool = False
    ) -> list[Any]:
        """Build Pydantic-AI Tool bindings routing all calls through SafetyBroker."""
        if not HAS_PYDANTIC_AI:
            return []
        from pydantic_ai import ApprovalRequired, RunContext
        from pydantic_ai.tools import Tool

        tools_out: list[Any] = []
        for spec in self._tools.values():
            handler = _build_pydantic_handler(
                spec=spec,
                redact_output=redact_output,
                run_ctx_cls=RunContext,
                approval_exc_cls=ApprovalRequired,
            )
            json_schema = spec.parameters_model.model_json_schema()
            tools_out.append(
                Tool.from_schema(
                    function=handler,
                    name=spec.name,
                    description=spec.description,
                    json_schema=json_schema,
                    takes_ctx=True,
                )
            )
        return tools_out


def _build_pydantic_handler(
    *,
    spec: ToolSpec,
    redact_output: bool,
    run_ctx_cls: Any,
    approval_exc_cls: type[Exception],
) -> Callable[..., str]:
    del run_ctx_cls

    def _tool_wrapper(ctx: Any, **kwargs: Any) -> str:
        broker = ctx.deps
        broker.ensure_not_stopped()
        try:
            validated = broker.registry.validate_args(spec.name, kwargs)
        except ValueError as exc:
            return f"Invalid arguments for {spec.name}: {exc}"

        policy_block = broker.check_tool_policy(spec.name, validated)
        if policy_block is not None:
            broker.append_audit(
                {
                    "kind": "blocked",
                    "tool": spec.name,
                    "reason": policy_block,
                    "args": validated,
                }
            )
            return str(policy_block)

        tier = broker.classify_tool(spec.name, validated)
        if int(tier) >= int(ActionTier.DESTRUCTIVE_PRIVILEGED):
            broker.append_audit(
                {
                    "kind": "blocked",
                    "tool": spec.name,
                    "tier": int(tier),
                    "args": validated,
                }
            )
            return f"BLOCKED (Tier 3): privileged or protected {spec.name} action is forbidden."

        if not ctx.tool_call_approved and broker.requires_approval(tier):
            meta = {
                "tool": spec.name,
                **{k: str(v)[:120] for k, v in validated.items()},
            }
            raise approval_exc_cls(metadata=meta)  # type: ignore[call-arg]

        res = broker.execute_tool(
            spec.name,
            validated,
            preapproved=True,
            redact_output=redact_output,
        )
        return str(res.get("output", ""))

    _tool_wrapper.__name__ = spec.name
    _tool_wrapper.__doc__ = spec.description
    return _tool_wrapper


def create_default_registry() -> ToolRegistry:
    """Create the default Sidr ToolRegistry with all built-in tools."""
    return ToolRegistry(
        specs=(
            *SYSTEM_TOOLS,
            *FILESYSTEM_TOOLS,
            *DEVELOPER_TOOLS,
            *SHELL_TOOLS,
            *DESKTOP_TOOLS,
            *RESEARCH_TOOLS,
        )
    )
