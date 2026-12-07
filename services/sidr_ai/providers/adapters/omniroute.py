"""OmniRoute gateway adapter with strict local_only combo filtering."""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any

from ...omniroute import (
    DEFAULT_OMNIROUTE_URL,
    find_omniroute_bin,
    get_omniroute_version,
    is_omniroute_reachable,
    probe_omniroute_models,
)
from ...omniroute import (
    pick_default_model as pick_omniroute_default_model,
)
from ..base import (
    ProbeResult,
    ProviderAdapter,
    ResolvedProvider,
    call_openai_compat_chat,
    normalize_openai_v1_base,
    select_compatible_model,
)
from ..capabilities import (
    TaskRequirements,
    infer_model_capabilities,
    is_omniroute_model_local,
)


class OmniRouteAdapter(ProviderAdapter):
    """Adapter for user-local OmniRoute OpenAI-compatible multi-provider gateway."""

    name = "omniroute"
    is_local_adapter = False  # Cloud-backed unless model explicitly routes to local backend

    def _endpoint(self, secrets: dict[str, str]) -> str:
        return secrets.get("OMNIROUTE_URL", DEFAULT_OMNIROUTE_URL).strip()

    def _api_key(self, secrets: dict[str, str]) -> str:
        return secrets.get("OMNIROUTE_API_KEY", "").strip()

    def is_model_local(self, model: str, endpoint: str = "") -> bool:
        return is_omniroute_model_local(model, endpoint)

    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        url = self._endpoint(secrets)
        key = self._api_key(secrets)
        omni_bin = find_omniroute_bin()
        running = is_omniroute_reachable(url, timeout=min(timeout, 1.5))
        models = probe_omniroute_models(url, timeout=timeout, api_key=key) if running else []
        caps = {m: infer_model_capabilities(self.name, m, endpoint=url) for m in models}
        any_local = any(c.is_local for c in caps.values())
        return ProbeResult(
            provider=self.name,
            configured=bool(secrets.get("OMNIROUTE_URL") or omni_bin or running),
            reachable=running,
            is_local=any_local,
            models=models,
            endpoint=url,
            capabilities_by_model=caps,
            extra={
                "installed": omni_bin is not None,
                "version": get_omniroute_version(omni_bin) if omni_bin else "",
            },
        )

    def resolve(
        self,
        secrets: dict[str, str],
        *,
        preferred_model: str = "",
        task_req: TaskRequirements | None = None,
        local_only: bool = False,
        explicit_request: bool = False,
        probe_result: ProbeResult | None = None,
    ) -> ResolvedProvider | None:
        url = self._endpoint(secrets)
        key = self._api_key(secrets)
        pr = probe_result if probe_result is not None else self.probe(secrets)

        models = list(pr.models)
        if not models and (pr.reachable or explicit_request):
            models = probe_omniroute_models(url, api_key=key)

        if explicit_request and not (
            models or pr.reachable or is_omniroute_reachable(url) or preferred_model
        ):
            return None
        if not explicit_request and not models:
            return None

        # Put pick_omniroute_default_model first unless caller specified an explicit model
        ordered = list(models)
        if ordered and not preferred_model:
            default_choice = pick_omniroute_default_model(ordered)
            if default_choice in ordered:
                ordered = [default_choice] + [m for m in ordered if m != default_choice]
        elif not ordered and not preferred_model:
            ordered = ["auto"]

        picked = select_compatible_model(
            self.name,
            ordered,
            preferred_model=preferred_model,
            endpoint=url,
            task_req=task_req,
            local_only=local_only,
        )
        if picked is None:
            return None
        model_name, caps = picked
        return ResolvedProvider(
            provider=self.name,
            model=model_name,
            endpoint=url,
            api_key=key or "auto",
            capabilities=caps,
        )

    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        from pydantic_ai.models.openai import OpenAIChatModel
        from pydantic_ai.providers.openai import OpenAIProvider

        base = normalize_openai_v1_base(resolved.endpoint or DEFAULT_OMNIROUTE_URL)
        return OpenAIChatModel(
            resolved.model,
            provider=OpenAIProvider(base_url=base, api_key=resolved.api_key or "auto"),
        )

    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        yield from call_openai_compat_chat(
            resolved.endpoint or DEFAULT_OMNIROUTE_URL,
            resolved.model,
            resolved.api_key,
            system_prompt,
            user_prompt,
        )
