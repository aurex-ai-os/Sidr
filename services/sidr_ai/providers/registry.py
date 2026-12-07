"""Provider health registry, TTL probe caching, and circuit-breaker cooldowns."""

from __future__ import annotations

import json
import os
import time
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .adapters import build_default_adapters
from .base import ProbeResult, ProviderAdapter


@dataclass(slots=True)
class ProviderHealth:
    """Per-provider circuit breaker & error telemetry."""

    consecutive_failures: int = 0
    cooldown_until: float = 0.0
    last_error: str = ""
    last_failure_kind: str = ""
    last_success_at: float = 0.0
    last_failure_at: float = 0.0


class ProviderRegistry:
    """Holds provider adapters, cached probes (TTL), and per-provider cooldown state."""

    def __init__(
        self,
        adapters: dict[str, ProviderAdapter] | None = None,
        *,
        probe_ttl_s: float = 15.0,
        base_cooldown_s: float = 15.0,
        max_cooldown_s: float = 120.0,
        data_dir: Path | None = None,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self.adapters: dict[str, ProviderAdapter] = (
            dict(adapters) if adapters is not None else build_default_adapters()
        )
        self.probe_ttl_s = max(0.0, float(probe_ttl_s))
        self.base_cooldown_s = max(0.1, float(base_cooldown_s))
        self.max_cooldown_s = max(self.base_cooldown_s, float(max_cooldown_s))
        self._clock: Callable[[], float] = clock or time.time
        self._data_dir = data_dir
        self._health_path: Path | None = (
            data_dir / "provider-health.json" if data_dir is not None else None
        )
        self._probe_cache: dict[str, tuple[float, ProbeResult]] = {}
        self._health: dict[str, ProviderHealth] = {}
        self._load_health()

    def _load_health(self) -> None:
        if self._health_path is None or not self._health_path.is_file():
            return
        try:
            raw = json.loads(self._health_path.read_text(encoding="utf-8"))
        except Exception:
            return
        if not isinstance(raw, dict):
            return
        now = self._clock()
        for name, item in raw.items():
            if not isinstance(item, dict):
                continue
            cooldown_until = float(item.get("cooldown_until", 0.0) or 0.0)
            failures = int(item.get("consecutive_failures", 0) or 0)
            # Clear expired failure counters cleanly on load
            if cooldown_until > 0.0 and now >= cooldown_until:
                failures = 0
                cooldown_until = 0.0
            self._health[str(name)] = ProviderHealth(
                consecutive_failures=failures,
                cooldown_until=cooldown_until,
                last_error=str(item.get("last_error", "")),
                last_failure_kind=str(item.get("last_failure_kind", "")),
                last_success_at=float(item.get("last_success_at", 0.0) or 0.0),
                last_failure_at=float(item.get("last_failure_at", 0.0) or 0.0),
            )

    def _save_health(self) -> None:
        if self._health_path is None:
            return
        try:
            self._health_path.parent.mkdir(parents=True, exist_ok=True)
            payload = {
                name: {
                    "consecutive_failures": h.consecutive_failures,
                    "cooldown_until": h.cooldown_until,
                    "last_error": h.last_error[:200],
                    "last_failure_kind": h.last_failure_kind,
                    "last_success_at": h.last_success_at,
                    "last_failure_at": h.last_failure_at,
                }
                for name, h in self._health.items()
            }
            tmp = self._health_path.with_suffix(".json.tmp")
            tmp.write_text(json.dumps(payload, indent=2), encoding="utf-8")
            os.replace(tmp, self._health_path)
        except OSError:
            pass

    def get_adapter(self, name: str) -> ProviderAdapter | None:
        return self.adapters.get(name.strip().lower())

    def invalidate_cache(self, provider: str | None = None) -> None:
        if provider is None:
            self._probe_cache.clear()
        else:
            self._probe_cache.pop(provider.strip().lower(), None)

    def probe_provider(
        self,
        provider: str,
        secrets: dict[str, str],
        *,
        force_refresh: bool = False,
        timeout: float = 2.0,
    ) -> ProbeResult | None:
        name = provider.strip().lower()
        adapter = self.adapters.get(name)
        if adapter is None:
            return None
        now = self._clock()
        if not force_refresh and self.probe_ttl_s > 0.0 and name in self._probe_cache:
            cached_at, cached_res = self._probe_cache[name]
            if (now - cached_at) < self.probe_ttl_s:
                return cached_res
        res = adapter.probe(secrets, timeout=timeout)
        self._probe_cache[name] = (now, res)
        return res

    def probe_all(
        self, secrets: dict[str, str], *, force_refresh: bool = False
    ) -> dict[str, ProbeResult]:
        out: dict[str, ProbeResult] = {}
        for name in self.adapters:
            res = self.probe_provider(name, secrets, force_refresh=force_refresh)
            if res is not None:
                out[name] = res
        return out

    def cooldown_remaining(self, provider: str) -> float:
        name = provider.strip().lower()
        h = self._health.get(name)
        if h is None or h.cooldown_until <= 0.0:
            return 0.0
        rem = h.cooldown_until - self._clock()
        if rem <= 0.0:
            # Cooldown expired: recover cleanly to half-open/healthy
            h.cooldown_until = 0.0
            h.consecutive_failures = 0
            return 0.0
        return rem

    def is_in_cooldown(self, provider: str) -> bool:
        return self.cooldown_remaining(provider) > 0.0

    def record_success(self, provider: str) -> None:
        name = provider.strip().lower()
        now = self._clock()
        h = self._health.setdefault(name, ProviderHealth())
        h.consecutive_failures = 0
        h.cooldown_until = 0.0
        h.last_error = ""
        h.last_failure_kind = ""
        h.last_success_at = now
        self._save_health()

    def record_failure(
        self,
        provider: str,
        error: str,
        *,
        kind: str = "transient",
        cooldown_seconds: float | None = None,
    ) -> float:
        name = provider.strip().lower()
        if name == "offline":
            return 0.0
        now = self._clock()
        h = self._health.setdefault(name, ProviderHealth())
        h.consecutive_failures += 1
        h.last_error = str(error)[:240]
        h.last_failure_kind = kind
        h.last_failure_at = now

        if cooldown_seconds is not None:
            delay = max(0.0, float(cooldown_seconds))
        elif kind == "auth":
            delay = min(self.max_cooldown_s, max(self.base_cooldown_s * 4.0, 60.0))
        else:
            exp = min(h.consecutive_failures - 1, 4)
            delay = min(self.max_cooldown_s, self.base_cooldown_s * float(2**exp))

        h.cooldown_until = now + delay
        self._save_health()
        return delay

    def clear_cooldown(self, provider: str) -> None:
        name = provider.strip().lower()
        if name in self._health:
            self._health[name].consecutive_failures = 0
            self._health[name].cooldown_until = 0.0
            self._save_health()

    def health_snapshot(self, provider: str) -> dict[str, Any]:
        name = provider.strip().lower()
        rem = self.cooldown_remaining(name)
        h = self._health.get(name)
        return {
            "healthy": rem <= 0.0 and (h is None or h.consecutive_failures == 0),
            "in_cooldown": rem > 0.0,
            "cooldown_remaining_s": round(rem, 2),
            "consecutive_failures": h.consecutive_failures if h else 0,
            "last_error": h.last_error if h else "",
            "last_failure_kind": h.last_failure_kind if h else "",
        }
