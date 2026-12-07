"""Task-aware, policy-enforcing ProviderRouter with cached probes and failover ordering."""

from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from ai_shell.config import DEFAULT_PROVIDER_PRIORITY, ShellConfig

from .base import (
    ProbeResult,
    ResolvedProvider,
    load_secrets_env,
)
from .capabilities import (
    TaskRequirements,
    classify_hybrid_slot,
    infer_model_capabilities,
    resolve_effort,
)
from .registry import ProviderRegistry


class LocalOnlyPolicyError(PermissionError):
    """Raised when a cloud provider or cloud OmniRoute combo is requested with local_only=True."""


@dataclass(slots=True)
class CandidatePlan:
    """Planned ordered provider candidates alongside filtered/rejected diagnostics."""

    candidates: list[ResolvedProvider] = field(default_factory=list)
    rejected: dict[str, str] = field(default_factory=dict)


class ProviderRouter:
    """Routes prompts across local & cloud providers enforcing capabilities, local_only & health."""

    def __init__(
        self,
        secrets_path: Path | None = None,
        *,
        config: ShellConfig | None = None,
        local_only: bool | None = None,
        provider_priority: list[str] | None = None,
        failover_enabled: bool | None = None,
        max_retries_per_provider: int | None = None,
        data_dir: Path | None = None,
        registry: ProviderRegistry | None = None,
        probe_ttl_s: float = 15.0,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.secrets = load_secrets_env(secrets_path)
        self.config = config
        self.local_only = (
            bool(local_only)
            if local_only is not None
            else (bool(config.safety.local_only) if config is not None else False)
        )
        raw_priority = (
            provider_priority
            if provider_priority is not None
            else (
                list(config.ai.provider_priority)
                if config is not None
                else list(DEFAULT_PROVIDER_PRIORITY)
            )
        )
        self.provider_priority = [p.strip().lower() for p in raw_priority if p and p.strip()]
        if not self.provider_priority:
            self.provider_priority = list(DEFAULT_PROVIDER_PRIORITY)

        self.failover_enabled = (
            bool(failover_enabled)
            if failover_enabled is not None
            else (bool(config.ai.failover_enabled) if config is not None else True)
        )
        self.max_retries_per_provider = (
            int(max_retries_per_provider)
            if max_retries_per_provider is not None
            else (int(config.ai.max_retries_per_provider) if config is not None else 1)
        )
        self.registry = registry or ProviderRegistry(
            probe_ttl_s=probe_ttl_s,
            data_dir=data_dir,
            clock=clock,
        )
        self._clock = clock or __import__("time").time
        self._sticky_slot: str = ""
        self._sticky_spec: str = ""
        self._sticky_until: float = 0.0

    def probe_all(self, *, force_refresh: bool = False) -> dict[str, Any]:
        """Probe providers, returning legacy keys plus capability, local_only & health metadata."""
        probed = self.registry.probe_all(self.secrets, force_refresh=force_refresh)

        ollama_res = probed.get("ollama")
        llamacpp_res = probed.get("llamacpp")
        omni_res = probed.get("omniroute")

        providers_meta: dict[str, Any] = {}
        for name in self.provider_priority:
            if name not in probed:
                continue
            pr = probed[name]
            health = self.registry.health_snapshot(name)
            caps_map: dict[str, dict[str, Any]] = {}
            for m, c in pr.capabilities_by_model.items():
                d = c.to_dict()
                d["blocked_by_local_only"] = bool(self.local_only and not c.is_local)
                caps_map[m] = d
            adapter = self.registry.get_adapter(name)
            blocked_provider = bool(
                self.local_only
                and name != "offline"
                and not (
                    any(c.is_local for c in pr.capabilities_by_model.values())
                    or (adapter is not None and adapter.is_local_adapter and pr.is_local)
                )
            )
            providers_meta[name] = {
                "configured": pr.configured,
                "reachable": pr.reachable,
                "is_local": pr.is_local,
                "blocked_by_local_only": blocked_provider,
                "endpoint": pr.endpoint,
                "models": list(pr.models),
                "capabilities": caps_map,
                **health,
            }

        omni_extra = omni_res.extra if omni_res else {}
        return {
            # Legacy keys preserved for existing callers and UI panels
            "ollama_running": bool(ollama_res and ollama_res.reachable),
            "ollama_models": list(ollama_res.models) if ollama_res else [],
            "llamacpp_configured": bool(llamacpp_res and llamacpp_res.configured),
            "llamacpp_running": bool(llamacpp_res and llamacpp_res.reachable),
            "llamacpp_models": list(llamacpp_res.models) if llamacpp_res else [],
            "omniroute_installed": bool(omni_extra.get("installed", False)),
            "omniroute_version": str(omni_extra.get("version", "")),
            "omniroute_running": bool(omni_res and omni_res.reachable),
            "omniroute_url": omni_res.endpoint if omni_res else "",
            "omniroute_models": list(omni_res.models) if omni_res else [],
            "cloud": {
                k: bool(probed.get(k) and probed[k].configured)
                for k in ("gemini", "anthropic", "openai", "openrouter")
            },
            "offline_available": True,
            # Phase 1 metadata
            "local_only": self.local_only,
            "provider_priority": list(self.provider_priority),
            "failover_enabled": self.failover_enabled,
            "max_retries_per_provider": self.max_retries_per_provider,
            "providers": providers_meta,
        }

    def _ordered_provider_names(self, preferred_provider: str) -> list[str]:
        prov = (preferred_provider or "auto").strip().lower()
        if prov == "offline":
            return ["offline"]
        if prov == "auto":
            return [p for p in self.provider_priority if p != "offline"]
        # Explicit provider first; fail over to remaining priority providers except offline
        rest = (
            [p for p in self.provider_priority if p not in (prov, "offline")]
            if self.failover_enabled
            else []
        )
        return [prov, *rest]

    def _diagnose_rejection(
        self,
        name: str,
        preferred_model: str,
        task_req: TaskRequirements | None,
        probe_res: ProbeResult | None,
        *,
        explicit_request: bool,
    ) -> str:
        if self.registry.is_in_cooldown(name):
            rem = self.registry.cooldown_remaining(name)
            return f"in_cooldown:{rem:.1f}s"
        if probe_res is None:
            return "unknown_provider"
        if name != "offline" and self.local_only:
            if probe_res.models:
                any_local = any(c.is_local for c in probe_res.capabilities_by_model.values())
                if not any_local:
                    return "blocked_by_local_only"
                if preferred_model:
                    c = infer_model_capabilities(name, preferred_model, endpoint=probe_res.endpoint)
                    if not c.is_local:
                        return "blocked_by_local_only"
            elif not probe_res.is_local:
                return "blocked_by_local_only"
        if preferred_model and task_req is not None:
            c = infer_model_capabilities(
                name, preferred_model, endpoint=probe_res.endpoint if probe_res else ""
            )
            missing = c.missing_for(task_req)
            if missing:
                return "missing_capability:" + ",".join(missing)
        if (
            task_req is not None
            and probe_res.capabilities_by_model
            and not any(c.satisfies(task_req) for c in probe_res.capabilities_by_model.values())
        ):
            return "missing_capability"
        if explicit_request and not probe_res.configured and not probe_res.reachable:
            return "unconfigured"
        return "unavailable"

    def plan_candidates(
        self,
        preferred_provider: str = "auto",
        preferred_model: str = "",
        *,
        task_req: TaskRequirements | None = None,
        include_offline_fallback: bool = True,
        force_refresh: bool = False,
    ) -> CandidatePlan:
        """Build ordered failover candidates filtered by health, capabilities, and local_only."""
        prov = (preferred_provider or "auto").strip().lower()
        plan = CandidatePlan()
        ordered_names = self._ordered_provider_names(prov)

        for idx, name in enumerate(ordered_names):
            adapter = self.registry.get_adapter(name)
            if adapter is None:
                plan.rejected[name] = "unknown_provider"
                continue
            if self.registry.is_in_cooldown(name):
                rem = self.registry.cooldown_remaining(name)
                plan.rejected[name] = f"in_cooldown:{rem:.1f}s"
                continue

            is_explicit = prov != "auto" and idx == 0
            # Only pass caller's preferred_model to the explicit primary provider (or when in auto)
            mod_hint = preferred_model if (is_explicit or prov == "auto") else ""
            probe_res = self.registry.probe_provider(
                name, self.secrets, force_refresh=force_refresh
            )
            resolved = adapter.resolve(
                self.secrets,
                preferred_model=mod_hint,
                task_req=task_req,
                local_only=self.local_only,
                explicit_request=is_explicit,
                probe_result=probe_res,
            )
            if resolved is None:
                plan.rejected[name] = self._diagnose_rejection(
                    name,
                    mod_hint,
                    task_req,
                    probe_res,
                    explicit_request=is_explicit,
                )
                continue
            plan.candidates.append(resolved)

        if not plan.candidates and include_offline_fallback and (prov in ("auto", "offline")):
            offline_adapter = self.registry.get_adapter("offline")
            if offline_adapter is not None:
                off = offline_adapter.resolve(self.secrets, explicit_request=True)
                if off is not None:
                    plan.candidates.append(off)

        return plan

    def resolve_for_slot(
        self,
        prompt: str = "",
        context: dict[str, Any] | None = None,
        *,
        preferred_provider: str = "auto",
        preferred_model: str = "",
        task_req: TaskRequirements | None = None,
        sticky_ttl_s: float = 180.0,
    ) -> tuple[ResolvedProvider, str, str | None]:
        """Resolve provider using hybrid job slots + sticky hold + configured effort."""
        slot = classify_hybrid_slot(prompt, context)
        now = float(self._clock())
        spec = ""
        eff_slot = slot or "default"

        if preferred_provider == "auto" and not preferred_model and self.config is not None:
            slots_map = self.config.ai.hybrid_slots
            if slot and slots_map.get(slot):
                spec = slots_map[slot].strip()
                self._sticky_slot = slot
                self._sticky_spec = spec
                self._sticky_until = now + max(0.0, float(sticky_ttl_s))
            elif (
                not slot
                and self._sticky_spec
                and now < self._sticky_until
                and len(prompt.strip()) > 24
            ):
                spec = self._sticky_spec
                eff_slot = self._sticky_slot or "default"

        eff_prov = preferred_provider
        eff_model = preferred_model
        if spec and ":" in spec:
            sp_prov, sp_mod = spec.split(":", 1)
            if sp_prov.strip() and sp_mod.strip():
                eff_prov = sp_prov.strip().lower()
                eff_model = sp_mod.strip()

        resolved = self.resolve(
            preferred_provider=eff_prov,
            preferred_model=eff_model,
            task_req=task_req,
        )
        effort = resolve_effort(
            eff_slot,
            self.config.ai.effort_levels if self.config is not None else None,
        )
        return (resolved, eff_slot, effort)

    def resolve(
        self,
        preferred_provider: str = "auto",
        preferred_model: str = "",
        *,
        task_req: TaskRequirements | None = None,
    ) -> ResolvedProvider:
        """Resolve the highest-priority eligible provider, falling back to offline diagnostics."""
        plan = self.plan_candidates(
            preferred_provider=preferred_provider,
            preferred_model=preferred_model,
            task_req=task_req,
            include_offline_fallback=False,
        )
        if plan.candidates:
            return plan.candidates[0]
        return ResolvedProvider(
            provider="offline",
            model="sidr-offline-diagnostics",
            capabilities=infer_model_capabilities("offline", "sidr-offline-diagnostics"),
        )

    def stream_chat(
        self,
        resolved: ResolvedProvider,
        system_prompt: str,
        user_prompt: str,
    ) -> Iterator[str]:
        """Yield text chunks from the chosen provider adapter with stdlib HTTP fallback."""
        if self.local_only and resolved.provider != "offline":
            caps = resolved.resolved_capabilities()
            if not caps.is_local:
                raise LocalOnlyPolicyError(
                    f"Blocked by safety.local_only: {resolved.provider} "
                    f"({resolved.model}) is non-local."
                )
        adapter = self.registry.get_adapter(resolved.provider)
        if adapter is None:
            adapter = self.registry.get_adapter("offline")
        if adapter is None:
            return
        yield from adapter.stream_chat(resolved, system_prompt, user_prompt)
