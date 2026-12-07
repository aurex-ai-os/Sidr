"""On-demand runtime detection, interactive prompting, and user-space installation for Wine."""

from __future__ import annotations

import contextlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from .analyzer import ExeAnalysis

_DXVK_RELEASE_API = "https://api.github.com/repos/doitsujin/dxvk/releases/latest"
_VKD3D_RELEASE_API = "https://api.github.com/repos/HansKristian-Work/vkd3d-proton/releases/latest"
_MONO_INDEX_URL = "https://dl.winehq.org/wine/wine-mono/"
_DEFAULT_MONO_VER = "11.3.0"
_PROMPT_CACHE_FILE = "runtime-prompts.json"


@dataclass(slots=True)
class RuntimeRequirement:
    """Describes a missing runtime or host package needed for smooth execution."""

    kind: str  # "wine" | "dxvk" | "vkd3d" | "mono" | "7z" | "static_ttf"
    title: str
    reason: str
    size_mb: int
    install_target: str
    is_system_pkg: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def has_static_ttf_fonts() -> bool:
    """Return True when static Liberation or Noto TrueType fonts are available."""
    candidates = (
        Path("/usr/share/fonts/liberation/LiberationSans-Regular.ttf"),
        Path("/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"),
        Path("/usr/share/fonts/liberation-sans/LiberationSans-Regular.ttf"),
        Path("/usr/share/fonts/noto/NotoSans-Regular.ttf"),
        Path("/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"),
        Path("/run/current-system/sw/share/X11/fonts/LiberationSans-Regular.ttf"),
    )
    return any(p.is_file() for p in candidates)


def _read_prompt_decisions(data_dir: Path) -> dict[str, str]:
    p = data_dir / _PROMPT_CACHE_FILE
    if not p.is_file():
        return {}
    try:
        obj = json.loads(p.read_text(encoding="utf-8"))
        return {str(k): str(v) for k, v in obj.items()} if isinstance(obj, dict) else {}
    except Exception:
        return {}


