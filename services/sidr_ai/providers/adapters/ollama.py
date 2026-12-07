"""Ollama local LLM provider adapter."""

from __future__ import annotations

import json
import urllib.request
from collections.abc import Iterator
from typing import Any

from ..base import (
    ProbeResult,
    ProviderAdapter,
    ResolvedProvider,
    normalize_openai_v1_base,
    select_compatible_model,
)
from ..capabilities import TaskRequirements, infer_model_capabilities, is_local_endpoint


def probe_ollama_models(
    host: str = "http://127.0.0.1:11434", timeout: float = 1.2
) -> list[str]:
    """Query local Ollama `/api/tags` and return installed model names, or [] if unreachable."""
    url = host.rstrip("/") + "/api/tags"
    try:
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        models = data.get("models") or []
        return [str(m.get("name", "")).strip() for m in models if m.get("name")]
    except Exception:
        return []


class OllamaAdapter(ProviderAdapter):
    """Adapter for local or LAN Ollama servers."""

    name = "ollama"
    is_local_adapter = True

    def _endpoint(self, secrets: dict[str, str]) -> str:
        return secrets.get("OLLAMA_HOST", "http://127.0.0.1:11434").strip()

    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        host = self._endpoint(secrets)
        models = probe_ollama_models(host, timeout=min(timeout, 1.5))
        is_loc = is_local_endpoint(host)
        caps = {m: infer_model_capabilities(self.name, m, endpoint=host) for m in models}
        return ProbeResult(
            provider=self.name,
            configured=True,
            reachable=len(models) > 0,
            is_local=is_loc,
            models=models,
            endpoint=host,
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
        host = self._endpoint(secrets)
        if local_only and not is_local_endpoint(host):
            return None
        pr = probe_result if probe_result is not None else self.probe(secrets)
        models = list(pr.models)
        if explicit_request and not models and not preferred_model:
            models = ["qwen2.5:7b"]
        picked = select_compatible_model(
            self.name,
            models,
            preferred_model=preferred_model,
            endpoint=host,
            task_req=task_req,
            local_only=local_only,
        )
        if picked is None:
            return None
        model_name, caps = picked
        return ResolvedProvider(
            provider=self.name,
            model=model_name,
            endpoint=host,
            ollama_models=pr.models,
            capabilities=caps,
        )

    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        from pydantic_ai.models.openai import OpenAIChatModel
        from pydantic_ai.providers.ollama import OllamaProvider

        base = normalize_openai_v1_base(resolved.endpoint or "http://127.0.0.1:11434")
        return OpenAIChatModel(resolved.model, provider=OllamaProvider(base_url=base))

    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        url = (resolved.endpoint or "http://127.0.0.1:11434").rstrip("/") + "/api/chat"
        body = json.dumps(
            {
                "model": resolved.model,
                "stream": True,
                "messages": [
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": user_prompt},
                ],
            }
        ).encode("utf-8")
        req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=30) as resp:
            for raw_line in resp:
                line = raw_line.decode("utf-8", "ignore").strip()
                if not line:
                    continue
                obj = json.loads(line)
                msg = obj.get("message") or {}
                txt = msg.get("content") or ""
                if txt:
                    yield str(txt)
                if obj.get("done"):
                    break
