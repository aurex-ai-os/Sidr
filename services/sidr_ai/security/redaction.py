"""Consolidated secret detection and redaction for outbound prompts, logs, and memory."""

from __future__ import annotations

import re
from collections.abc import Iterable
from pathlib import Path
from typing import Any

_SECRET_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    # Private key blocks (closed or truncated)
    (
        re.compile(
            r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"
        ),
        "[REDACTED_PRIVATE_KEY]",
    ),
    (
        re.compile(
            r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP |ENCRYPTED )?PRIVATE KEY-----[\s\S]*"
        ),
        "[REDACTED_PRIVATE_KEY]",
    ),
    # OpenAI / Anthropic / OpenRouter API keys (`sk-...`, `sk-ant-...`, `sk-proj-...`, `sk-or-...`)
    (re.compile(r"sk-[A-Za-z0-9_-]{16,}"), "[REDACTED_API_KEY]"),
    # Google Gemini API keys
    (re.compile(r"AIza[0-9A-Za-z_-]{20,}"), "[REDACTED_GEMINI_KEY]"),
    # GitHub tokens
    (re.compile(r"gh[pousr]_[A-Za-z0-9_]{20,}"), "[REDACTED_GH_TOKEN]"),
    # Slack tokens
    (re.compile(r"xox[baprs]-[A-Za-z0-9-]{16,}"), "[REDACTED_SLACK_TOKEN]"),
    # AWS access keys
    (re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"), "[REDACTED_AWS_KEY]"),
    # HuggingFace & GitLab tokens
    (re.compile(r"\bhf_[A-Za-z0-9]{20,}\b"), "[REDACTED_HF_TOKEN]"),
    (re.compile(r"\bglpat-[A-Za-z0-9_-]{20,}\b"), "[REDACTED_GITLAB_TOKEN]"),
    # JWTs
    (
        re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"),
        "[REDACTED_JWT]",
    ),
    # HTTP(S) URLs containing userinfo credentials
    (re.compile(r"(https?://)([^/\s:@]+):([^/\s@]+)@"), r"\1[REDACTED_CREDENTIALS]@"),
    # Authorization Bearer tokens
    (re.compile(r"(Bearer\s+)[A-Za-z0-9._~+/=-]{16,}", re.I), r"\1[REDACTED_TOKEN]"),
    # Generic credential key=value / key: value assignments (skip already-redacted markers)
    (
        re.compile(
            r"((?:api[_-]?key|secret|token|password|passwd|auth[_-]?token|access[_-]?key|"
            r"client[_-]?secret|private[_-]?key|aws_secret_access_key)\s*[:=]\s*[\"']?)"
            r"(?!\[REDACTED)[^\s\"'\n]{6,}",
            re.I,
        ),
        r"\1[REDACTED]",
    ),
)

_SENSITIVE_ENV_VARS: frozenset[str] = frozenset(
    {
        "OPENAI_API_KEY",
        "ANTHROPIC_API_KEY",
        "GEMINI_API_KEY",
        "GOOGLE_API_KEY",
        "OPENROUTER_API_KEY",
        "OMNIROUTE_API_KEY",
        "HF_TOKEN",
        "HUGGINGFACE_HUB_TOKEN",
        "GITHUB_TOKEN",
        "GH_TOKEN",
        "AWS_SECRET_ACCESS_KEY",
        "AWS_SESSION_TOKEN",
    }
)


def extract_secrets_from_env_file(path: Path) -> set[str]:
    """Read literal secret values from a dotenv file (for exact-match outbound redaction)."""
    secrets: set[str] = set()
    if not path.is_file():
        return secrets
    try:
        for raw_line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, val = line.split("=", 1)
            key = key.strip()
            val = val.strip().strip('"').strip("'")
            if not val or len(val) < 8:
                continue
            # Do not scrub base URLs (such as localhost OmniRoute URLs) unless they carry userinfo
            if val.startswith(("http://", "https://")) and "@" not in val:
                continue
            if any(
                tag in key.upper()
                for tag in ("KEY", "TOKEN", "SECRET", "PASS", "AUTH", "CREDENTIAL")
            ):
                secrets.add(val)
    except OSError:
        return secrets
    return secrets


def redact_secrets(text: str, *, extra_secrets: Iterable[str] = ()) -> str:
    """Scrub API keys, bearer tokens, URL credentials, private keys, and registered secrets."""
    if not text:
        return text
    cleaned = text
    for literal in sorted((s for s in extra_secrets if len(s) >= 6), key=len, reverse=True):
        if literal in cleaned:
            cleaned = cleaned.replace(literal, "[REDACTED_SECRET]")
    for pat, repl in _SECRET_PATTERNS:
        cleaned = pat.sub(repl, cleaned)
    return cleaned


def redact_payload(obj: Any, *, extra_secrets: Iterable[str] = ()) -> Any:
    """Recursively redact strings inside dicts, lists, and tuples."""
    if isinstance(obj, str):
        return redact_secrets(obj, extra_secrets=extra_secrets)
    if isinstance(obj, dict):
        return {k: redact_payload(v, extra_secrets=extra_secrets) for k, v in obj.items()}
    if isinstance(obj, list):
        return [redact_payload(v, extra_secrets=extra_secrets) for v in obj]
    if isinstance(obj, tuple):
        return tuple(redact_payload(v, extra_secrets=extra_secrets) for v in obj)
    return obj


def scrubbed_subprocess_env(base_env: dict[str, str] | None = None) -> dict[str, str]:
    """Return an environment mapping with known API credential variables removed."""
    import os

    src = dict(os.environ if base_env is None else base_env)
    for var in list(src.keys()):
        upper = var.upper()
        if var in _SENSITIVE_ENV_VARS or upper.endswith(("_API_KEY", "_SECRET_KEY")):
            src.pop(var, None)
    return src
