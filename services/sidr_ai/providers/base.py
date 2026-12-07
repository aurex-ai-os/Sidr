"""Provider adapter interface, Pydantic-AI model construction, and shared HTTP/env helpers."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import urllib.request
from abc import ABC, abstractmethod
from collections.abc import Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .. import HAS_PYDANTIC_AI
from .capabilities import ModelCapabilities, TaskRequirements, infer_model_capabilities

SECRETS_ENV_PATH = Path.home() / ".config" / "sidr" / "secrets.env"


def _unquote_env_value(raw: str) -> str:
    """Parse a single .env value supporting JSON-style double quotes and simple quotes."""
    val = raw.strip()
    if len(val) >= 2 and val.startswith('"') and val.endswith('"'):
        try:
            decoded = json.loads(val)
            if isinstance(decoded, str):
                return decoded
        except json.JSONDecodeError:
            pass
        return val[1:-1]
    if len(val) >= 2 and val.startswith("'") and val.endswith("'"):
        return val[1:-1]
    return val


def load_secrets_env(path: Path | None = None) -> dict[str, str]:
    """Load simple KEY=VALUE lines from ~/.config/sidr/secrets.env and process env."""
    env_map: dict[str, str] = {}
    target = (path or SECRETS_ENV_PATH).expanduser()
    if target.is_file():
        for raw_line in target.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            if line.startswith("export "):
                line = line[7:].strip()
            k, v = line.split("=", 1)
            k = k.strip()
            v = _unquote_env_value(v)
            if k:
                env_map[k] = v

    for env_k in (
        "GEMINI_API_KEY",
        "GOOGLE_API_KEY",
        "ANTHROPIC_API_KEY",
        "OPENAI_API_KEY",
        "OPENROUTER_API_KEY",
        "OLLAMA_HOST",
        "LLAMACPP_URL",
        "OMNIROUTE_URL",
        "OMNIROUTE_API_KEY",
    ):
        val = os.environ.get(env_k, "").strip()
        if val and env_k not in env_map:
            env_map[env_k] = val

    # Optional GNOME Keyring lookup via secret-tool when running interactively (not in tests)
    if (
        path is None
        and not os.environ.get("PYTEST_CURRENT_TEST")
        and shutil.which("secret-tool")
        and os.environ.get("DBUS_SESSION_BUS_ADDRESS")
    ):
        for sec_k in (
            "GEMINI_API_KEY",
            "GOOGLE_API_KEY",
            "ANTHROPIC_API_KEY",
            "OPENAI_API_KEY",
            "OPENROUTER_API_KEY",
            "OMNIROUTE_API_KEY",
        ):
            if sec_k in env_map:
                continue
            try:
                proc = subprocess.run(
                    ["secret-tool", "lookup", "service", "sidr-ai", "key", sec_k],
                    capture_output=True,
                    text=True,
                    timeout=0.5,
                    check=False,
                )
                if proc.returncode == 0 and proc.stdout.strip():
                    env_map[sec_k] = proc.stdout.strip()
            except Exception:
                pass
    return env_map


def collect_offline_diagnostics() -> dict[str, Any]:
    """Collect lightweight Tier-0 host telemetry using zero external Python dependencies."""
    info: dict[str, Any] = {}
    try:
        loadavg = Path("/proc/loadavg").read_text(encoding="utf-8").split()[:3]
        info["load_avg"] = " ".join(loadavg)
    except OSError:
        info["load_avg"] = "unknown"

    try:
        mem_lines = Path("/proc/meminfo").read_text(encoding="utf-8").splitlines()
        mem_map: dict[str, int] = {}
        for ln in mem_lines[:10]:
            parts = ln.split(":")
            if len(parts) == 2:
                val = int(parts[1].strip().split()[0])
                mem_map[parts[0]] = val
        total_gb = mem_map.get("MemTotal", 0) / (1024 * 1024)
        avail_gb = mem_map.get("MemAvailable", 0) / (1024 * 1024)
        info["memory"] = f"{total_gb - avail_gb:.1f} / {total_gb:.1f} GiB used"
    except Exception:
        info["memory"] = "unknown"

    try:
        up_sec = float(Path("/proc/uptime").read_text(encoding="utf-8").split()[0])
        hrs = int(up_sec // 3600)
        mins = int((up_sec % 3600) // 60)
        info["uptime"] = f"{hrs}h {mins}m"
    except Exception:
        info["uptime"] = "unknown"

    try:
        usage = shutil.disk_usage(Path.home())
        used_gb = usage.used / (1024**3)
        tot_gb = usage.total / (1024**3)
        info["disk_home"] = f"{used_gb:.0f} / {tot_gb:.0f} GiB ({usage.used * 100 // usage.total}%)"
    except Exception:
        info["disk_home"] = "unknown"

    if shutil.which("nvidia-smi"):
        try:
            res = subprocess.run(
                [
                    "nvidia-smi",
                    "--query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total",
                    "--format=csv,noheader,nounits",
                ],
                capture_output=True,
                text=True,
                timeout=1.0,
                check=False,
            )
            if res.returncode == 0 and res.stdout.strip():
                info["gpu"] = res.stdout.strip().splitlines()[0]
        except Exception:
            pass

    if shutil.which("hyprctl"):
        try:
            res = subprocess.run(
                ["hyprctl", "activewindow", "-j"],
                capture_output=True,
                text=True,
                timeout=0.5,
                check=False,
            )
            if res.returncode == 0 and res.stdout.strip():
                aw = json.loads(res.stdout)
                info["active_window"] = f"{aw.get('class', '')}: {aw.get('title', '')}".strip(": ")
        except Exception:
            pass

    return info


@dataclass(slots=True)
class ResolvedProvider:
    """Resolved backend selection ready for streaming, Pydantic AI V2 execution, or offline mode."""

    provider: str
    model: str
    endpoint: str = ""
    api_key: str = ""
    ollama_models: list[str] | None = None
    capabilities: ModelCapabilities | None = None

    def resolved_capabilities(self) -> ModelCapabilities:
        """Return explicit capabilities or infer them deterministically."""
        if self.capabilities is not None:
            return self.capabilities
        return infer_model_capabilities(self.provider, self.model, endpoint=self.endpoint)


@dataclass(slots=True)
class ProbeResult:
    """Cached or fresh probe telemetry for a single provider adapter."""

    provider: str
    configured: bool
    reachable: bool
    is_local: bool
    models: list[str] = field(default_factory=list)
    endpoint: str = ""
    capabilities_by_model: dict[str, ModelCapabilities] = field(default_factory=dict)
    error: str = ""
    extra: dict[str, Any] = field(default_factory=dict)


def normalize_openai_v1_base(url: str) -> str:
    """Normalize an OpenAI-compatible base or chat/completions URL into a `/v1` root URL."""
    ep = url.strip().rstrip("/")
    if ep.endswith("/chat/completions"):
        ep = ep[: -len("/chat/completions")]
    if not ep.endswith("/v1"):
        ep = ep + "/v1"
    return ep


def normalize_openai_chat_url(url: str) -> str:
    """Convert an OpenAI-compatible base or `/v1` URL into `/v1/chat/completions`."""
    ep = url.strip().rstrip("/")
    if ep.endswith("/chat/completions"):
        return ep
    if not ep.endswith("/v1"):
        ep = ep + "/v1"
    return ep + "/chat/completions"


def call_openai_compat_chat(
    endpoint: str,
    model: str,
    api_key: str,
    system_prompt: str,
    user_prompt: str,
    *,
    timeout: float = 30.0,
) -> Iterator[str]:
    """Perform an OpenAI-compatible `/chat/completions` request via stdlib urllib."""
    headers = {"Content-Type": "application/json"}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    body = json.dumps(
        {
            "model": model,
            "stream": False,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
        }
    ).encode("utf-8")
    req = urllib.request.Request(normalize_openai_chat_url(endpoint), data=body, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    choices = data.get("choices") or []
    if choices:
        content = (choices[0].get("message") or {}).get("content") or ""
        if content:
            yield str(content)


class ProviderAdapter(ABC):
    """Unified provider adapter handling probing, resolution, Pydantic AI model & stdlib chat."""

    name: str
    is_local_adapter: bool = False

    def is_model_local(self, model: str, endpoint: str = "") -> bool:
        """Check if a concrete model/endpoint pair stays local under `local_only`."""
        return infer_model_capabilities(self.name, model, endpoint=endpoint).is_local

    @abstractmethod
    def probe(self, secrets: dict[str, str], *, timeout: float = 2.0) -> ProbeResult:
        """Probe configuration, reachability, and available models."""

    @abstractmethod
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
        """Resolve an eligible model candidate matching capabilities and policy, else None."""

    @abstractmethod
    def build_pydantic_model(self, resolved: ResolvedProvider) -> Any | None:
        """Construct a Pydantic AI V2 Model instance for `resolved`, else None."""

    @abstractmethod
    def stream_chat(
        self, resolved: ResolvedProvider, system_prompt: str, user_prompt: str
    ) -> Iterator[str]:
        """Stream/yield response text chunks using stdlib HTTP fallback or offline diagnostics."""


def build_pydantic_model(resolved: ResolvedProvider) -> Any | None:
    """Construct a real Pydantic AI V2 Model via the registered adapter (zero duplicate wiring)."""
    if not HAS_PYDANTIC_AI or resolved.provider == "offline":
        return None
    from .adapters import build_default_adapters

    adapter = build_default_adapters().get(resolved.provider)
    if adapter is None:
        return None
    return adapter.build_pydantic_model(resolved)


def select_compatible_model(
    provider: str,
    candidates: list[str],
    *,
    preferred_model: str = "",
    endpoint: str = "",
    task_req: TaskRequirements | None = None,
    local_only: bool = False,
) -> tuple[str, ModelCapabilities] | None:
    """Select preferred or first model from candidates satisfying policy and task requirements."""
    ordered = [preferred_model] if preferred_model else list(candidates)
    for mod in ordered:
        name = mod.strip()
        if not name:
            continue
        caps = infer_model_capabilities(provider, name, endpoint=endpoint)
        if local_only and not caps.is_local:
            continue
        if caps.satisfies(task_req):
            return name, caps
    return None
