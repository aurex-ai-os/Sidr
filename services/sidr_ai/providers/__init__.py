"""Sidr AI Phase 1 Provider Subsystem: capability routing, health cache, and true failover."""

from __future__ import annotations

from .adapters import build_default_adapters, probe_ollama_models
from .base import (
    SECRETS_ENV_PATH,
    ProbeResult,
    ProviderAdapter,
    ResolvedProvider,
    build_pydantic_model,
    collect_offline_diagnostics,
    load_secrets_env,
)
from .capabilities import (
    ModelCapabilities,
    TaskRequirements,
    classify_task,
    infer_model_capabilities,
    is_local_endpoint,
    is_omniroute_model_local,
)
from .failover import (
    AttemptOutcome,
    ErrorClassification,
    FailoverOrchestrator,
    FailoverOutcome,
    TurnCancelledError,
    classify_error,
)
from .registry import ProviderHealth, ProviderRegistry
from .router import CandidatePlan, LocalOnlyPolicyError, ProviderRouter

__all__ = [
    "SECRETS_ENV_PATH",
    "AttemptOutcome",
    "CandidatePlan",
    "ErrorClassification",
    "FailoverOrchestrator",
    "FailoverOutcome",
    "LocalOnlyPolicyError",
    "ModelCapabilities",
    "ProbeResult",
    "ProviderAdapter",
    "ProviderHealth",
    "ProviderRegistry",
    "ProviderRouter",
    "ResolvedProvider",
    "TaskRequirements",
    "TurnCancelledError",
    "build_default_adapters",
    "build_pydantic_model",
    "classify_error",
    "classify_task",
    "collect_offline_diagnostics",
    "infer_model_capabilities",
    "is_local_endpoint",
    "is_omniroute_model_local",
    "load_secrets_env",
    "probe_ollama_models",
]
