"""User-local OmniRoute gateway lifecycle helper (probe, install, setup, start/stop)."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_OMNIROUTE_PORT = 20128
DEFAULT_OMNIROUTE_URL = f"http://127.0.0.1:{DEFAULT_OMNIROUTE_PORT}/v1"
DEFAULT_OMNIROUTE_DASHBOARD = f"http://127.0.0.1:{DEFAULT_OMNIROUTE_PORT}"
SIDR_DATA_DIR = Path.home() / ".local" / "share" / "sidr"
NODE_DIR = SIDR_DATA_DIR / "node"
OMNIROUTE_PREFIX = SIDR_DATA_DIR / "omniroute"
OMNIROUTE_CACHE_PATH = SIDR_DATA_DIR / "omniroute-cache.json"
SYSTEMD_USER_DIR = Path.home() / ".config" / "systemd" / "user"
OMNIROUTE_SERVICE_NAME = "sidr-omniroute.service"


def find_node_bin() -> str | None:
    """Return a Node.js binary (>=22 preferred), checking Sidr user-local dir then PATH."""
    local_node = NODE_DIR / "bin" / "node"
    if local_node.is_file() and os.access(local_node, os.X_OK):
        return str(local_node)
    return shutil.which("node")


def find_npm_bin() -> str | None:
    local_npm = NODE_DIR / "bin" / "npm"
    if local_npm.is_file() and os.access(local_npm, os.X_OK):
        return str(local_npm)
    return shutil.which("npm")


def find_omniroute_bin() -> str | None:
    """Locate the installed omniroute executable."""
    candidates = [
        OMNIROUTE_PREFIX / "node_modules" / ".bin" / "omniroute",
        Path.home() / ".local" / "bin" / "omniroute",
    ]
    for cand in candidates:
        if cand.is_file() and os.access(cand, os.X_OK):
            return str(cand)
    return shutil.which("omniroute")


def _read_cached_models(base_url: str, cache_path: Path | None = None) -> list[str]:
    p = (cache_path or OMNIROUTE_CACHE_PATH).expanduser()
    if not p.is_file():
        return []
    try:
        raw = json.loads(p.read_text(encoding="utf-8"))
        if isinstance(raw, dict) and raw.get("url") == base_url:
            mods = raw.get("models")
            if isinstance(mods, list):
                return [str(m) for m in mods if m]
    except Exception:
        pass
    return []


def _write_cached_models(base_url: str, models: list[str], cache_path: Path | None = None) -> None:
    # Avoid overwriting good cached combos with generic root fallback ["auto"]
    real = [m for m in models if m and m != "auto"]
    if not real:
        return
    p = (cache_path or OMNIROUTE_CACHE_PATH).expanduser()
    try:
        p.parent.mkdir(parents=True, exist_ok=True)
        tmp = p.with_suffix(".json.tmp")
        tmp.write_text(
            json.dumps({"url": base_url, "models": models}, ensure_ascii=False),
            encoding="utf-8",
        )
        os.replace(tmp, p)
    except OSError:
        pass


def probe_omniroute_models(
    base_url: str = DEFAULT_OMNIROUTE_URL,
    timeout: float = 4.0,
    *,
    api_key: str = "",
    cache_path: Path | None = None,
) -> list[str]:
    """Return model IDs advertised by a running OmniRoute /v1/models endpoint, else []."""
    url = base_url.rstrip("/")
    if not url.endswith("/v1"):
        url = url + "/v1"
    url = url + "/models"
    headers: dict[str, str] = {}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    try:
        req = urllib.request.Request(url, headers=headers, method="GET")
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        items = data.get("data") or []
        models = [str(m.get("id", "")).strip() for m in items if m.get("id")]
        if models:
            _write_cached_models(base_url, models, cache_path=cache_path)
            return models
    except Exception:
        pass

    # If /v1/models timed out or required auth, confirm server is alive and reuse cached custom models
    try:
        root_url = base_url.split("/v1", 1)[0].rstrip("/") + "/"
        req2 = urllib.request.Request(root_url, method="GET")
        with urllib.request.urlopen(req2, timeout=min(timeout, 2.0)) as resp2:
            if 200 <= resp2.status < 500:
                cached = _read_cached_models(base_url, cache_path=cache_path)
                return cached if cached else ["auto"]
    except Exception:
        pass
    return []


def pick_default_model(models: list[str]) -> str:
    """Choose custom user combo (e.g. 'sidr') or active model ahead of generic 'auto'."""
    if not models:
        return "auto"
    if "sidr" in models:
        return "sidr"
    custom = [m for m in models if "/" not in m and m != "auto" and not m.startswith("auto/")]
    if custom:
        return custom[0]
    specific = [m for m in models if m != "auto" and not m.startswith("auto/")]
    if specific:
        return specific[0]
    return models[0]


def is_omniroute_reachable(base_url: str = DEFAULT_OMNIROUTE_URL, timeout: float = 1.2) -> bool:
    """True when the OmniRoute gateway HTTP port responds locally or remotely."""
    root = base_url.split("/v1", 1)[0].rstrip("/")
    for suffix in ("/v1/models", "/"):
        try:
            req = urllib.request.Request(root + suffix, method="GET")
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                if 200 <= resp.status < 500:
                    return True
        except Exception:
            continue
    return False


def get_omniroute_version(bin_path: str | None = None) -> str:
    target = bin_path or find_omniroute_bin()
    if not target:
        return ""
    env = os.environ.copy()
    local_node_bin = str(NODE_DIR / "bin")
    env["PATH"] = f"{local_node_bin}:{env.get('PATH', '')}"
    try:
        res = subprocess.run(
            [target, "--version"],
            capture_output=True,
            text=True,
            timeout=3.0,
            env=env,
            check=False,
        )
        if res.returncode == 0 and res.stdout.strip():
            return res.stdout.strip().splitlines()[-1]
    except Exception:
        pass
    pkg_json = OMNIROUTE_PREFIX / "node_modules" / "omniroute" / "package.json"
    if pkg_json.is_file():
        try:
            return str(json.loads(pkg_json.read_text(encoding="utf-8")).get("version", ""))
        except Exception:
            pass
    return ""


def get_status(base_url: str = DEFAULT_OMNIROUTE_URL) -> dict[str, Any]:
    bin_path = find_omniroute_bin()
    node_bin = find_node_bin()
    running = is_omniroute_reachable(base_url)
    models = probe_omniroute_models(base_url) if running else []
    service_path = SYSTEMD_USER_DIR / OMNIROUTE_SERVICE_NAME
    return {
        "installed": bin_path is not None,
        "bin_path": bin_path or "",
        "node_bin": node_bin or "",
        "version": get_omniroute_version(bin_path) if bin_path else "",
        "running": running,
        "url": base_url,
        "dashboard_url": base_url.split("/v1", 1)[0].rstrip("/"),
        "models": models,
        "service_file": str(service_path),
        "service_exists": service_path.is_file(),
    }


def _ensure_secrets_omniroute_default(secrets_path: Path | None = None) -> None:
    cfg = (secrets_path or (Path.home() / ".config" / "sidr" / "secrets.env")).expanduser()
    cfg.parent.mkdir(parents=True, exist_ok=True)
    lines = cfg.read_text(encoding="utf-8", errors="ignore").splitlines() if cfg.is_file() else []
    has_url = any(
        ln.strip().startswith("OMNIROUTE_URL=") for ln in lines if not ln.strip().startswith("#")
    )
    if not has_url:
        lines.append(f'OMNIROUTE_URL="{DEFAULT_OMNIROUTE_URL}"')
        tmp = cfg.with_suffix(".tmp")
        tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
        os.chmod(tmp, 0o600)
        os.replace(tmp, cfg)


def write_systemd_service() -> Path:
    """Create a user-level systemd service launching OmniRoute on port 20128."""
    node_bin = find_node_bin() or "/usr/bin/node"
    omni_bin = find_omniroute_bin() or str(Path.home() / ".local" / "bin" / "omniroute")
    node_bin_dir = str(Path(node_bin).parent)
    SYSTEMD_USER_DIR.mkdir(parents=True, exist_ok=True)
    service_path = SYSTEMD_USER_DIR / OMNIROUTE_SERVICE_NAME
    unit = (
        "[Unit]\n"
        "Description=OmniRoute Multi-Provider AI Gateway (Sidr)\n"
        "After=network-online.target\n\n"
        "[Service]\n"
        "Type=simple\n"
        f"Environment=PATH={node_bin_dir}:/usr/local/bin:/usr/bin\n"
        "Environment=OMNIROUTE_SERVER_HOST=127.0.0.1\n"
        f"Environment=PORT={DEFAULT_OMNIROUTE_PORT}\n"
        f"ExecStart={omni_bin}\n"
        "Restart=on-failure\n"
        "RestartSec=3\n\n"
        "[Install]\n"
        "WantedBy=default.target\n"
    )
    service_path.write_text(unit, encoding="utf-8")
    subprocess.run(["systemctl", "--user", "daemon-reload"], capture_output=True, check=False)
    return service_path


def install_and_setup(secrets_path: Path | None = None) -> dict[str, Any]:
    """Ensure Node v22+, omniroute package, symlink, secrets.env default, & systemd unit exist."""
    node_bin = find_node_bin()
    npm_bin = find_npm_bin()
    if not node_bin or not npm_bin:
        NODE_DIR.mkdir(parents=True, exist_ok=True)
        shasum_cmd = (
            "curl -fsSL https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt "
            "| grep -m1 'linux-x64\\.tar\\.xz$' | awk '{print $2}'"
        )
        res = subprocess.run(["sh", "-c", shasum_cmd], capture_output=True, text=True, check=False)
        tarball = res.stdout.strip()
        if not tarball:
            return {"ok": False, "error": "Failed to resolve Node.js v22 LTS download"}
        dl_cmd = (
            f"curl -fsSL https://nodejs.org/dist/latest-v22.x/{tarball} "
            f"| tar -xJ --strip-components=1 -C {json.dumps(str(NODE_DIR))}"
        )
        dl = subprocess.run(["sh", "-c", dl_cmd], capture_output=True, text=True, check=False)
        if dl.returncode != 0:
            return {"ok": False, "error": dl.stderr.strip() or "Failed to download Node v22"}
        npm_bin = find_npm_bin()
        node_bin = find_node_bin()

    if not npm_bin:
        return {"ok": False, "error": "npm binary unavailable after Node setup"}

    OMNIROUTE_PREFIX.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env["PATH"] = f"{Path(npm_bin).parent}:{env.get('PATH', '')}"
    inst = subprocess.run(
        [npm_bin, "install", "--prefix", str(OMNIROUTE_PREFIX), "omniroute"],
        capture_output=True,
        text=True,
        env=env,
        check=False,
    )
    if inst.returncode != 0:
        return {"ok": False, "error": inst.stderr.strip() or inst.stdout.strip()}

    local_bin = Path.home() / ".local" / "bin"
    local_bin.mkdir(parents=True, exist_ok=True)
    target_bin = OMNIROUTE_PREFIX / "node_modules" / ".bin" / "omniroute"
    link_path = local_bin / "omniroute"
    if link_path.exists() or link_path.is_symlink():
        link_path.unlink()
    link_path.symlink_to(target_bin)

    _ensure_secrets_omniroute_default(secrets_path)
    svc = write_systemd_service()
    st = get_status()
    st["ok"] = True
    st["service_file"] = str(svc)
    return st


def start_service() -> dict[str, Any]:
    if not find_omniroute_bin():
        return {"ok": False, "error": "OmniRoute not installed"}
    if not (SYSTEMD_USER_DIR / OMNIROUTE_SERVICE_NAME).is_file():
        write_systemd_service()
    res = subprocess.run(
        ["systemctl", "--user", "enable", "--now", OMNIROUTE_SERVICE_NAME],
        capture_output=True,
        text=True,
        check=False,
    )
    return {
        "ok": res.returncode == 0,
        "running": is_omniroute_reachable(),
        "stderr": res.stderr.strip(),
    }


def stop_service() -> dict[str, Any]:
    res = subprocess.run(
        ["systemctl", "--user", "disable", "--now", OMNIROUTE_SERVICE_NAME],
        capture_output=True,
        text=True,
        check=False,
    )
    return {
        "ok": res.returncode == 0,
        "running": is_omniroute_reachable(),
        "stderr": res.stderr.strip(),
    }
