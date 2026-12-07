"""Bounded cross-provider failover orchestrator with cancellation & partial-stream guards."""

from __future__ import annotations

import asyncio
import re
import time
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any

from .base import ResolvedProvider
from .registry import ProviderRegistry


class TurnCancelledError(RuntimeError):
    """Raised or returned when a caller cancels execution mid-turn."""


@dataclass(slots=True)
class ErrorClassification:
    """Normalized classification of a provider error for retry/failover policy."""

    kind: str  # rate_limit | billing_credit | server_error | timeout | auth | capability | ...
    reason: str
    retryable: bool
    failover_eligible: bool
    cancelled: bool = False
    retry_after_s: float | None = None


_RETRY_AFTER_RE = re.compile(
    r"(?:retry[-_\s]?after|retry\s+in|try again in|resets in)\s*[:=]?\s*"
    r"(\d+(?:\.\d+)?)\s*(s|sec|m|min|h)?",
    re.I,
)


def parse_retry_after_s(msg: str) -> float | None:
    """Extract bounded cooldown hint (1s..86400s) from provider error messages."""
    m = _RETRY_AFTER_RE.search(msg or "")
    if not m:
        return None
    val = float(m.group(1))
    unit = (m.group(2) or "s").lower()
    if unit.startswith("m"):
        val *= 60.0
    elif unit.startswith("h"):
        val *= 3600.0
    return max(1.0, min(86400.0, val))


@dataclass(slots=True)
class AttemptOutcome:
    """Result produced by invoking a single ResolvedProvider candidate."""

    result: dict[str, Any]
    emitted_side_effect: bool = False


@dataclass(slots=True)
class FailoverOutcome:
    """Final aggregated outcome across retry and failover attempts."""

    ok: bool
    selected: ResolvedProvider | None = None
    result: dict[str, Any] = field(default_factory=dict)
    attempts: list[dict[str, Any]] = field(default_factory=list)
    failovers: list[dict[str, str]] = field(default_factory=list)
    error: str = ""
    cancelled: bool = False


def classify_error(exc: BaseException | str) -> ErrorClassification:
    """Classify runtime exceptions/HTTP errors into retry & failover decisions."""
    if isinstance(exc, (asyncio.CancelledError, KeyboardInterrupt, TurnCancelledError)):
        return ErrorClassification(
            kind="cancelled",
            reason="Turn cancelled by caller",
            retryable=False,
            failover_eligible=False,
            cancelled=True,
        )

    msg = str(exc).strip()
    low = msg.lower()
    hint_s = parse_retry_after_s(msg)

    if any(
        t in low
        for t in ("402", "insufficient_quota", "billing", "credit balance", "out of credits")
    ):
        return ErrorClassification(
            kind="billing_credit",
            reason="billing/credit exhausted",
            retryable=False,
            failover_eligible=True,
            retry_after_s=hint_s or 3600.0,
        )
    if any(
        t in low
        for t in ("429", "rate limit", "too many requests", "quota", "resource_exhausted")
    ):
        return ErrorClassification(
            kind="rate_limit",
            reason="429 rate limit",
            retryable=True,
            failover_eligible=True,
            retry_after_s=hint_s,
        )
    if any(
        t in low
        for t in ("500", "502", "503", "504", "bad gateway", "service unavailable", "overloaded")
    ):
        return ErrorClassification(
            kind="server_error",
            reason=f"upstream server error ({msg[:80]})" if msg else "upstream 5xx error",
            retryable=True,
            failover_eligible=True,
        )
    if any(
        t in low
        for t in (
            "timeout",
            "timed out",
            "eai_again",
            "connection",
            "reset",
            "refused",
            "unreachable",
            "broken pipe",
            "eof",
        )
    ):
        return ErrorClassification(
            kind="timeout",
            reason="connection/timeout failure",
            retryable=True,
            failover_eligible=True,
        )
    if any(
        t in low
        for t in (
            "401",
            "403",
            "unauthorized",
            "invalid api key",
            "api_key_invalid",
            "authentication",
        )
    ):
        return ErrorClassification(
            kind="auth",
            reason="authentication failure",
            retryable=False,
            failover_eligible=True,
        )
    if any(
        t in low
        for t in ("model not found", "does not support", "unsupported", "404")
    ):
        return ErrorClassification(
            kind="capability",
            reason="model/capability mismatch",
            retryable=False,
            failover_eligible=True,
        )
    return ErrorClassification(
        kind="error",
        reason=msg[:120] or "provider error",
        retryable=False,
        failover_eligible=True,
    )


