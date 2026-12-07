"""Deterministic zero-dependency offline diagnostics adapter."""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any

from ..base import ProbeResult, ProviderAdapter, ResolvedProvider, collect_offline_diagnostics
from ..capabilities import TaskRequirements, infer_model_capabilities

OFFLINE_MODEL_ID = "sidr-offline-diagnostics"


class OfflineAdapter(ProviderAdapter):
    """Built-in local diagnostics responder when no LLM is selected or configured."""

    name = "offline"
    is_local_adapter = True

    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        del secrets, timeout
        caps = {OFFLINE_MODEL_ID: infer_model_capabilities(self.name, OFFLINE_MODEL_ID)}
        return ProbeResult(
            provider=self.name,
            configured=True,
            reachable=True,
            is_local=True,
            models=[OFFLINE_MODEL_ID],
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
        del secrets, preferred_model, local_only, probe_result
        caps = infer_model_capabilities(self.name, OFFLINE_MODEL_ID)
        if not explicit_request and not caps.satisfies(task_req):
            return None
        return ResolvedProvider(
            provider=self.name,
            model=OFFLINE_MODEL_ID,
            capabilities=caps,
        )

    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        del resolved
        return None

    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        del resolved, system_prompt, user_prompt
        diag = collect_offline_diagnostics()
        lines = [
            "Sidr Offline Diagnostics (no local Ollama daemon or cloud API key configured):\n",
            f"- Load Average: {diag.get('load_avg', 'n/a')}",
            f"- Memory: {diag.get('memory', 'n/a')}",
            f"- Home Disk: {diag.get('disk_home', 'n/a')}",
            f"- Uptime: {diag.get('uptime', 'n/a')}",
        ]
        if diag.get("gpu"):
            lines.append(f"- GPU: {diag['gpu']}")
        if diag.get("active_window"):
            lines.append(f"- Active Window: {diag['active_window']}")
        lines.append(
            "\nTip: Start Ollama (`ollama serve`) or add an API key to "
            "`~/.config/sidr/secrets.env` for full generative replies."
        )
        text = "\n".join(lines)
        yield from text.splitlines(keepends=True)
