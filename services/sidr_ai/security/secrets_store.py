"""Clean-room Secret Service (`secret-tool` GNOME Keyring) & 0600 `secrets.env` store."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

from ..providers.base import SECRETS_ENV_PATH, _unquote_env_value, load_secrets_env

_KEYRING_SERVICE = "sidr-ai"
_VALID_ENV_KEY_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def _secret_tool_usable(*, allow_keyring: bool | None = None) -> bool:
    if allow_keyring is False:
        return False
    if allow_keyring is None and os.environ.get("PYTEST_CURRENT_TEST"):
        return False
    return bool(shutil.which("secret-tool") and os.environ.get("DBUS_SESSION_BUS_ADDRESS"))


def get_secret(
    key: str,
    *,
    env_path: Path | None = None,
    allow_keyring: bool | None = None,
) -> str:
    """Look up `key` in GNOME Keyring via `secret-tool`, falling back to `secrets.env`."""
    norm = (key or "").strip()
    if not norm:
        return ""
    if _secret_tool_usable(allow_keyring=allow_keyring):
        try:
            proc = subprocess.run(
                ["secret-tool", "lookup", "service", _KEYRING_SERVICE, "key", norm],
                capture_output=True,
                text=True,
                timeout=1.5,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                return proc.stdout.strip()
        except Exception:
            pass
    env_map = load_secrets_env(env_path)
    return env_map.get(norm, "")


def _write_env_map(target: Path, items: dict[str, str]) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(target.parent, 0o700)
    lines = ["# Sidr AI Provider Secrets & Local Endpoints (chmod 600)"]
    lines.extend(f"{k}={json.dumps(v)}" for k, v in sorted(items.items()) if k and v)
    content = "\n".join(lines) + "\n"
    tmp = target.with_suffix(".env.tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, content.encode("utf-8"))
    finally:
        os.close(fd)
    os.replace(tmp, target)
    os.chmod(target, 0o600)


def store_secret(
    key: str,
    value: str,
    *,
    env_path: Path | None = None,
    allow_keyring: bool | None = None,
) -> str:
    """Store `key` in GNOME Keyring if available or `0600` `secrets.env` and return backend."""
    norm = (key or "").strip()
    val = (value or "").strip()
    if not norm or not val:
        raise ValueError("Secret key and value must be non-empty")
    if "\n" in val or "\r" in val:
        raise ValueError("Secret value cannot contain newlines")

    if _secret_tool_usable(allow_keyring=allow_keyring):
        try:
            proc = subprocess.run(
                [
                    "secret-tool",
                    "store",
                    "--label",
                    f"Sidr AI: {norm}",
                    "service",
                    _KEYRING_SERVICE,
                    "key",
                    norm,
                ],
                input=val,
                capture_output=True,
                text=True,
                timeout=2.5,
                check=False,
            )
            if proc.returncode == 0:
                return "keyring"
        except Exception:
            pass

    target = (env_path or SECRETS_ENV_PATH).expanduser()
    cur = _read_env_file_only(target)
    cur[norm] = val
    _write_env_map(target, cur)
    return "secrets.env"


def delete_secret(
    key: str,
    *,
    env_path: Path | None = None,
    allow_keyring: bool | None = None,
) -> bool:
    """Remove `key` from Keyring and `secrets.env`. Returns True if deleted anywhere."""
    norm = (key or "").strip()
    if not norm:
        return False
    removed = False
    if _secret_tool_usable(allow_keyring=allow_keyring):
        try:
            proc = subprocess.run(
                ["secret-tool", "clear", "service", _KEYRING_SERVICE, "key", norm],
                capture_output=True,
                text=True,
                timeout=1.5,
                check=False,
            )
            if proc.returncode == 0:
                removed = True
        except Exception:
            pass

    target = (env_path or SECRETS_ENV_PATH).expanduser()
    if target.is_file():
        cur: dict[str, str] = {}
        for line in target.read_text(encoding="utf-8", errors="ignore").splitlines():
            s = line.strip()
            if not s or s.startswith("#") or "=" not in s:
                continue
            k, v = s.split("=", 1)
            k = k.strip()
            if k == norm:
                removed = True
                continue
            cur[k] = _unquote_env_value(v)
        _write_env_map(target, cur)
    return removed


def _read_env_file_only(target: Path) -> dict[str, str]:
    """Read key/value pairs directly from `secrets.env` without process env/keyring fallback."""
    out: dict[str, str] = {}
    if not target.is_file():
        return out
    for line in target.read_text(encoding="utf-8", errors="ignore").splitlines():
        s = line.strip()
        if not s or s.startswith("#") or "=" not in s:
            continue
        if s.startswith("export "):
            s = s[7:].strip()
        k, v = s.split("=", 1)
        k = k.strip()
        if k:
            out[k] = _unquote_env_value(v)
    return out


def update_secrets_batch(
    updates: dict[str, str],
    *,
    env_path: Path | None = None,
    allow_keyring: bool | None = None,
) -> dict[str, str]:
    """Merge `updates` into secrets storage without clobbering unrelated keys.

    Non-empty values are stored; empty values delete the specified key.
    """
    target = (env_path or SECRETS_ENV_PATH).expanduser()
    backends: dict[str, str] = {}
    for raw_k, raw_v in updates.items():
        key = str(raw_k or "").strip()
        if not key or not _VALID_ENV_KEY_RE.match(key):
            raise ValueError(f"Invalid secret key name: {raw_k!r}")
        val = str(raw_v or "").strip()
        if val:
            backends[key] = store_secret(
                key, val, env_path=target, allow_keyring=allow_keyring
            )
        else:
            delete_secret(key, env_path=target, allow_keyring=allow_keyring)
            backends[key] = "deleted"
    return backends


def export_secrets_map(
    *,
    env_path: Path | None = None,
    include_file_only: bool = False,
) -> dict[str, str]:
    """Return configured secrets/endpoints map for UI forms."""
    if include_file_only:
        return _read_env_file_only((env_path or SECRETS_ENV_PATH).expanduser())
    return load_secrets_env(env_path)
