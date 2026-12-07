"""Backward-compatible shim re-exporting Sidr's Phase 1 provider subsystem."""

from __future__ import annotations

from .providers import (
    SECRETS_ENV_PATH,
    ModelCapabilities,
    ProviderRouter,
    ResolvedProvider,
    TaskRequirements,
    build_pydantic_model,
    classify_task,
    collect_offline_diagnostics,
    load_secrets_env,
    probe_ollama_models,
)

__all__ = [
    "SECRETS_ENV_PATH",
    "ModelCapabilities",
    "ProviderRouter",
    "ResolvedProvider",
    "TaskRequirements",
    "build_pydantic_model",
    "classify_task",
    "collect_offline_diagnostics",
    "load_secrets_env",
    "probe_ollama_models",
]
