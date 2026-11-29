"""Provider-neutral model router (Ollama, llama.cpp, Gemini, Anthropic, OpenAI, Offline)."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import urllib.error
import urllib.request
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .omniroute import (
    DEFAULT_OMNIROUTE_URL,
    find_omniroute_bin,
    get_omniroute_version,
    is_omniroute_reachable,
    probe_omniroute_models,
)
from .omniroute import (
    pick_default_model as pick_omniroute_default_model,
)

SECRETS_ENV_PATH = Path.home() / ".config" / "sidr" / "secrets.env"


def load_secrets_env(path: Path | None = None) -> dict[str, str]:
    """Load key=value pairs cleanly from secrets.env merged beneath process env vars."""
    merged: dict[str, str] = {}
    env_path = (path or SECRETS_ENV_PATH).expanduser()
    if env_path.is_file():
        try:
            for line in env_path.read_text(encoding="utf-8", errors="ignore").splitlines():
                s = line.strip()
                if not s or s.startswith("#") or "=" not in s:
                    continue
                if s.startswith("export "):
                    s = s[7:].strip()
                key, val = s.split("=", 1)
                merged[key.strip()] = val.strip().strip("\"'")
        except OSError:
            pass
    for k in (
        "OLLAMA_HOST",
        "LLAMACPP_URL",
        "OMNIROUTE_URL",
        "OMNIROUTE_API_KEY",
        "GEMINI_API_KEY",
        "GOOGLE_API_KEY",
        "ANTHROPIC_API_KEY",
        "OPENAI_API_KEY",
        "OPENROUTER_API_KEY",
    ):
        if os.environ.get(k):
            merged[k] = os.environ[k]
    return merged


def probe_ollama_models(host: str = "http://127.0.0.1:11434", timeout: float = 0.45) -> list[str]:
    """Return local Ollama model names if the local daemon is responsive, else []."""
    url = host.rstrip("/") + "/api/tags"
    try:
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        models = data.get("models") or []
        return [str(m.get("name", "")).strip() for m in models if m.get("name")]
    except Exception:
        return []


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
    """Resolved backend selection ready for streaming or offline response."""

    provider: (
        str  # "ollama" | "llamacpp" | "gemini" | "anthropic" | "openai" | "openrouter" | "offline"
    )
    model: str
    endpoint: str = ""
    api_key: str = ""
    ollama_models: list[str] | None = None


class ProviderRouter:
    """Routes prompts cleanly across local Ollama, llama.cpp, cloud APIs, or Offline Diagnostics."""

    def __init__(self, secrets_path: Path | None = None) -> None:
        self.secrets = load_secrets_env(secrets_path)

    def probe_all(self) -> dict[str, Any]:
        ollama_host = self.secrets.get("OLLAMA_HOST", "http://127.0.0.1:11434")
        ollama_models = probe_ollama_models(ollama_host)
        llamacpp_url = self.secrets.get("LLAMACPP_URL", "")
        omni_url = self.secrets.get("OMNIROUTE_URL", DEFAULT_OMNIROUTE_URL)
        omni_key = self.secrets.get("OMNIROUTE_API_KEY", "")
        omni_bin = find_omniroute_bin()
        omni_running = is_omniroute_reachable(omni_url)
        omni_models = probe_omniroute_models(omni_url, api_key=omni_key) if omni_running else []
        cloud = {
            "gemini": bool(
                self.secrets.get("GEMINI_API_KEY") or self.secrets.get("GOOGLE_API_KEY")
            ),
            "anthropic": bool(self.secrets.get("ANTHROPIC_API_KEY")),
            "openai": bool(self.secrets.get("OPENAI_API_KEY")),
            "openrouter": bool(self.secrets.get("OPENROUTER_API_KEY")),
        }
        return {
            "ollama_running": len(ollama_models) > 0,
            "ollama_models": ollama_models,
            "llamacpp_configured": bool(llamacpp_url),
            "omniroute_installed": omni_bin is not None,
            "omniroute_version": get_omniroute_version(omni_bin) if omni_bin else "",
            "omniroute_running": omni_running,
            "omniroute_url": omni_url,
            "omniroute_models": omni_models,
            "cloud": cloud,
            "offline_available": True,
        }

    def resolve(
        self, preferred_provider: str = "auto", preferred_model: str = ""
    ) -> ResolvedProvider:
        prov = (preferred_provider or "auto").lower().strip()
        ollama_host = self.secrets.get("OLLAMA_HOST", "http://127.0.0.1:11434")
        omni_url = self.secrets.get("OMNIROUTE_URL", DEFAULT_OMNIROUTE_URL)
        omni_key = self.secrets.get("OMNIROUTE_API_KEY", "")

        if prov == "auto":
            if is_omniroute_reachable(omni_url):
                omni_mods = probe_omniroute_models(omni_url, api_key=omni_key)
                return ResolvedProvider(
                    provider="omniroute",
                    model=preferred_model or pick_omniroute_default_model(omni_mods),
                    endpoint=omni_url,
                    api_key=omni_key or "auto",
                )
            om = probe_ollama_models(ollama_host)
            if om:
                return ResolvedProvider(
                    provider="ollama",
                    model=preferred_model or om[0],
                    endpoint=ollama_host,
                    ollama_models=om,
                )
            if self.secrets.get("GEMINI_API_KEY") or self.secrets.get("GOOGLE_API_KEY"):
                return ResolvedProvider(
                    provider="gemini",
                    model=preferred_model or "gemini-2.5-flash",
                    api_key=self.secrets.get("GEMINI_API_KEY")
                    or self.secrets.get("GOOGLE_API_KEY", ""),
                )
            if self.secrets.get("ANTHROPIC_API_KEY"):
                return ResolvedProvider(
                    provider="anthropic",
                    model=preferred_model or "claude-sonnet-4-20250514",
                    api_key=self.secrets.get("ANTHROPIC_API_KEY", ""),
                )
            if self.secrets.get("OPENAI_API_KEY"):
                return ResolvedProvider(
                    provider="openai",
                    model=preferred_model or "gpt-4o-mini",
                    endpoint="https://api.openai.com/v1/chat/completions",
                    api_key=self.secrets.get("OPENAI_API_KEY", ""),
                )
            if self.secrets.get("OPENROUTER_API_KEY"):
                return ResolvedProvider(
                    provider="openrouter",
                    model=preferred_model or "openai/gpt-4o-mini",
                    endpoint="https://openrouter.ai/api/v1/chat/completions",
                    api_key=self.secrets.get("OPENROUTER_API_KEY", ""),
                )
            return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")

        if prov == "ollama":
            om = probe_ollama_models(ollama_host)
            if om or preferred_model:
                return ResolvedProvider(
                    provider="ollama",
                    model=preferred_model or (om[0] if om else "qwen2.5:7b"),
                    endpoint=ollama_host,
                    ollama_models=om,
                )
            return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")

        if prov == "llamacpp":
            return ResolvedProvider(
                provider="llamacpp",
                model=preferred_model or "local-model",
                endpoint=self.secrets.get(
                    "LLAMACPP_URL", "http://127.0.0.1:8080/v1/chat/completions"
                ),
            )

        if prov == "omniroute":
            omni_mods = probe_omniroute_models(omni_url, api_key=omni_key)
            if omni_mods or is_omniroute_reachable(omni_url) or preferred_model:
                return ResolvedProvider(
                    provider="omniroute",
                    model=preferred_model or pick_omniroute_default_model(omni_mods),
                    endpoint=omni_url,
                    api_key=omni_key or "auto",
                )
            return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")

        if prov == "gemini":
            key = self.secrets.get("GEMINI_API_KEY") or self.secrets.get("GOOGLE_API_KEY", "")
            if not key:
                return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")
            return ResolvedProvider("gemini", preferred_model or "gemini-2.5-flash", api_key=key)

        if prov == "anthropic":
            key = self.secrets.get("ANTHROPIC_API_KEY", "")
            if not key:
                return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")
            return ResolvedProvider(
                "anthropic", preferred_model or "claude-sonnet-4-20250514", api_key=key
            )

        if prov == "openai":
            key = self.secrets.get("OPENAI_API_KEY", "")
            if not key:
                return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")
            return ResolvedProvider(
                "openai",
                preferred_model or "gpt-4o-mini",
                endpoint="https://api.openai.com/v1/chat/completions",
                api_key=key,
            )

        if prov == "openrouter":
            key = self.secrets.get("OPENROUTER_API_KEY", "")
            if not key:
                return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")
            return ResolvedProvider(
                "openrouter",
                preferred_model or "openai/gpt-4o-mini",
                endpoint="https://openrouter.ai/api/v1/chat/completions",
                api_key=key,
            )

        return ResolvedProvider(provider="offline", model="sidr-offline-diagnostics")

    def stream_chat(
        self,
        resolved: ResolvedProvider,
        system_prompt: str,
        user_prompt: str,
    ) -> Iterator[str]:
        """Yield text chunks from the chosen provider with stdlib HTTP streaming."""
        if resolved.provider == "ollama":
            yield from self._stream_ollama(resolved, system_prompt, user_prompt)
            return
        if resolved.provider in ("openai", "openrouter", "llamacpp", "omniroute"):
            ep = resolved.endpoint
            if resolved.provider == "omniroute" and not ep.endswith("/chat/completions"):
                base = ep.rstrip("/")
                if not base.endswith("/v1"):
                    base += "/v1"
                ep = base + "/chat/completions"
            chat_res = (
                resolved
                if ep == resolved.endpoint
                else ResolvedProvider(
                    provider=resolved.provider,
                    model=resolved.model,
                    endpoint=ep,
                    api_key=resolved.api_key,
                )
            )
            yield from self._call_openai_compat(chat_res, system_prompt, user_prompt)
            return
        if resolved.provider == "anthropic":
            yield from self._call_anthropic(resolved, system_prompt, user_prompt)
            return
        if resolved.provider == "gemini":
            yield from self._call_gemini(resolved, system_prompt, user_prompt)
            return
        yield from self._offline_answer(user_prompt)

    def _stream_ollama(self, res: ResolvedProvider, sys_p: str, user_p: str) -> Iterator[str]:
        url = res.endpoint.rstrip("/") + "/api/chat"
        body = json.dumps(
            {
                "model": res.model,
                "stream": True,
                "messages": [
                    {"role": "system", "content": sys_p},
                    {"role": "user", "content": user_p},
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

    def _call_openai_compat(self, res: ResolvedProvider, sys_p: str, user_p: str) -> Iterator[str]:
        headers = {"Content-Type": "application/json"}
        if res.api_key:
            headers["Authorization"] = f"Bearer {res.api_key}"
        body = json.dumps(
            {
                "model": res.model,
                "stream": False,
                "messages": [
                    {"role": "system", "content": sys_p},
                    {"role": "user", "content": user_p},
                ],
            }
        ).encode("utf-8")
        req = urllib.request.Request(res.endpoint, data=body, headers=headers)
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        choices = data.get("choices") or []
        if choices:
            content = (choices[0].get("message") or {}).get("content") or ""
            if content:
                yield str(content)

    def _call_anthropic(self, res: ResolvedProvider, sys_p: str, user_p: str) -> Iterator[str]:
        body = json.dumps(
            {
                "model": res.model,
                "max_tokens": 1024,
                "system": sys_p,
                "messages": [{"role": "user", "content": user_p}],
            }
        ).encode("utf-8")
        req = urllib.request.Request(
            "https://api.anthropic.com/v1/messages",
            data=body,
            headers={
                "Content-Type": "application/json",
                "x-api-key": res.api_key,
                "anthropic-version": "2023-06-01",
            },
        )
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        for blk in data.get("content") or []:
            if isinstance(blk, dict) and blk.get("type") == "text":
                yield str(blk.get("text", ""))

    def _call_gemini(self, res: ResolvedProvider, sys_p: str, user_p: str) -> Iterator[str]:
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/"
            f"{res.model}:generateContent?key={res.api_key}"
        )
        body = json.dumps(
            {
                "system_instruction": {"parts": [{"text": sys_p}]},
                "contents": [{"parts": [{"text": user_p}]}],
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

    def _offline_answer(self, prompt: str) -> Iterator[str]:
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