class FailoverOrchestrator:
    """Execute eligible provider candidates sequentially with bounded retries & circuit breaking."""

    def __init__(
        self,
        registry: ProviderRegistry,
        *,
        retry_delay_s: float = 0.25,
        sleep_fn: Callable[[float], None] | None = None,
    ) -> None:
        self.registry = registry
        self.retry_delay_s = max(0.0, float(retry_delay_s))
        self._sleep = sleep_fn or time.sleep

    def execute(
        self,
        candidates: list[ResolvedProvider],
        invoke_fn: Callable[[ResolvedProvider], AttemptOutcome],
        *,
        max_retries_per_provider: int = 1,
        failover_enabled: bool = True,
        emit: Callable[..., Any] | None = None,
        cancel_check: Callable[[], bool] | None = None,
    ) -> FailoverOutcome:
        """Run candidates in priority order without cycles, respecting cancellation & health."""
        if not candidates:
            return FailoverOutcome(ok=False, error="No eligible providers available.")

        # Deduplicate preserving priority order to guarantee cycle-free termination
        unique: list[ResolvedProvider] = []
        seen: set[tuple[str, str]] = set()
        for cand in candidates:
            key = (cand.provider, cand.model)
            if key not in seen:
                seen.add(key)
                unique.append(cand)
        if not failover_enabled:
            unique = unique[:1]

        attempts_log: list[dict[str, Any]] = []
        failovers_log: list[dict[str, str]] = []
        last_error = ""
        retry_cap = max(0, min(5, int(max_retries_per_provider)))

        for idx, cand in enumerate(unique):
            if cancel_check is not None and cancel_check():
                return FailoverOutcome(
                    ok=False,
                    attempts=attempts_log,
                    failovers=failovers_log,
                    error="Cancelled before provider execution.",
                    cancelled=True,
                )

            if idx > 0 and emit is not None:
                prev = unique[idx - 1]
                prev_reason = failovers_log[-1]["reason"] if failovers_log else "provider failure"
                emit(
                    "failover",
                    from_provider=prev.provider,
                    from_model=prev.model,
                    to_provider=cand.provider,
                    to_model=cand.model,
                    reason=prev_reason,
                )
                emit(
                    "provider_status",
                    provider=cand.provider,
                    model=cand.model,
                    status="active",
                    failover_from=prev.provider,
                )

            last_cls: ErrorClassification | None = None
            aborted_mid_stream = False

            for attempt_idx in range(1 + retry_cap):
                if cancel_check is not None and cancel_check():
                    return FailoverOutcome(
                        ok=False,
                        attempts=attempts_log,
                        failovers=failovers_log,
                        error="Cancelled during provider execution.",
                        cancelled=True,
                    )
                try:
                    outcome = invoke_fn(cand)
                    self.registry.record_success(cand.provider)
                    attempts_log.append(
                        {"provider": cand.provider, "model": cand.model, "ok": True}
                    )
                    return FailoverOutcome(
                        ok=True,
                        selected=cand,
                        result=outcome.result,
                        attempts=attempts_log,
                        failovers=failovers_log,
                    )
                except BaseException as exc:
                    cls = classify_error(exc)
                    last_cls = cls
                    last_error = f"{cand.provider} ({cand.model}) error: {exc}"
                    attempts_log.append(
                        {
                            "provider": cand.provider,
                            "model": cand.model,
                            "ok": False,
                            "kind": cls.kind,
                            "error": str(exc),
                        }
                    )
                    if cls.cancelled or (cancel_check is not None and cancel_check()):
                        return FailoverOutcome(
                            ok=False,
                            attempts=attempts_log,
                            failovers=failovers_log,
                            error=last_error,
                            cancelled=True,
                        )
                    # Partial output already emitted -> do not retry or splice from another provider
                    if getattr(exc, "emitted_side_effect", False):
                        aborted_mid_stream = True
                        break
                    if cls.retryable and attempt_idx < retry_cap:
                        if self.retry_delay_s > 0.0:
                            self._sleep(self.retry_delay_s)
                        continue
                    break

            self.registry.record_failure(
                cand.provider,
                last_error,
                kind=last_cls.kind if last_cls else "error",
            )
            cooldown_rem = self.registry.cooldown_remaining(cand.provider)
            if emit is not None:
                emit(
                    "provider_status",
                    provider=cand.provider,
                    model=cand.model,
                    status="cooldown" if cooldown_rem > 0 else "error",
                    reason=last_cls.reason if last_cls else "error",
                    cooldown_remaining_s=round(cooldown_rem, 2),
                )
            if aborted_mid_stream or not failover_enabled:
                break
            if idx + 1 < len(unique):
                failovers_log.append(
                    {
                        "from_provider": cand.provider,
                        "from_model": cand.model,
                        "to_provider": unique[idx + 1].provider,
                        "to_model": unique[idx + 1].model,
                        "reason": last_cls.reason if last_cls else "provider error",
                    }
                )

        return FailoverOutcome(
            ok=False,
            attempts=attempts_log,
            failovers=failovers_log,
            error=last_error or "All eligible providers failed.",
        )