def save_runtime_prompt_decision(data_dir: Path, kind: str, decision: str) -> None:
    """Persist 'accepted' or 'declined' so declined prompts do not nag repeatedly."""
    data_dir.mkdir(parents=True, exist_ok=True)
    cache = _read_prompt_decisions(data_dir)
    cache[kind] = decision
    p = data_dir / _PROMPT_CACHE_FILE
    tmp = data_dir / f"{_PROMPT_CACHE_FILE}.tmp.{os.getpid()}"
    tmp.write_text(json.dumps(cache, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, p)


def assess_missing_runtimes(
    analysis: ExeAnalysis,
    status: dict[str, Any],
    *,
    data_dir: Path | None = None,
    include_declined: bool = False,
    force_dxvk: bool = False,
) -> list[RuntimeRequirement]:
    """Identify missing runtimes/tools needed by *analysis* given host *status*."""
    reqs: list[RuntimeRequirement] = []
    if not bool(status.get("wine_installed")):
        reqs.append(
            RuntimeRequirement(
                kind="wine",
                title="Wine Windows Compatibility Layer",
                reason="Required to run Windows .exe/.msi applications on Linux",
                size_mb=320,
                install_target="system packages (wine, wine-gecko, winetricks, 7z, ttf-liberation)",
                is_system_pkg=True,
            )
        )
        return reqs

    vk_ok = bool(status.get("vulkan_available"))
    dxvk_enabled = bool(status.get("dxvk_enabled", True))
    needs_dxvk_layer = (
        force_dxvk
        or analysis.needs_dxvk
        or getattr(analysis, "is_chromium", False)
        or analysis.is_electron_asar
    )
    if vk_ok and dxvk_enabled and not bool(status.get("dxvk_available")) and needs_dxvk_layer:
        reqs.append(
            RuntimeRequirement(
                kind="dxvk",
                title="DXVK (Direct3D 9/10/11 -> Vulkan)",
                reason="Prevents Chromium/DirectX/WebView hangs and white screens under wined3d",
                size_mb=15,
                install_target="~/.local/share/sidr/dxvk",
                is_system_pkg=False,
            )
        )

    if vk_ok and not bool(status.get("vkd3d_available")) and analysis.needs_vkd3d:
        reqs.append(
            RuntimeRequirement(
                kind="vkd3d",
                title="VKD3D-Proton (Direct3D 12 -> Vulkan)",
                reason="Required for DirectX 12 apps without a Windows VM",
                size_mb=10,
                install_target="~/.local/share/sidr/vkd3d",
                is_system_pkg=False,
            )
        )

    if not bool(status.get("mono_available")) and (
        analysis.needs_dotnet or analysis.has_net_framework
    ):
        reqs.append(
            RuntimeRequirement(
                kind="mono",
                title="Wine Mono (.NET Runtime)",
                reason="Required for .NET Framework / WPF applications",
                size_mb=55,
                install_target="~/.local/share/sidr/mono",
                is_system_pkg=False,
            )
        )

    if (analysis.is_7z_sfx or analysis.installer_type in ("inno", "nsis", "msi")) and (
        shutil.which("7z") is None
    ):
        reqs.append(
            RuntimeRequirement(
                kind="7z",
                title="7-Zip Archive Extractor (7z)",
                reason="Extracts self-extracting installers cleanly when setup UIs stall",
                size_mb=3,
                install_target="system package (7zip / p7zip)",
                is_system_pkg=True,
            )
        )

    if not has_static_ttf_fonts():
        reqs.append(
            RuntimeRequirement(
                kind="static_ttf",
                title="Static TrueType Fonts (Liberation Sans)",
                reason="Prevents JavaFX/Windows LogicalFont NullPointerException crashes",
                size_mb=4,
                install_target="system package (ttf-liberation)",
                is_system_pkg=True,
            )
        )

    if data_dir is not None and not include_declined:
        decisions = _read_prompt_decisions(data_dir)
        reqs = [r for r in reqs if decisions.get(r.kind) != "declined"]

    return reqs


def _is_interactive_allowed(interactive: bool | None) -> bool:
    if interactive is False:
        return False
    return not (
        interactive is None
        and (os.environ.get("PYTEST_CURRENT_TEST") or os.environ.get("SIDR_EXE_NO_PROMPT") == "1")
    )


def prompt_missing_runtime(req: RuntimeRequirement, *, interactive: bool | None = None) -> bool:
    """Prompt user via TTY or desktop dialog to download/install a missing runtime."""
    if not _is_interactive_allowed(interactive):
        return False

    msg = (
        f"Missing required runtime: {req.title}\n\n"
        f"Why needed: {req.reason}\n"
        f"Install target: {req.install_target} (~{req.size_mb} MB)\n\n"
        "Download and set it up now?"
    )

    if sys.stdin.isatty() and sys.stdout.isatty():
        sys.stderr.write(
            f"[hybrid-run] Missing {req.title} (~{req.size_mb} MB; {req.reason}). "
            f"Download & install to {req.install_target}? [Y/n]: "
        )
        sys.stderr.flush()
        ans = sys.stdin.readline().strip().lower()
        return ans in ("", "y", "yes")

    has_display = bool(os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY"))
    if not has_display:
        return False

    kdialog = shutil.which("kdialog")
    if kdialog:
        with contextlib.suppress(Exception):
            res = subprocess.run(
                [kdialog, "--title", "Sidr Windows Compatibility", "--yesno", msg],
                capture_output=True,
                timeout=60.0,
                check=False,
            )
            return res.returncode == 0

    zenity = shutil.which("zenity")
    if zenity:
        with contextlib.suppress(Exception):
            res = subprocess.run(
                [
                    zenity,
                    "--question",
                    "--title=Sidr Windows Compatibility",
                    f"--text={msg}",
                ],
                capture_output=True,
                timeout=60.0,
                check=False,
            )
            return res.returncode == 0

    return False


def _notify_runtime_status(title: str, body: str) -> None:
    if os.environ.get("PYTEST_CURRENT_TEST"):
        return
    notify = shutil.which("notify-send")
    if notify and (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
        with contextlib.suppress(Exception):
            subprocess.run(
                [notify, "-a", "Sidr", title, body],
                capture_output=True,
                timeout=2.0,
                check=False,
            )


def _urlopen_is_mocked() -> bool:
    return getattr(urllib.request.urlopen, "__module__", "") != "urllib.request"


def _fetch_json(url: str, timeout: float = 12.0) -> dict[str, Any]:
    if not _urlopen_is_mocked():
        curl = shutil.which("curl")
        if curl:
            res = subprocess.run(
                [
                    curl,
                    "-fsSL",
                    "--connect-timeout",
                    "10",
                    "--max-time",
                    str(int(timeout)),
                    "-A",
                    "sidr-hybrid-run/1.0",
                    "-H",
                    "Accept: application/vnd.github+json",
                    url,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode == 0:
                data = json.loads(res.stdout or "{}")
                return data if isinstance(data, dict) else {}
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "sidr-hybrid-run/1.0", "Accept": "application/vnd.github+json"},
    )
    with urllib.request.urlopen(req, timeout=min(timeout, 15.0)) as resp:  # nosec B310
        data = json.loads(resp.read().decode("utf-8", errors="replace"))
    return data if isinstance(data, dict) else {}


def _download_file(url: str, dest: Path, timeout: float = 90.0) -> None:
    if not url.startswith("https://"):
        raise ValueError(f"Refusing non-HTTPS runtime URL: {url}")
    if not _urlopen_is_mocked():
        curl = shutil.which("curl")
        if curl:
            res = subprocess.run(
                [
                    curl,
                    "-fsSL",
                    "--connect-timeout",
                    "10",
                    "--max-time",
                    str(int(timeout)),
                    "-A",
                    "sidr-hybrid-run/1.0",
                    "-o",
                    str(dest),
                    url,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode == 0 and dest.is_file():
                return
            raise RuntimeError(res.stderr.strip() or f"curl failed downloading {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "sidr-hybrid-run/1.0"})
    with urllib.request.urlopen(req, timeout=min(timeout, 20.0)) as resp, dest.open("wb") as out:  # nosec B310
        shutil.copyfileobj(resp, out)


def _safe_extract_tar(archive_path: Path, dest_dir: Path) -> None:
    resolved_dest = dest_dir.resolve()
    with tarfile.open(archive_path, mode="r:*") as tf:
        for member in tf.getmembers():
            if member.issym() or member.islnk():
                continue
            target_p = (dest_dir / member.name).resolve()
            if not target_p.is_relative_to(resolved_dest):
                raise ValueError(f"Unsafe archive entry path: {member.name}")
        tf.extractall(dest_dir, filter="data")


def _install_dll_tarball(
    *,
    kind: str,
    api_url: str,
    asset_suffix: str,
    target_root: Path,
    probe_dll: str,
    sub32_aliases: tuple[str, ...] = ("x32", "x86", "lib32", "32"),
) -> dict[str, Any]:
    meta = _fetch_json(api_url)
    tag = str(meta.get("tag_name") or "latest")
    raw_assets = meta.get("assets")
    assets = raw_assets if isinstance(raw_assets, list) else []
    asset_url = ""
    for item in assets:
        if isinstance(item, dict):
            name = str(item.get("name") or "")
            url = str(item.get("browser_download_url") or "")
            if name.endswith(asset_suffix) and url.startswith("https://"):
                asset_url = url
                break
    if not asset_url:
        return {"ok": False, "kind": kind, "error": f"No {asset_suffix} asset found for {kind}"}

    with tempfile.TemporaryDirectory(prefix=f"sidr-{kind}-") as tmp_str:
        tmp_dir = Path(tmp_str)
        archive = tmp_dir / f"pkg{asset_suffix}"
        _download_file(asset_url, archive)

        extract_dir = tmp_dir / "extracted"
        extract_dir.mkdir(parents=True, exist_ok=True)
        if asset_suffix == ".tar.zst":
            tar_bin = shutil.which("tar")
            if not tar_bin:
                return {"ok": False, "kind": kind, "error": "tar binary not found"}
            res = subprocess.run(
                [tar_bin, "--zstd", "-xf", str(archive), "-C", str(extract_dir)],
                capture_output=True,
                text=True,
                timeout=60.0,
                check=False,
            )
            if res.returncode != 0:
                return {
                    "ok": False,
                    "kind": kind,
                    "error": res.stderr.strip() or f"Failed extracting {archive.name}",
                }
        else:
            _safe_extract_tar(archive, extract_dir)

        x64_src: Path | None = None
        x32_src: Path | None = None
        for p in extract_dir.rglob(probe_dll):
            if not p.is_file():
                continue
            pname = p.parent.name.lower()
            if pname in ("x64", "lib64", "64"):
                x64_src = p.parent
            elif pname in sub32_aliases:
                x32_src = p.parent

        if x64_src is None and x32_src is None:
            return {"ok": False, "kind": kind, "error": f"{probe_dll} missing from archive"}

        target_root.mkdir(parents=True, exist_ok=True)
        copied: list[str] = []
        for dst_name, src_dir in (("x64", x64_src), ("x32", x32_src)):
            if src_dir is None:
                continue
            dst_dir = target_root / dst_name
            dst_dir.mkdir(parents=True, exist_ok=True)
            for dll in src_dir.glob("*.dll"):
                shutil.copy2(dll, dst_dir / dll.name)
                os.chmod(dst_dir / dll.name, 0o755)
                copied.append(f"{dst_name}/{dll.name}")

    return {
        "ok": bool(copied),
        "kind": kind,
        "version": tag,
        "url": asset_url,
        "path": str(target_root),
        "files_count": len(copied),
    }


def _install_mono_tarball(target_root: Path) -> dict[str, Any]:
    ver = _DEFAULT_MONO_VER
    with contextlib.suppress(Exception):
        req = urllib.request.Request(_MONO_INDEX_URL, headers={"User-Agent": "sidr-hybrid-run/1.0"})
        with urllib.request.urlopen(req, timeout=8.0) as resp:  # nosec B310
            html = resp.read().decode("utf-8", errors="ignore")
        vers = re.findall(r'href="([0-9]+\.[0-9]+\.[0-9]+)/"', html)
        if vers:
            ver = sorted(vers, key=lambda s: tuple(int(x) for x in s.split(".")))[-1]

    url = f"{_MONO_INDEX_URL}{ver}/wine-mono-{ver}-x86.tar.xz"
    with tempfile.TemporaryDirectory(prefix="sidr-mono-") as tmp_str:
        tmp_dir = Path(tmp_str)
        archive = tmp_dir / f"wine-mono-{ver}-x86.tar.xz"
        _download_file(url, archive, timeout=180.0)
        target_root.mkdir(parents=True, exist_ok=True)
        _safe_extract_tar(archive, target_root)

    return {
        "ok": True,
        "kind": "mono",
        "version": ver,
        "url": url,
        "path": str(target_root),
    }


def _install_system_packages(kind: str) -> dict[str, Any]:
    repo_root = Path(__file__).resolve().parents[2]
    install_sh = repo_root / "install.sh"
    if kind == "wine" and install_sh.is_file():
        cmd_str = f"{shlex.quote(str(install_sh))} --deps-only --with-wine"
    else:
        doctor_sh = repo_root / "scripts" / "doctor.sh"
        cmd_str = (
            f"{shlex.quote(str(doctor_sh))} --fix"
            if doctor_sh.is_file()
            else "sudo pacman -S --needed 7zip ttf-liberation"
        )

    if sys.stdin.isatty() and sys.stdout.isatty():
        if kind == "wine" and install_sh.is_file():
            res = subprocess.run([str(install_sh), "--deps-only", "--with-wine"], check=False)
            return {"ok": res.returncode == 0, "kind": kind, "command": cmd_str}
        doctor_sh = repo_root / "scripts" / "doctor.sh"
        if doctor_sh.is_file():
            res = subprocess.run([str(doctor_sh), "--fix"], check=False)
            return {"ok": res.returncode == 0, "kind": kind, "command": cmd_str}

    # GUI invocation: run inside user's preferred terminal or inform how to install safely
    for term in ("kitty", "alacritty", "foot", "konsole", "gnome-terminal"):
        tbin = shutil.which(term)
        if tbin:
            with contextlib.suppress(Exception):
                res = subprocess.run([tbin, "-e", "bash", "-lc", cmd_str], check=False)
                return {"ok": res.returncode == 0, "kind": kind, "command": cmd_str}

    return {
        "ok": False,
        "kind": kind,
        "error": f"Run in terminal to install system dependency: {cmd_str}",
        "command": cmd_str,
    }


def install_runtime(kind: str, *, data_dir: Path) -> dict[str, Any]:
    """Download and set up a missing Windows compatibility runtime in *data_dir*."""
    norm = kind.strip().lower()
    if norm == "dxvk":
        _notify_runtime_status("Sidr Windows Compatibility", "Downloading & setting up DXVK...")
        return _install_dll_tarball(
            kind="dxvk",
            api_url=_DXVK_RELEASE_API,
            asset_suffix=".tar.gz",
            target_root=data_dir / "dxvk",
            probe_dll="d3d11.dll",
        )
    if norm in ("vkd3d", "vkd3d-proton"):
        _notify_runtime_status(
            "Sidr Windows Compatibility", "Downloading & setting up VKD3D-Proton..."
        )
        return _install_dll_tarball(
            kind="vkd3d",
            api_url=_VKD3D_RELEASE_API,
            asset_suffix=".tar.zst",
            target_root=data_dir / "vkd3d",
            probe_dll="d3d12.dll",
        )
    if norm == "mono":
        _notify_runtime_status(
            "Sidr Windows Compatibility", "Downloading & setting up Wine Mono (.NET)..."
        )
        return _install_mono_tarball(data_dir / "mono")
    if norm in ("wine", "7z", "static_ttf"):
        return _install_system_packages(norm)
    return {"ok": False, "kind": norm, "error": f"Unknown runtime kind: {kind}"}
