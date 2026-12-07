"""llama.cpp OpenAI-compatible local server adapter."""

from __future__ import annotations

import json
import urllib.request
from collections.abc import Iterator
from typing import Any

from ..base import (
    ProbeResult,
    ProviderAdapter,
    ResolvedProvider,
    call_openai_compat_chat,
    normalize_openai_v1_base,
    select_compatible_model,
)
from ..capabilities import TaskRequirements, infer_model_capabilities, is_local_endpoint

DEFAULT_LLAMACPP_URL = "http://127.0.0.1:8080/v1/chat/completions"


def _probe_llamacpp_models(endpoint: str, timeout: float = 0.8) -> tuple[bool, list[str]]:
    url = normalize_openai_v1_base(endpoint) + "/models"
    try:
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if not (200 <= resp.status < 500):
                return False, []
            data = json.loads(resp.read().decode("utf-8"))
        items = data.get("data") or []
        models = [str(m.get("id", "")).strip() for m in items if m.get("id")]
        return True, (models or ["local-model"])
    except Exception:
        return False, []


class LlamaCppAdapter(ProviderAdapter):
    """Adapter for llama-server / llama.cpp OpenAI-compatible HTTP endpoint."""

    name = "llamacpp"
    is_local_adapter = True

    def _endpoint(self, secrets: dict[str, str]) -> str:
        return secrets.get("LLAMACPP_URL", DEFAULT_LLAMACPP_URL).strip()

    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        configured = bool(secrets.get("LLAMACPP_URL", "").strip())
        ep = self._endpoint(secrets)
        is_loc = is_local_endpoint(ep)
        reachable, models = _probe_llamacpp_models(ep, timeout=min(timeout, 0.8))
        display_models = models if reachable else (["local-model"] if configured else [])
        caps = {m: infer_model_capabilities(self.name, m, endpoint=ep) for m in display_models}
        return ProbeResult(
            provider=self.name,
            configured=configured,
            reachable=reachable,
            is_local=is_loc,
            models=display_models,
            endpoint=ep,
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
        ep = self._endpoint(secrets)
        if local_only and not is_local_endpoint(ep):
            return None
        pr = probe_result if probe_result is not None else self.probe(secrets)
        if not explicit_request and not pr.reachable and not pr.configured:
            return None
        models = list(pr.models) if pr.models else ["local-model"]
        picked = select_compatible_model(
            self.name,
            models,
            preferred_model=preferred_model,
            endpoint=ep,
            task_req=task_req,
            local_only=local_only,
        )
        if picked is None:
            return None
        model_name, caps = picked
        return ResolvedProvider(
            provider=self.name,
            model=model_name,
            endpoint=ep,
            capabilities=caps,
        )

    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        from pydantic_ai.models.openai import OpenAIChatModel
        from pydantic_ai.providers.openai import OpenAIProvider

        base = normalize_openai_v1_base(resolved.endpoint or DEFAULT_LLAMACPP_URL)
        return OpenAIChatModel(
            resolved.model,
            provider=OpenAIProvider(base_url=base, api_key=resolved.api_key or "local"),
        )

    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        yield from call_openai_compat_chat(
            resolved.endpoint or DEFAULT_LLAMACPP_URL,
            resolved.model,
            resolved.api_key,
            system_prompt,
            user_prompt,
        )
