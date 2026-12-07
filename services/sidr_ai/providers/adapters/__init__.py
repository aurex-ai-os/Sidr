"""Built-in provider adapters registry."""

from __future__ import annotations

from ..base import ProviderAdapter
from .anthropic import AnthropicAdapter
from .gemini import GeminiAdapter
from .llamacpp import LlamaCppAdapter
from .offline import OfflineAdapter
from .ollama import OllamaAdapter, probe_ollama_models
from .omniroute import OmniRouteAdapter
from .openai_compat import OpenAICompatAdapter, build_openai_adapter, build_openrouter_adapter


def build_default_adapters() -> dict[str, ProviderAdapter]:
    """Instantiate all built-in provider adapters keyed by provider ID."""
    adapters: list[ProviderAdapter] = [
        OmniRouteAdapter(),
        OllamaAdapter(),
        LlamaCppAdapter(),
        GeminiAdapter(),
        AnthropicAdapter(),
        build_openai_adapter(),
        build_openrouter_adapter(),
        OfflineAdapter(),
    ]
    return {a.name: a for a in adapters}


__all__ = [
    "AnthropicAdapter",
    "GeminiAdapter",
    "LlamaCppAdapter",
    "OfflineAdapter",
    "OllamaAdapter",
    "OmniRouteAdapter",
    "OpenAICompatAdapter",
    "build_default_adapters",
    "probe_ollama_models",
]
