"""Google Gemini cloud provider adapter."""

from __future__ import annotations

import json
import urllib.request
from collections.abc import Iterator
from typing import Any

from ..base import ProbeResult, ProviderAdapter, ResolvedProvider, select_compatible_model
from ..capabilities import TaskRequirements, infer_model_capabilities

DEFAULT_GEMINI_MODEL = "gemini-2.5-flash"


class GeminiAdapter(ProviderAdapter):
    """Adapter for Google Gemini Developer API."""

    name = "gemini"
    is_local_adapter = False

    def _api_key(self, secrets: dict[str, str]) -> str:
        return (secrets.get("GEMINI_API_KEY") or secrets.get("GOOGLE_API_KEY") or "").strip()

    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        del timeout
        key = self._api_key(secrets)
        models = [DEFAULT_GEMINI_MODEL, "gemini-2.5-pro"] if key else []
        caps = {m: infer_model_capabilities(self.name, m) for m in models}
        return ProbeResult(
            provider=self.name,
            configured=bool(key),
            reachable=bool(key),
            is_local=False,
            models=models,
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
        candidates = (
            ["gemini-2.5-pro", DEFAULT_GEMINI_MODEL]
            if task_req and task_req.task in ("reasoning", "coding")
            else [DEFAULT_GEMINI_MODEL, "gemini-2.5-pro"]
        )
        picked = select_compatible_model(
            self.name,
            candidates,
            preferred_model=preferred_model,
            task_req=task_req,
            local_only=local_only,
        )
        if picked is None:
            return None
        model_name, caps = picked
        return ResolvedProvider(
            provider=self.name,
            model=model_name,
            api_key=key,
            capabilities=caps,
        )

    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        from pydantic_ai.models.google import GoogleModel
        from pydantic_ai.providers.google import GoogleProvider

        return GoogleModel(resolved.model, provider=GoogleProvider(api_key=resolved.api_key))

    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/"
            f"{resolved.model}:generateContent?key={resolved.api_key}"
        )
        body = json.dumps(
            {
                "system_instruction": {"parts": [{"text": system_prompt}]},
                "contents": [{"parts": [{"text": user_prompt}]}],
            }
        ).encode("utf-8")
        req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        cands = data.get("candidates") or []
        if cands:
            parts = ((cands[0].get("content") or {}).get("parts")) or []
            for part in parts:
                txt = part.get("text")
                if txt:
                    yield str(txt)
