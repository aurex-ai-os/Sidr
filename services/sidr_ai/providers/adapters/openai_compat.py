"""Parameterized OpenAI-compatible cloud adapters (OpenAI, OpenRouter)."""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any

from ..base import (
    ProbeResult,
    ProviderAdapter,
    ResolvedProvider,
    call_openai_compat_chat,
    select_compatible_model,
)
from ..capabilities import TaskRequirements, infer_model_capabilities


class OpenAICompatAdapter(ProviderAdapter):
    """Shared adapter for OpenAI and OpenRouter endpoints without code duplication."""

    is_local_adapter = False

    def __init__(
        self,
        *,
        name: str,
        secret_key: str,
        default_model: str,
        endpoint: str,
        use_openrouter_provider: bool = False,
    ) -> None:
        self.name = name
        self._secret_key = secret_key
        self._default_model = default_model
        self._endpoint = endpoint
        self._use_openrouter_provider = use_openrouter_provider

    def _api_key(self, secrets: dict[str, str]) -> str:
        return secrets.get(self._secret_key, "").strip()

    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        del timeout
        key = self._api_key(secrets)
        models = [self._default_model] if key else []
        caps = {m: infer_model_capabilities(self.name, m) for m in models}
        return ProbeResult(
            provider=self.name,
            configured=bool(key),
            reachable=bool(key),
            is_local=False,
            models=models,
            endpoint=self._endpoint,
            capabilities_by_model=caps,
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
        del explicit_request, probe_result
        if local_only:
            return None
        key = self._api_key(secrets)
        if not key:
            return None
        picked = select_compatible_model(
            self.name,
            [self._default_model],
            preferred_model=preferred_model,
            endpoint=self._endpoint,
            task_req=task_req,
            local_only=local_only,
        )
        if picked is None:
            return None
        model_name, caps = picked
        return ResolvedProvider(
            provider=self.name,
            model=model_name,
            endpoint=self._endpoint,
            api_key=key,
            capabilities=caps,
        )

    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        from pydantic_ai.models.openai import OpenAIChatModel

        if self._use_openrouter_provider:
            from pydantic_ai.providers.openrouter import OpenRouterProvider

            return OpenAIChatModel(
                resolved.model,
                provider=OpenRouterProvider(api_key=resolved.api_key),
            )
        from pydantic_ai.providers.openai import OpenAIProvider

        return OpenAIChatModel(resolved.model, provider=OpenAIProvider(api_key=resolved.api_key))

    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        yield from call_openai_compat_chat(
            resolved.endpoint or self._endpoint,
            resolved.model,
            resolved.api_key,
            system_prompt,
            user_prompt,
        )


def build_openai_adapter() -> OpenAICompatAdapter:
    return OpenAICompatAdapter(
        name="openai",
        secret_key="OPENAI_API_KEY",
        default_model="gpt-4o-mini",
        endpoint="https://api.openai.com/v1/chat/completions",
    )


def build_openrouter_adapter() -> OpenAICompatAdapter:
    return OpenAICompatAdapter(
        name="openrouter",
        secret_key="OPENROUTER_API_KEY",
        default_model="openai/gpt-4o-mini",
        endpoint="https://openrouter.ai/api/v1/chat/completions",
        use_openrouter_provider=True,
    )
