"""Zero-idle-RAM Wine prefix manager, CoW provisioning, Z:\\ isolation, and 1024 MB quota."""

from __future__ import annotations

import argparse
import contextlib
import functools
import hashlib
import json
import os
import re
import shlex
import shutil
import stat
import struct
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .analyzer import VERB_ESTIMATED_MB, ExeAnalysis, analyze_exe, extract_jar_overlay
from .msix_unpacker import unpack_msix_to_prefix
from .recipes import AppRecipe, match_app_recipe
from .runtimes import (
    assess_missing_runtimes,
    install_runtime,
    prompt_missing_runtime,
    save_runtime_prompt_decision,
)
from .vm_manager import WinVmManager

DEFAULT_DISK_CAP_MB = 1024
MAX_DISK_CAP_MB = 8192
FASTPATH_FILENAME = ".sidr-fastpath.env"
FASTPATH_SCHEMA = "4"
WINED3D_JAVA_TOOL_OPTIONS = "-Dprism.order=sw -Dsun.java2d.d3d=false"
BASE_DLL_OVERRIDES = "mscoree,mshtml,winemenubuilder.exe="
DXVK_DLL_OVERRIDES = "mscoree,mshtml,winemenubuilder.exe=;d3d9,d3d10core,d3d11,dxgi=n,b"
DXVK_DLL_NAMES = ("d3d9.dll", "d3d10core.dll", "d3d11.dll", "dxgi.dll")
VKD3D_DLL_NAMES = ("d3d12.dll", "d3d12core.dll")


SYSTEM_GECKO_DIRS = (
    Path("/usr/share/wine/gecko"),
    Path("/usr/share/wine-gecko"),
    Path("/opt/wine/gecko"),
)
SYSTEM_MONO_DIRS = (
    Path("/usr/share/wine/mono"),
    Path("/usr/share/wine-mono"),
    Path("/opt/wine/mono"),
    Path.home() / ".local" / "share" / "sidr" / "mono",
)


def default_app_args_for_analysis(
    analysis: ExeAnalysis,
    *,
    dxvk_active: bool = False,
) -> list[str]:
    """Return Wine-safe runtime flags (e.g. Chromium/Electron sandbox bypass)."""
    if not (getattr(analysis, "is_chromium", False) or analysis.is_electron_asar):
        return []
    # --test-type suppresses the "unsupported command-line flag" infobar;
    # --disable-gpu prevents white Speed Dial / Ctrl+Tab frames under Wine.
    _ = dxvk_active
    return ["--no-sandbox", "--test-type", "--disable-gpu"]


def _has_local_runtime(dirs: tuple[Path, ...]) -> bool:
    """Return True when a local runtime directory (Gecko/Mono) is populated."""
    for d in dirs:
        try:
            if d.is_dir() and any(d.iterdir()):
                return True
        except OSError:
            continue
    return False


def _has_system_gecko(gecko_dirs: tuple[Path, ...] = SYSTEM_GECKO_DIRS) -> bool:
    """Return True when Wine Gecko is preinstalled locally (never triggers download popup)."""
    return _has_local_runtime(gecko_dirs)


def _has_system_mono(mono_dirs: tuple[Path, ...] = SYSTEM_MONO_DIRS) -> bool:
    """Return True when Wine Mono is preinstalled locally for ISO-free .NET support."""
    return _has_local_runtime(mono_dirs)


def _effective_dll_overrides(
    *,
    dxvk: bool = False,
    vkd3d: bool = False,
    gecko_dirs: tuple[Path, ...] = SYSTEM_GECKO_DIRS,
    mono_dirs: tuple[Path, ...] = SYSTEM_MONO_DIRS,
    extra_overrides: str = "",
) -> str:
    """Return WINEDLLOVERRIDES, keeping mshtml/mscoree disabled unless local runtimes exist."""
    overrides = DXVK_DLL_OVERRIDES if dxvk else BASE_DLL_OVERRIDES
    if _has_system_gecko(gecko_dirs):
        overrides = overrides.replace(",mshtml,", ",")
    if _has_system_mono(mono_dirs):
        overrides = overrides.replace("mscoree,", "", 1)
    if vkd3d:
        overrides = f"{overrides};d3d12,d3d12core=n,b"
    if extra_overrides:
        overrides = f"{overrides};{extra_overrides}"
    return overrides
USER_XDG_DIRS = (
    "Desktop",
    "Documents",
    "Downloads",
    "Music",
    "Pictures",
    "Videos",
)
USER_ISOLATE_DIRS = (*USER_XDG_DIRS, "Templates")
SENSITIVE_DOT_DIRS = frozenset(
    {
        ".ssh",
        ".gnupg",
        ".config",
        ".local",
        ".pki",
        ".mozilla",
        ".thunderbird",
        ".netrc",
        ".aws",
        ".kube",
    }
)
WIN32_THEME_PALETTES: dict[str, dict[str, str]] = {
    "dark": {
        "Window": "24 26 32",
        "WindowText": "230 234 242",
        "ButtonFace": "32 35 44",
        "ButtonText": "230 234 242",
        "ButtonHilight": "52 56 68",
        "ButtonLight": "42 46 58",
        "ButtonShadow": "16 18 22",
        "ButtonDkShadow": "12 14 18",
        "ButtonAlternateFace": "36 40 50",
        "Menu": "24 26 32",
        "MenuBar": "24 26 32",
        "MenuHilight": "59 130 246",
        "MenuText": "230 234 242",
        "Hilight": "59 130 246",
        "HilightText": "255 255 255",
        "HotTrackingColor": "96 165 250",
        "Scrollbar": "24 26 32",
        "AppWorkSpace": "20 22 28",
        "Background": "24 26 32",
        "GrayText": "138 144 158",
        "InfoWindow": "32 35 44",
        "InfoText": "230 234 242",
        "WindowFrame": "46 50 62",
        "ActiveBorder": "46 50 62",
        "InactiveBorder": "32 35 44",
        "ActiveTitle": "32 35 44",
        "GradientActiveTitle": "36 40 50",
        "TitleText": "230 234 242",
        "InactiveTitle": "24 26 32",
        "GradientInactiveTitle": "24 26 32",
        "InactiveTitleText": "138 144 158",
    },
    "light": {
        "Window": "245 247 250",
        "WindowText": "20 23 31",
        "ButtonFace": "236 240 245",
        "ButtonText": "20 23 31",
        "ButtonHilight": "255 255 255",
        "ButtonLight": "245 247 250",
        "ButtonShadow": "203 211 224",
        "ButtonDkShadow": "160 168 182",
        "ButtonAlternateFace": "228 232 238",
        "Menu": "245 247 250",
        "MenuBar": "245 247 250",
        "MenuHilight": "59 130 246",
        "MenuText": "20 23 31",
        "Hilight": "59 130 246",
        "HilightText": "255 255 255",
        "HotTrackingColor": "37 99 235",
        "Scrollbar": "235 238 244",
        "AppWorkSpace": "228 232 238",
        "Background": "245 247 250",
        "GrayText": "115 123 138",
        "InfoWindow": "255 255 255",
        "InfoText": "20 23 31",
        "WindowFrame": "203 211 224",
        "ActiveBorder": "203 211 224",
        "InactiveBorder": "228 232 238",
        "ActiveTitle": "236 240 245",
        "GradientActiveTitle": "245 247 250",
        "TitleText": "20 23 31",
        "InactiveTitle": "228 232 238",
        "GradientInactiveTitle": "228 232 238",
        "InactiveTitleText": "115 123 138",
    },
}
STRIP_SUBDIRS = (
    "drive_c/windows/Installer",
    "drive_c/windows/temp",
    "drive_c/windows/logs",
    "drive_c/windows/Help",
)
META_FILENAME = ".sidr-prefix.json"


class DiskCeilingExceededError(RuntimeError):
    """Raised when Wine prefix provisioning cannot fit within the 1024 MB cap."""


class WineMissingError(RuntimeError):
    """Raised when no wine binary is installed on the host."""


@dataclass(slots=True)
class ExeRuntimeConfig:
    dxvk_enabled: bool = True
    isolate_home: bool = True
    auto_heal_enabled: bool = True
    disk_cap_mb: int = DEFAULT_DISK_CAP_MB
    direct_msix_unpack: bool = True
    auto_escalate_vm: bool = True
    vm_profile: str = "auto"


def load_exe_runtime_config(config_path: Path | None = None) -> ExeRuntimeConfig:
    cfg_file = config_path or (Path.home() / ".config" / "ai-native-shell" / "config.json")
    if not cfg_file.is_file():
        return ExeRuntimeConfig()
    try:
        raw = json.loads(cfg_file.read_text(encoding="utf-8"))
        exe_sec = raw.get("exe") if isinstance(raw, dict) else None
        if not isinstance(exe_sec, dict):
            return ExeRuntimeConfig()
        cap = exe_sec.get("disk_cap_mb", DEFAULT_DISK_CAP_MB)
        cap_int = (
            int(cap)
            if isinstance(cap, int) and not isinstance(cap, bool)
            else DEFAULT_DISK_CAP_MB
        )
        cap_int = max(128, min(MAX_DISK_CAP_MB, cap_int))
        vm_prof = str(exe_sec.get("vm_profile", "auto")).strip().lower()
        if vm_prof not in ("auto", "nano", "creative"):
            vm_prof = "auto"
        return ExeRuntimeConfig(
            dxvk_enabled=bool(exe_sec.get("dxvk_enabled", True)),
            isolate_home=bool(exe_sec.get("isolate_home", True)),
            auto_heal_enabled=bool(exe_sec.get("auto_heal_enabled", True)),
            disk_cap_mb=cap_int,
            direct_msix_unpack=bool(exe_sec.get("direct_msix_unpack", True)),
            auto_escalate_vm=bool(exe_sec.get("auto_escalate_vm", True)),
            vm_profile=vm_prof,
        )
    except Exception:
        return ExeRuntimeConfig()


def compute_theme_hash(config_path: Path | None = None) -> str:
    """Compute a deterministic hash matching bin/hybrid-run's fast-path check."""
    candidates = (
        [config_path]
        if config_path is not None
        else [
            Path.home() / ".config" / "ai-native-shell" / "config.json",
            Path.home() / ".config" / "sidr" / "config.json",
        ]
    )
    h = hashlib.sha256()
    found = False
    for p in candidates:
        if p.is_file():
            try:
                h.update(p.read_bytes())
                found = True
            except OSError:
                pass
    return h.hexdigest()[:16] if found else "none"


def compute_exe_mtime(exe_path: Path) -> str:
    """Return a microsecond-rounded mtime matching GNU `stat -L -c '%.9Y'`."""
    try:
        ns = exe_path.stat().st_mtime_ns
        rounded_ns = ((ns + 500) // 1_000) * 1_000
        return f"{rounded_ns // 1_000_000_000}.{rounded_ns % 1_000_000_000:09d}"
    except OSError:
        return "0"


def detect_theme_mode(config_path: Path | None = None) -> str:
    """Detect Sidr dark/light theme mode via config files and gsettings."""
    cfg_candidates = (
        [config_path]
        if config_path is not None
        else [
            Path.home() / ".config" / "ai-native-shell" / "config.json",
            Path.home() / ".config" / "sidr" / "config.json",
        ]
    )
    for cfg in cfg_candidates:
        if cfg.is_file():
            try:
                raw = json.loads(cfg.read_text(encoding="utf-8"))
                theme_sec = raw.get("theme") if isinstance(raw, dict) else None
                if isinstance(theme_sec, dict):
                    for key in ("mode", "color_scheme", "colorScheme", "preset", "name"):
                        val = str(theme_sec.get(key) or "").strip().lower()
                        if "light" in val:
                            return "light"
                        if "dark" in val and key in ("mode", "color_scheme", "colorScheme"):
                            return "dark"
            except Exception:
                pass

    if shutil.which("gsettings"):
        with contextlib.suppress(Exception):
            res = subprocess.run(
                ["gsettings", "get", "org.gnome.desktop.interface", "color-scheme"],
                capture_output=True,
                text=True,
                timeout=1.5,
                check=False,
            )
            if "prefer-light" in (res.stdout or "").lower():
                return "light"
    return "dark"


def detect_display_dpi(
    *, scale_override: float | None = None, monitors_json: str | None = None
) -> int:
    """Compute Wine LogPixels DPI from Hyprland monitor scale or env vars."""
    scale = scale_override
    if scale is None and monitors_json is not None:
        with contextlib.suppress(Exception):
            data = json.loads(monitors_json)
            if isinstance(data, list) and data:
                focused = next(
                    (m for m in data if isinstance(m, dict) and m.get("focused")), data[0]
                )
                if isinstance(focused, dict) and focused.get("scale"):
                    scale = float(focused["scale"])

    if scale is None and os.environ.get("HYPRLAND_INSTANCE_SIGNATURE") and shutil.which("hyprctl"):
        with contextlib.suppress(Exception):
            res = subprocess.run(
                ["hyprctl", "-j", "monitors"],
                capture_output=True,
                text=True,
                timeout=1.5,
                check=False,
            )
            if res.returncode == 0 and res.stdout.strip():
                return detect_display_dpi(monitors_json=res.stdout)

    if scale is None:
        for env_key in ("QT_SCALE_FACTOR", "GDK_SCALE"):
            raw_val = os.environ.get(env_key, "").strip()
            if raw_val:
                with contextlib.suppress(ValueError):
                    scale = float(raw_val)
                    break

    eff_scale = max(1.0, min(3.0, float(scale or 1.0)))
    return max(96, min(288, int(round(96.0 * eff_scale))))


def _upsert_wine_reg_sections(reg_path: Path, sections: dict[str, dict[str, str]]) -> None:
    """Insert or update Wine .reg sections cleanly without creating duplicate headers."""
    lines: list[str]
    if reg_path.is_file():
        lines = reg_path.read_text(encoding="utf-8", errors="ignore").splitlines()
        with contextlib.suppress(OSError):
            os.chmod(reg_path, 0o644)
    else:
        reg_path.parent.mkdir(parents=True, exist_ok=True)
        lines = ["WINE REGISTRY Version 2", ";; All keys relative to \\\\User\\\\S-1-5-21", ""]

    norm_map = {sec.lower(): (sec, dict(vals)) for sec, vals in sections.items()}
    seen_sections: set[str] = set()
    out: list[str] = []
    cur_norm: str | None = None
    cur_written: set[str] = set()

    def flush_missing() -> None:
        if cur_norm is None or cur_norm not in norm_map:
            return
        _, kv_map = norm_map[cur_norm]
        for k, v in kv_map.items():
            if k.lower() not in cur_written:
                out.append(f'"{k}"={v}')

    for line in lines:
        stripped = line.strip()
        if stripped.startswith("[") and "]" in stripped:
            flush_missing()
            cur_written = set()
            header_body = stripped[1 : stripped.index("]")]
            cur_norm = header_body.lower()
            if cur_norm in norm_map:
                seen_sections.add(cur_norm)
            out.append(line)
            continue

        if cur_norm in norm_map and stripped.startswith('"') and "=" in stripped:
            eq_idx = stripped.index("=")
            if stripped[:eq_idx].endswith('"'):
                key_name = stripped[1 : eq_idx - 1]
                kv_map = norm_map[cur_norm][1]
                matched_key = next((k for k in kv_map if k.lower() == key_name.lower()), None)
                if matched_key is not None:
                    cur_written.add(matched_key.lower())
                    out.append(f'"{matched_key}"={kv_map[matched_key]}')
                    continue
        out.append(line)

    flush_missing()

    for norm_sec, (orig_sec, kv_map) in norm_map.items():
        if norm_sec not in seen_sections:
            if out and out[-1] != "":
                out.append("")
            out.append(f"[{orig_sec}]")
            for k, v in kv_map.items():
                out.append(f'"{k}"={v}')

    reg_path.write_text("\n".join(out) + "\n", encoding="utf-8")


def _wine_registry_has_graphics_override(reg_path: Path) -> bool:
    """Return whether the prefix explicitly selects Wine graphics drivers."""
    if not reg_path.is_file():
        return False
    in_drivers = False
    target = "software\\\\wine\\\\drivers"
    for line in reg_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        stripped = line.strip()
        if stripped.startswith("[") and "]" in stripped:
            in_drivers = stripped[1 : stripped.index("]")].lower() == target
        elif in_drivers and stripped.lower().startswith('"graphics"='):
            return True
    return False


def _wayland_display_socket(env: dict[str, str]) -> bool:
    """Check that the current Wayland display socket exists before preferring it."""
    display = env.get("WAYLAND_DISPLAY", "").strip()
    if not display:
        return False
    path = Path(display)
    if not path.is_absolute():
        runtime_dir = env.get("XDG_RUNTIME_DIR", "").strip()
        if not runtime_dir:
            return False
        path = Path(runtime_dir) / path
    return path.exists()


@functools.lru_cache(maxsize=8)
def _wine_version_supports_layered_wayland(wine_bin: str) -> bool:
    """Wine 11.11 added layered-window support to winewayland.drv."""
    try:
        result = subprocess.run(
            [wine_bin, "--version"],
            capture_output=True,
            text=True,
            timeout=3.0,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    version = re.search(r"wine-(\d+)\.(\d+)", result.stdout + result.stderr, re.I)
    if not version:
        return False
    return (int(version.group(1)), int(version.group(2))) >= (11, 11)


def _wine_wayland_driver_available(arch: str) -> bool:
    """Check the Wine install has layered Wayland drivers for the prefix's bitness."""
    lib_roots = (
        Path("/usr/lib/wine"),
        Path("/usr/lib64/wine"),
        Path("/usr/lib32/wine"),
        Path("/usr/lib/x86_64-linux-gnu/wine"),
        Path("/usr/lib/i386-linux-gnu/wine"),
        Path("/usr/local/lib/wine"),
    )
    needed = ("i386-windows",) if arch == "win32" else (
        "x86_64-windows", "i386-windows"
    )
    return all(
        any((root / subdir / "winewayland.drv").is_file() for root in lib_roots)
        for subdir in needed
    )


def _ensure_wayland_graphics_preferred(
    prefix_dir: Path,
    *,
    env: dict[str, str] | None = None,
    wine_bin: str | None = None,
) -> bool:
    """Prefer Wine's native Wayland driver for layered surfaces when it is supported.

    Existing per-prefix Graphics selections and an explicit SIDR_WINE_GRAPHICS_DRIVER=x11
    override are respected. The driver list keeps X11 as Wine's fallback.
    """
    process_env = os.environ if env is None else env
    driver_override = process_env.get("SIDR_WINE_GRAPHICS_DRIVER", "").strip().lower()
    target = prefix_dir / "user.reg"
    if driver_override == "x11":
        _upsert_wine_reg_sections(
            target,
            {"Software\\\\Wine\\\\Drivers": {"Graphics": '"x11"'}},
        )
        return True
    if not _wayland_display_socket(dict(process_env)):
        return False
    if _wine_registry_has_graphics_override(target):
        return False
    arch = "win32" if prefix_dir.name.endswith("32") else "win64"
    meta_path = prefix_dir / META_FILENAME
    if meta_path.is_file():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            if meta.get("arch") == "win32":
                arch = "win32"
        except (OSError, ValueError):
            pass
    wine = wine_bin or find_wine_bin()
    if not wine or not _wine_version_supports_layered_wayland(wine):
        return False
    if not _wine_wayland_driver_available(arch):
        return False
    _upsert_wine_reg_sections(
        target,
        {"Software\\\\Wine\\\\Drivers": {"Graphics": '"wayland,x11"'}},
    )
    return True


def _is_sensitive_dot_path(candidate: Path, home_dir: Path | None = None) -> bool:
    """Return True if path targets sensitive Linux dotfiles (e.g. ~/.ssh, ~/.gnupg)."""
    home = (home_dir or Path.home()).resolve()
    resolved = candidate.resolve(strict=False)
    for part in resolved.parts:
        if part in SENSITIVE_DOT_DIRS:
            return True
    with contextlib.suppress(ValueError):
        rel_parts = resolved.relative_to(home).parts
        if rel_parts and any(p.startswith(".") for p in rel_parts):
            return True
    return False


def find_wine_bin() -> str | None:
    for name in ("wine64", "wine"):
        found = shutil.which(name)
        if found:
            return found
    return None


def find_wineserver_bin() -> str | None:
    return shutil.which("wineserver")


def detect_vulkan() -> dict[str, Any]:
    icd_dirs = (
        Path("/usr/share/vulkan/icd.d"),
        Path("/etc/vulkan/icd.d"),
        Path.home() / ".local/share/vulkan/icd.d",
    )
    icds: list[str] = []
    for d in icd_dirs:
        if d.is_dir():
            for p in sorted(d.glob("*.json")):
                if "lvp" not in p.name.lower() and "swiftshader" not in p.name.lower():
                    icds.append(p.name)

    has_vulkaninfo = shutil.which("vulkaninfo") is not None
    available = len(icds) > 0
    if has_vulkaninfo and not available:
        try:
            res = subprocess.run(
                ["vulkaninfo", "--summary"],
                capture_output=True,
                text=True,
                timeout=2.0,
                check=False,
            )
            if res.returncode == 0 and "GPU" in res.stdout:
                available = True
        except Exception:
            pass
    return {"available": available, "icds": icds, "vulkaninfo": has_vulkaninfo}


def _detect_d3d_layer_dirs(candidates: list[Path], probe_files: tuple[str, ...]) -> dict[str, Any]:
    x64_dir = ""
    x32_dir = ""
    for root in candidates:
        if not root.is_dir():
            continue
        for sub64 in ("x64", "lib64", "64"):
            p64 = root / sub64
            if any((p64 / fn).is_file() for fn in probe_files):
                x64_dir = str(p64)
                break
        for sub32 in ("x32", "lib32", "32", "x86"):
            p32 = root / sub32
            if any((p32 / fn).is_file() for fn in probe_files):
                x32_dir = str(p32)
                break
        if x64_dir or x32_dir:
            break
    return {"available": bool(x64_dir or x32_dir), "x64": x64_dir, "x32": x32_dir}


def detect_dxvk_dirs() -> dict[str, str]:
    candidates = [
        Path.home() / ".local/share/sidr/dxvk",
        Path("/usr/share/dxvk"),
        Path("/usr/lib/dxvk"),
        Path("/usr/share/wine/dxvk"),
    ]
    return _detect_d3d_layer_dirs(candidates, ("d3d11.dll", "dxgi.dll"))


def detect_vkd3d_dirs() -> dict[str, str]:
    candidates = [
        Path.home() / ".local/share/sidr/vkd3d",
        Path("/usr/share/vkd3d-proton"),
        Path("/usr/lib/vkd3d-proton"),
        Path("/usr/share/wine/vkd3d-proton"),
    ]
    return _detect_d3d_layer_dirs(candidates, ("d3d12.dll", "d3d12core.dll"))


def detect_mono_dirs() -> dict[str, Any]:
    found = [str(d) for d in SYSTEM_MONO_DIRS if d.is_dir() and any(d.iterdir())]
    return {"available": bool(found), "dirs": found}


def is_binfmt_registered() -> bool:
    p = Path("/proc/sys/fs/binfmt_misc/sidr-exe")
    if not p.is_file():
        return False
    try:
        return "enabled" in p.read_text(encoding="utf-8", errors="ignore").lower()
    except OSError:
        return False


def slugify_app_id(exe_path: Path) -> str:
    stem = exe_path.stem.lower()
    slug = re.sub(r"[^a-z0-9_-]+", "-", stem).strip("-") or "windows-app"
    digest = hashlib.sha256(str(exe_path).encode("utf-8")).hexdigest()[:6]
    return f"{slug[:32]}-{digest}"


_SKIP_INSTALLER_EXE_RE = re.compile(
    r"(^unins|uninstall|vc_redist|vcredist|dxsetup|ndp\d|dotnetfx|crashpad|"
    r"crashreporter|autoupdate|notification_helper|installer_helper|gx_splash|"
    r"elevation_service|chrmstp|squirrel|update|setup)",
    re.IGNORECASE,
)


def _snapshot_drive_c_exes(prefix_dir: Path) -> set[Path]:
    drive_c = prefix_dir / "drive_c"
    if not drive_c.is_dir():
        return set()
    found: set[Path] = set()
    skip_dirs = {
        "windows",
        "installer",
        "temp",
        "tmp",
        "$recycle.bin",
        "dosdevices",
        "logs",
        "cache",
    }
    for dirpath, dirnames, filenames in os.walk(drive_c, followlinks=False):
        dp = Path(dirpath)
        rel = dp.relative_to(drive_c)
        rel_l = str(rel).lower()
        dirnames[:] = [
            d
            for d in dirnames
            if d.lower() not in skip_dirs and not (dp / d).is_symlink()
        ]
        if rel_l.startswith("windows"):
            continue
        for fn in filenames:
            if fn.lower().endswith(".exe") and not _SKIP_INSTALLER_EXE_RE.search(fn):
                fp = dp / fn
                if not fp.is_symlink():
                    found.add(fp)
    return found


def _pick_primary_installed_exe(new_exes: list[Path], installer_stem: str) -> Path | None:
    if not new_exes:
        return None
    clean_stem = re.sub(r"(setup|install|installer|x64|x86|\d+)", "", installer_stem.lower())
    clean_words = [w for w in re.split(r"[^a-z0-9]+", clean_stem) if len(w) >= 3]
    compat_re = re.compile(r"(32bit|[-_]win7\b|compat|legacy)", re.I)

    def score(p: Path) -> tuple[int, int, int, int]:
        p_low = str(p).lower()
        name_low = p.stem.lower()
        not_compat = 0 if compat_re.search(name_low) else 1
        in_prog = (
            1
            if any(
                seg in p_low
                for seg in (
                    "program files",
                    "appdata/local/programs",
                    "appdata/roaming",
                    "appdata/local",
                )
            )
            else 0
        )
        name_match = 1 if any(w in name_low for w in clean_words) else 0
        try:
            sz = p.stat().st_size
        except OSError:
            sz = 0
        return (not_compat, in_prog, name_match, sz)

    return max(new_exes, key=score)


def _hybrid_run_exec() -> str:
    local_bin = Path.home() / ".local" / "bin" / "hybrid-run"
    if local_bin.is_file():
        return str(local_bin)
    repo_bin = Path(__file__).resolve().parents[2] / "bin" / "hybrid-run"
    if repo_bin.is_file():
        return str(repo_bin)
    return "hybrid-run"


def _extract_ico_bytes_from_pe(exe_path: Path) -> bytes | None:
    """Extract the first RT_GROUP_ICON + RT_ICON frames from a PE binary as .ico bytes."""
    try:
        data = exe_path.read_bytes()
    except OSError:
        return None
    if len(data) < 0x40 or data[:2] != b"MZ":
        return None
    e_lfanew = struct.unpack_from("<I", data, 0x3C)[0]
    if e_lfanew + 24 > len(data) or data[e_lfanew : e_lfanew + 4] != b"PE\x00\x00":
        return None
    num_sections = struct.unpack_from("<H", data, e_lfanew + 6)[0]
    opt_size = struct.unpack_from("<H", data, e_lfanew + 20)[0]
    opt_off = e_lfanew + 24
    if opt_off + opt_size > len(data) or opt_size < 128:
        return None
    magic = struct.unpack_from("<H", data, opt_off)[0]
    if magic == 0x10B:
        dd_off = opt_off + 96
    elif magic == 0x20B:
        dd_off = opt_off + 112
    else:
        return None
    if dd_off + 24 > len(data):
        return None
    rsrc_rva, rsrc_sz = struct.unpack_from("<II", data, dd_off + 16)
    if rsrc_rva == 0 or rsrc_sz == 0:
        return None

    sections: list[tuple[int, int, int, int]] = []
    sec_off = opt_off + opt_size
    for i in range(num_sections):
        off = sec_off + i * 40
        if off + 40 > len(data):
            break
        vsize, vaddr, rsize, rptr = struct.unpack_from("<IIII", data, off + 8)
        sections.append((vaddr, max(vsize, rsize), rsize, rptr))

    def rva_to_off(rva: int) -> int | None:
        for vaddr, span, rsize, rptr in sections:
            if vaddr <= rva < vaddr + span:
                rel = rva - vaddr
                if rel < rsize and rptr + rel < len(data):
                    return rptr + rel
        return None

    rsrc_base = rva_to_off(rsrc_rva)
    if rsrc_base is None:
        return None

    def read_dir(dir_off: int) -> list[tuple[int, int, bool]]:
        if dir_off + 16 > len(data):
            return []
        named_cnt, id_cnt = struct.unpack_from("<HH", data, dir_off + 12)
        total_cnt = min(named_cnt + id_cnt, 512)
        entries: list[tuple[int, int, bool]] = []
        base_e = dir_off + 16
        for idx in range(total_cnt):
            e_off = base_e + idx * 8
            if e_off + 8 > len(data):
                break
            name_or_id, child_off = struct.unpack_from("<II", data, e_off)
            is_dir = bool(child_off & 0x80000000)
            entries.append((name_or_id, child_off & 0x7FFFFFFF, is_dir))
        return entries

    def read_leaf_bytes(leaf_off: int) -> bytes | None:
        if leaf_off + 16 > len(data):
            return None
        d_rva, d_sz, _, _ = struct.unpack_from("<IIII", data, leaf_off)
        f_off = rva_to_off(d_rva)
        if f_off is None or d_sz == 0 or f_off + d_sz > len(data):
            return None
        return data[f_off : f_off + d_sz]

    icon_blobs: dict[int, bytes] = {}
    group_blob: bytes | None = None

    for type_id, type_off, is_dir in read_dir(rsrc_base):
        if not is_dir:
            continue
        if type_id == 3:  # RT_ICON
            for icon_id, name_off, n_is_dir in read_dir(rsrc_base + type_off):
                if not n_is_dir or (icon_id & 0x80000000):
                    continue
                for _, lang_off, l_is_dir in read_dir(rsrc_base + name_off):
                    if not l_is_dir:
                        blob = read_leaf_bytes(rsrc_base + lang_off)
                        if blob:
                            icon_blobs[icon_id] = blob
                            break
        elif type_id == 14 and group_blob is None:  # RT_GROUP_ICON
            for _, name_off, n_is_dir in read_dir(rsrc_base + type_off):
                if not n_is_dir:
                    continue
                for _, lang_off, l_is_dir in read_dir(rsrc_base + name_off):
                    if not l_is_dir:
                        blob = read_leaf_bytes(rsrc_base + lang_off)
                        if blob and len(blob) >= 6:
                            group_blob = blob
                            break
                if group_blob:
                    break

    if not group_blob or not icon_blobs:
        return None
    _, g_type, count = struct.unpack_from("<HHH", group_blob, 0)
    if g_type != 1 or count == 0:
        return None

    frames: list[tuple[bytes, bytes]] = []
    for idx in range(count):
        e_off = 6 + idx * 14
        if e_off + 14 > len(group_blob):
            break
        w, h, cc, res, planes, bpp, bytes_res, icon_id = struct.unpack_from(
            "<BBBBHHIH", group_blob, e_off
        )
        raw_icon = icon_blobs.get(icon_id)
        if not raw_icon:
            continue
        entry_hdr = struct.pack(
            "<BBBBHHII", w, h, cc, res, planes, bpp, len(raw_icon), 0
        )
        frames.append((entry_hdr, raw_icon))
        _ = bytes_res

    if not frames:
        return None
    header = struct.pack("<HHH", 0, 1, len(frames))
    offset = 6 + 16 * len(frames)
    dir_chunks: list[bytes] = []
    img_chunks: list[bytes] = []
    for hdr, img in frames:
        dir_chunks.append(hdr[:12] + struct.pack("<I", offset))
        img_chunks.append(img)
        offset += len(img)
    return header + b"".join(dir_chunks) + b"".join(img_chunks)


def extract_exe_icon(
    exe_path: Path,
    *,
    icons_dir: Path | None = None,
    slug: str | None = None,
) -> Path | None:
    """Extract highest-resolution app icon from a Windows PE .exe into a cached PNG/ICO."""
    if not exe_path.is_file():
        return None
    target_dir = icons_dir or (Path.home() / ".local" / "share" / "sidr" / "icons")
    digest = hashlib.sha1(str(exe_path).encode("utf-8")).hexdigest()[:8]
    safe_slug = re.sub(r"[^a-z0-9_-]+", "-", (slug or exe_path.stem).lower()).strip("-") or "app"
    out_png = target_dir / f"{safe_slug}-{digest}.png"
    out_ico = target_dir / f"{safe_slug}-{digest}.ico"
    try:
        exe_mtime = exe_path.stat().st_mtime
    except OSError:
        exe_mtime = 0.0
    for cached in (out_png, out_ico):
        if cached.is_file() and cached.stat().st_size > 0 and cached.stat().st_mtime >= exe_mtime:
            return cached

    ico_bytes = _extract_ico_bytes_from_pe(exe_path)
    if not ico_bytes:
        return None
    target_dir.mkdir(parents=True, exist_ok=True)

    # Fast path: extract embedded 256px/PNG frame if present inside the ICO payload
    count = struct.unpack_from("<HHH", ico_bytes, 0)[2]
    best_png: bytes | None = None
    best_area = -1
    for i in range(count):
        w, h, _, _, _, _, size, off = struct.unpack_from("<BBBBHHII", ico_bytes, 6 + i * 16)
        payload = ico_bytes[off : off + size]
        if payload.startswith(b"\x89PNG\r\n\x1a\n"):
            area = (w or 256) * (h or 256)
            if area > best_area:
                best_area = area
                best_png = payload
    if best_png is not None:
        out_png.write_bytes(best_png)
        return out_png

    magick_bin = shutil.which("magick")
    if magick_bin:
        with contextlib.suppress(Exception):
            out_ico.write_bytes(ico_bytes)
            res = subprocess.run(
                [magick_bin, f"{out_ico}[0]", "-thumbnail", "64x64", str(out_png)],
                capture_output=True,
                timeout=3.0,
                check=False,
            )
            if res.returncode == 0 and out_png.is_file() and out_png.stat().st_size > 0:
                out_ico.unlink(missing_ok=True)
                return out_png

    out_ico.write_bytes(ico_bytes)
    return out_ico


def generate_desktop_entry(
    app_name: str,
    app_slug: str,
    installed_exe: Path,
    prefix_id: str,
    *,
    applications_dir: Path | None = None,
    icons_dir: Path | None = None,
) -> Path:
    """Create a Spotlight-indexed .desktop launcher with extracted icon for a Windows app."""
    apps_dir = applications_dir or (Path.home() / ".local" / "share" / "applications")
    apps_dir.mkdir(parents=True, exist_ok=True)
    safe_slug = re.sub(r"[^a-z0-9_-]+", "-", app_slug.lower()).strip("-") or "app"
    desktop_path = apps_dir / f"sidr-win-{safe_slug}.desktop"

    parent_name = installed_exe.parent.name
    generic_parents = {
        "program files",
        "program files (x86)",
        "bin",
        "app",
        "x64",
        "x86",
        "dist",
        "appdata",
        "roaming",
        "local",
        "programs",
    }
    friendly_name = app_name
    extra_keywords: list[str] = [app_name, installed_exe.stem, "Windows", "EXE", "Wine"]
    if (
        parent_name
        and not parent_name.startswith(".")
        and parent_name.lower() not in generic_parents
    ):
        parent_alnum = re.sub(r"[^a-z0-9]+", "", parent_name.lower())
        extra_keywords.extend([parent_name, parent_alnum])
        if parent_alnum and parent_alnum not in re.sub(r"[^a-z0-9]+", "", app_name.lower()):
            friendly_name = f"{parent_name} ({app_name})" if len(app_name) <= 6 else parent_name

    icon_path = extract_exe_icon(installed_exe, icons_dir=icons_dir, slug=safe_slug)
    icon_val = str(icon_path) if icon_path is not None else "application-x-executable"

    hrun = _hybrid_run_exec()
    exec_line = (
        f"{shlex.quote(hrun)} --prefix {shlex.quote(prefix_id)} "
        f"{shlex.quote(str(installed_exe))}"
    )
    kw_str = ";".join(dict.fromkeys(k for k in extra_keywords if k)) + ";"
    content = (
        "[Desktop Entry]\n"
        "Type=Application\n"
        f"Name={friendly_name}\n"
        f"Exec={exec_line}\n"
        f"Icon={icon_val}\n"
        "Terminal=false\n"
        "Categories=Utility;\n"
        f"Keywords={kw_str}\n"
        f"Comment=Windows application ({parent_name}) managed by Sidr (0 MB idle RAM)\n"
    )
    desktop_path.write_text(content, encoding="utf-8")
    if shutil.which("update-desktop-database"):
        with contextlib.suppress(Exception):
            subprocess.run(
                ["update-desktop-database", str(apps_dir)],
                capture_output=True,
                timeout=3.0,
                check=False,
            )
    return desktop_path


def _make_tree_writable(root: Path) -> None:
    if not root.exists():
        return
    try:
        st = root.lstat()
        if st.st_mode and not stat.S_ISLNK(st.st_mode) and root.is_dir():
            os.chmod(root, st.st_mode | stat.S_IRUSR | stat.S_IWUSR | stat.S_IXUSR)
    except OSError:
        pass
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        dp = Path(dirpath)
        try:
            st = dp.lstat()
            if not stat.S_ISLNK(st.st_mode):
                os.chmod(dp, st.st_mode | stat.S_IRUSR | stat.S_IWUSR | stat.S_IXUSR)
        except OSError:
            pass
        for fn in filenames:
            fp = dp / fn
            try:
                st = fp.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(fp, st.st_mode | stat.S_IRUSR | stat.S_IWUSR)
            except OSError:
                pass
        for dn in dirnames:
            sub = dp / dn
            try:
                st = sub.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(sub, st.st_mode | stat.S_IRUSR | stat.S_IWUSR | stat.S_IXUSR)
            except OSError:
                pass


def _make_tree_readonly(root: Path) -> None:
    if not root.exists():
        return
    for dirpath, _dirnames, filenames in os.walk(root, topdown=False, followlinks=False):
        for fn in filenames:
            fp = Path(dirpath) / fn
            try:
                st = fp.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(fp, st.st_mode & ~(stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH))
            except OSError:
                pass
        dp = Path(dirpath)
        try:
            st = dp.lstat()
            if not stat.S_ISLNK(st.st_mode):
                os.chmod(dp, st.st_mode & ~(stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH))
        except OSError:
            pass


def _collect_reflink_sigs(root: Path) -> set[tuple[str, int, int]]:
    """Collect (rel_path, size, mtime_ns) signatures of unmodified base-prefix files."""
    sigs: set[tuple[str, int, int]] = set()
    if not root.is_dir():
        return sigs
    for dirpath, _dirnames, filenames in os.walk(root, followlinks=False):
        for fn in filenames:
            fp = Path(dirpath) / fn
            try:
                st = fp.lstat()
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode):
                continue
            try:
                rel = os.path.relpath(fp, root)
            except ValueError:
                continue
            sigs.add((rel, int(st.st_size), int(getattr(st, "st_mtime_ns", 0))))
    return sigs


def compute_dedup_tree_bytes(
    roots: list[Path],
    *,
    exclude_inodes: set[tuple[int, int]] | None = None,
    exclude_reflink_sigs: set[tuple[str, int, int]] | None = None,
    reflink_base: Path | None = None,
) -> tuple[int, set[tuple[int, int]]]:
    """Return deduplicated allocated bytes (counting hardlinks and CoW reflinks once)."""
    seen: set[tuple[int, int]] = set(exclude_inodes) if exclude_inodes else set()
    sigs = exclude_reflink_sigs
    total = 0
    for root in roots:
        if not root.exists():
            continue
        rel_anchor = reflink_base or root
        for dirpath, _dirnames, filenames in os.walk(root, followlinks=False):
            for fn in filenames:
                fp = Path(dirpath) / fn
                try:
                    st = fp.lstat()
                except OSError:
                    continue
                if stat.S_ISLNK(st.st_mode):
                    continue
                key = (st.st_dev, st.st_ino)
                if key in seen:
                    continue
                seen.add(key)
                if sigs is not None:
                    with contextlib.suppress(ValueError):
                        sig = (
                            os.path.relpath(fp, root if rel_anchor == reflink_base else rel_anchor),
                            int(st.st_size),
                            int(getattr(st, "st_mtime_ns", 0)),
                        )
                        if sig in sigs:
                            continue
                blocks_bytes = getattr(st, "st_blocks", 0) * 512
                total += blocks_bytes if blocks_bytes > 0 else st.st_size
    return total, seen


class WinePrefixManager:
    """Manages 1 read-only base Wine prefix and per-app CoW prefixes under <= 1024 MB."""

    def __init__(
        self,
        data_dir: Path | None = None,
        *,
        disk_cap_mb: int | None = None,
        config_path: Path | None = None,
    ) -> None:
        env_data = os.environ.get("SIDR_EXE_DATA_DIR", "").strip()
        resolved_data = (
            data_dir
            if data_dir is not None
            else (Path(env_data) if env_data else (Path.home() / ".local" / "share" / "sidr"))
        )
        self.data_dir = resolved_data.expanduser()
        self.base_dir = self.data_dir / "wine-base"
        self.base_dir_32 = self.data_dir / "wine-base-32"
        self.prefixes_dir = self.data_dir / "prefixes"
        self.config_path = config_path
        self.config = load_exe_runtime_config(config_path)
        cap = disk_cap_mb if disk_cap_mb is not None else self.config.disk_cap_mb
        self.disk_cap_bytes = max(128, min(MAX_DISK_CAP_MB, cap)) * 1024 * 1024
        self.vm_manager = WinVmManager(self.data_dir, config_path=config_path)

    def _base_env(
        self,
        prefix_dir: Path,
        *,
        dxvk: bool = False,
        vkd3d: bool = False,
        wine_arch: str = "win64",
        extra_overrides: str = "",
        extra_env: dict[str, str] | None = None,
    ) -> dict[str, str]:
        env = os.environ.copy()
        env["WINEPREFIX"] = str(prefix_dir)
        env["WINEDLLOVERRIDES"] = _effective_dll_overrides(
            dxvk=dxvk,
            vkd3d=vkd3d,
            extra_overrides=extra_overrides,
        )
        env.setdefault("WINEDEBUG", "-all")
        env["WINEARCH"] = wine_arch if wine_arch in ("win32", "win64") else "win64"
        if not dxvk:
            existing_jto = env.get("JAVA_TOOL_OPTIONS", "").strip()
            add_opts = [
                opt for opt in WINED3D_JAVA_TOOL_OPTIONS.split()
                if opt.split("=", 1)[0] not in existing_jto
            ]
            if add_opts:
                suffix = " ".join(add_opts)
                env["JAVA_TOOL_OPTIONS"] = f"{existing_jto} {suffix}" if existing_jto else suffix
        if extra_env:
            env.update(extra_env)
        return env

    def _kill_wineserver(self, prefix_dir: Path) -> None:
        wserver = find_wineserver_bin()
        if not wserver or not prefix_dir.exists():
            return
        env = self._base_env(prefix_dir)
        with contextlib.suppress(Exception):
            subprocess.run(
                [wserver, "-k"],
                env=env,
                capture_output=True,
                timeout=3.0,
                check=False,
            )

    def _linger_wineserver(self, prefix_dir: Path, seconds: int = 15) -> None:
        wserver = find_wineserver_bin()
        if not wserver or not prefix_dir.exists():
            return
        env = self._base_env(prefix_dir)
        with contextlib.suppress(Exception):
            subprocess.run(
                [wserver, f"-p{max(1, seconds)}"],
                env=env,
                capture_output=True,
                timeout=2.0,
                check=False,
            )

    def _wait_wineserver(self, prefix_dir: Path) -> bool:
        """Wait for Wine processes in prefix_dir; return False if still running after timeout."""
        wserver = find_wineserver_bin()
        if not wserver or not prefix_dir.exists():
            return True
        env = self._base_env(prefix_dir)
        try:
            subprocess.run(
                [wserver, "-w"],
                env=env,
                capture_output=True,
                timeout=8.0,
                check=False,
            )
            return True
        except subprocess.TimeoutExpired:
            return False
        except Exception:
            return True

    @staticmethod
    def isolate_prefix_home(prefix_dir: Path) -> None:
        """Remove Z:\\ drive symlink and isolate user profile folders inside drive_c."""
        z_link = prefix_dir / "dosdevices" / "z:"
        if z_link.is_symlink() or z_link.exists():
            try:
                if z_link.is_dir() and not z_link.is_symlink():
                    shutil.rmtree(z_link)
                else:
                    z_link.unlink()
            except OSError:
                pass

        users_dir = prefix_dir / "drive_c" / "users"
        if not users_dir.is_dir():
            return
        try:
            for user_entry in users_dir.iterdir():
                if not user_entry.is_dir() or user_entry.is_symlink():
                    continue
                for folder in USER_ISOLATE_DIRS:
                    target = user_entry / folder
                    if target.is_symlink():
                        target.unlink(missing_ok=True)
                        target.mkdir(parents=True, exist_ok=True)
        except OSError:
            pass

    @staticmethod
    def strip_prefix_bloat(prefix_dir: Path) -> None:
        for rel in STRIP_SUBDIRS:
            target = prefix_dir / rel
            if target.is_dir() and not target.is_symlink():
                for child in target.iterdir():
                    try:
                        if child.is_dir() and not child.is_symlink():
                            shutil.rmtree(child, ignore_errors=True)
                        else:
                            child.unlink(missing_ok=True)
                    except OSError:
                        pass

    @staticmethod
    def provision_fonts(
        prefix_dir: Path,
        *,
        font_search_dirs: tuple[Path, ...] | None = None,
    ) -> None:
        """Symlink Wine & Linux system fonts into drive_c/windows/Fonts (0 MB overhead)."""
        fonts_dir = prefix_dir / "drive_c" / "windows" / "Fonts"
        marker = fonts_dir / ".sidr-fonts"
        font_version = "6"
        if marker.is_file():
            with contextlib.suppress(OSError):
                if marker.read_text(encoding="utf-8", errors="ignore").strip() == font_version:
                    return

        fonts_dir.mkdir(parents=True, exist_ok=True)
        with contextlib.suppress(OSError):
            os.chmod(fonts_dir, 0o755)

        for stale_ttc in ("inter.ttc", "Inter.ttc"):
            stale_path = fonts_dir / stale_ttc
            if stale_path.is_symlink() or stale_path.is_file():
                with contextlib.suppress(OSError):
                    stale_path.unlink(missing_ok=True)

        def link_font(src: Path, dest_name: str | None = None) -> Path | None:
            if not src.is_file():
                return None
            dst = fonts_dir / (dest_name or src.name)
            if dst.is_symlink():
                with contextlib.suppress(OSError):
                    if dst.resolve() == src.resolve():
                        return dst
                    dst.unlink(missing_ok=True)
            elif dst.exists():
                return dst
            with contextlib.suppress(OSError):
                dst.symlink_to(src)
                return dst
            return None

        wine_fonts = Path("/usr/share/wine/fonts")
        if wine_fonts.is_dir():
            for fp in wine_fonts.iterdir():
                if fp.suffix.lower() in (".ttf", ".ttc", ".otf", ".fon"):
                    link_font(fp)

        search_dirs = font_search_dirs or (
            Path.home() / ".local" / "share" / "sidr" / "corefonts",
            Path("/usr/share/fonts/liberation"),
            Path("/usr/share/fonts/TTF"),
            Path("/usr/share/fonts/noto"),
            Path("/usr/share/fonts/noto-cjk"),
            Path("/usr/share/fonts/truetype/liberation"),
            Path("/usr/share/fonts/truetype/liberation2"),
            Path("/usr/share/fonts/truetype/dejavu"),
            Path("/usr/share/fonts/truetype/noto"),
            Path("/usr/share/fonts/liberation-sans"),
            Path("/usr/share/fonts/liberation-serif"),
            Path("/usr/share/fonts/liberation-mono"),
            Path("/usr/share/fonts/dejavu-sans-fonts"),
            Path("/usr/share/fonts/dejavu-serif-fonts"),
            Path("/usr/share/fonts/google-noto"),
            Path("/usr/share/fonts/google-noto-vf"),
            Path("/usr/share/fonts/google-noto-cjk"),
        )
        available_fonts: dict[str, Path] = {}
        for sdir in search_dirs:
            if sdir.is_dir():
                with contextlib.suppress(OSError):
                    for fp in sdir.iterdir():
                        if fp.suffix.lower() in (".ttf", ".ttc", ".otf"):
                            if fp.name not in available_fonts:
                                available_fonts[fp.name] = fp
                            low_n = fp.name.lower()
                            if low_n not in available_fonts:
                                available_fonts[low_n] = fp

        def find_font(*filenames: str) -> Path | None:
            for name in filenames:
                if name in available_fonts:
                    return available_fonts[name]
                if name.lower() in available_fonts:
                    return available_fonts[name.lower()]
                p = Path(name)
                if p.is_absolute() and p.is_file():
                    return p
            return None

        font_aliases: list[tuple[str, tuple[str, ...]]] = [
            ("arial.ttf", ("arial.ttf", "LiberationSans-Regular.ttf", "DejaVuSans.ttf")),
            ("arialbd.ttf", ("arialbd.ttf", "LiberationSans-Bold.ttf", "DejaVuSans-Bold.ttf")),
            ("ariali.ttf", ("ariali.ttf", "LiberationSans-Italic.ttf")),
            ("arialbi.ttf", ("arialbi.ttf", "LiberationSans-BoldItalic.ttf")),
            ("ariblk.ttf", ("ariblk.ttf", "LiberationSans-Bold.ttf")),
            ("times.ttf", ("times.ttf", "LiberationSerif-Regular.ttf", "DejaVuSerif.ttf")),
            ("timesbd.ttf", ("timesbd.ttf", "LiberationSerif-Bold.ttf", "DejaVuSerif-Bold.ttf")),
            ("timesi.ttf", ("timesi.ttf", "LiberationSerif-Italic.ttf")),
            ("timesbi.ttf", ("timesbi.ttf", "LiberationSerif-BoldItalic.ttf")),
            ("cour.ttf", ("cour.ttf", "LiberationMono-Regular.ttf", "DejaVuSansMono.ttf")),
            ("courbd.ttf", ("courbd.ttf", "LiberationMono-Bold.ttf", "DejaVuSansMono-Bold.ttf")),
            ("trebuc.ttf", ("trebuc.ttf", "LiberationSans-Regular.ttf")),
            ("trebucbd.ttf", ("trebucbd.ttf", "LiberationSans-Bold.ttf")),
            ("georgia.ttf", ("georgia.ttf", "LiberationSerif-Regular.ttf")),
            ("georgiab.ttf", ("georgiab.ttf", "LiberationSerif-Bold.ttf")),
            (
                "segoeui.ttf",
                (
                    "arial.ttf",
                    "NotoSans-Regular.ttf",
                    "LiberationSans-Regular.ttf",
                    "DejaVuSans.ttf",
                ),
            ),
            (
                "segoeuib.ttf",
                (
                    "arialbd.ttf",
                    "NotoSans-Bold.ttf",
                    "LiberationSans-Bold.ttf",
                    "DejaVuSans-Bold.ttf",
                ),
            ),
            ("seguisym.ttf", ("NotoSansSymbols2-Regular.ttf", "NotoSansSymbols-Regular.ttf")),
            ("segmdl2.ttf", ("NotoSansSymbols2-Regular.ttf", "NotoSansSymbols-Regular.ttf")),
            ("verdana.ttf", ("verdana.ttf", "DejaVuSans.ttf", "NotoSans-Regular.ttf")),
            ("verdanab.ttf", ("verdanab.ttf", "DejaVuSans-Bold.ttf", "NotoSans-Bold.ttf")),
            ("calibri.ttf", ("LiberationSans-Regular.ttf", "NotoSans-Regular.ttf")),
            ("calibrib.ttf", ("LiberationSans-Bold.ttf", "NotoSans-Bold.ttf")),
        ]
        for alias, candidates in font_aliases:
            found = find_font(*candidates)
            if found is not None:
                link_font(found, alias)
                link_font(found)

        crisp_candidates = (
            ("LiberationSans-Regular.ttf", "Liberation Sans"),
            ("NotoSans-Regular.ttf", "Noto Sans"),
            ("DejaVuSans.ttf", "DejaVu Sans"),
        )
        ui_family = "Liberation Sans"
        for fname, family in crisp_candidates:
            if find_font(fname) is not None:
                ui_family = family
                break

        has_real_arial = find_font("arial.ttf") is not None
        has_real_verdana = find_font("verdana.ttf") is not None

        fallback_fonts: list[tuple[str, str]] = [
            ("NotoSans-Regular.ttf", "Noto Sans"),
            ("LiberationSans-Regular.ttf", "Liberation Sans"),
            ("DejaVuSans.ttf", "DejaVu Sans"),
            ("NotoSansDevanagariUI-Regular.ttf", "Noto Sans Devanagari UI"),
            ("NotoSansDevanagari-Regular.ttf", "Noto Sans Devanagari"),
            ("NotoSansSymbols-Regular.ttf", "Noto Sans Symbols"),
            ("NotoSansSymbols2-Regular.ttf", "Noto Sans Symbols 2"),
            ("NotoSansArabic-Regular.ttf", "Noto Sans Arabic"),
            ("NotoKufiArabic-Regular.ttf", "Noto Kufi Arabic"),
            ("NotoSansCJK-Regular.ttc", "Noto Sans CJK SC"),
        ]
        linked_fallbacks: list[str] = []
        for fname, family in fallback_fonts:
            found = find_font(fname)
            if found is not None and link_font(found, fname) is not None:
                linked_fallbacks.append(f"{fname},{family}")

        sys_reg = prefix_dir / "system.reg"
        if sys_reg.is_file():
            with contextlib.suppress(OSError):
                ui_reg_family = "Arial" if has_real_arial else ui_family
                substitutes = {
                    "SidrFontLink": f'"{font_version}"',
                    "Segoe UI": f'"{ui_reg_family}"',
                    "Tahoma": f'"{ui_reg_family}"',
                    "MS Shell Dlg": f'"{ui_reg_family}"',
                    "MS Shell Dlg 2": f'"{ui_reg_family}"',
                    "Microsoft Sans Serif": '"Arial"' if has_real_arial else f'"{ui_family}"',
                    "Arial": '"Arial"' if has_real_arial else f'"{ui_family}"',
                    "Calibri": f'"{ui_family}"',
                    "Verdana": '"Verdana"' if has_real_verdana else f'"{ui_family}"',
                }
                sections: dict[str, dict[str, str]] = {
                    "Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontSubstitutes": (
                        substitutes
                    ),
                    "Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\Fonts": {
                        "Segoe UI (TrueType)": '"segoeui.ttf"',
                        "Segoe UI Bold (TrueType)": '"segoeuib.ttf"',
                        "Arial (TrueType)": '"arial.ttf"',
                        "Arial Bold (TrueType)": '"arialbd.ttf"',
                        "Tahoma (TrueType)": '"arial.ttf"',
                        "Microsoft Sans Serif (TrueType)": '"arial.ttf"',
                        "Liberation Sans (TrueType)": '"LiberationSans-Regular.ttf"',
                        "Noto Sans (TrueType)": '"NotoSans-Regular.ttf"',
                        "Courier New (TrueType)": '"cour.ttf"',
                        "Times New Roman (TrueType)": '"times.ttf"',
                    },
                }
                if linked_fallbacks:
                    sys_link_items = "\\0".join(linked_fallbacks)
                    sys_link_val = f'str(7):"{sys_link_items}\\0"'
                    target_faces = {
                        "Inter": sys_link_val,
                        "Noto Sans": sys_link_val,
                        "Liberation Sans": sys_link_val,
                        "DejaVu Sans": sys_link_val,
                        "Times New Roman": sys_link_val,
                        "Courier New": sys_link_val,
                    }
                    target_faces[ui_family] = sys_link_val
                    sys_link_key = (
                        "Software\\\\Microsoft\\\\Windows NT\\\\"
                        "CurrentVersion\\\\FontLink\\\\SystemLink"
                    )
                    sections[sys_link_key] = target_faces
                _upsert_wine_reg_sections(sys_reg, sections)

        with contextlib.suppress(OSError):
            marker.write_text(f"{font_version}\n", encoding="utf-8")

    @staticmethod
    def sync_theme_and_dpi(
        prefix_dir: Path,
        *,
        theme_mode: str | None = None,
        log_pixels: int | None = None,
        config_path: Path | None = None,
    ) -> tuple[str, int]:
        """Apply Sidr Dark/Light Win32 colors, ClearType smoothing, and HiDPI to user.reg."""
        mode = theme_mode if theme_mode in WIN32_THEME_PALETTES else detect_theme_mode(config_path)
        dpi = int(log_pixels if log_pixels is not None else detect_display_dpi())
        dpi = max(96, min(288, dpi))
        palette = WIN32_THEME_PALETTES[mode]

        user_reg = prefix_dir / "user.reg"
        dpi_dword = f"dword:{dpi:08x}"
        sections: dict[str, dict[str, str]] = {
            "Control Panel\\\\Colors": {k: f'"{v}"' for k, v in palette.items()},
            "Control Panel\\\\Desktop": {
                "FontSmoothing": '"2"',
                "FontSmoothingType": "dword:00000002",
                "FontSmoothingGamma": "dword:00000578",
                "FontSmoothingOrientation": "dword:00000001",
                "LogPixels": dpi_dword,
            },
            "Software\\\\Wine\\\\Fonts": {
                "LogPixels": dpi_dword,
            },
            "Software\\\\Wine": {
                "ShowDotFiles": '"N"',
            },
            "Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\ThemeManager": {
                "ThemeActive": '"0"' if mode == "dark" else '"1"',
                "FlatMenu": "dword:00000001",
            },
            "Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Themes\\\\Personalize": {
                "AppsUseLightTheme": "dword:00000000" if mode == "dark" else "dword:00000001",
                "SystemUsesLightTheme": "dword:00000000" if mode == "dark" else "dword:00000001",
            },
        }
        _upsert_wine_reg_sections(user_reg, sections)
        return mode, dpi

    @staticmethod
    def sync_user_xdg_and_safe_drives(
        prefix_dir: Path,
        *,
        isolate_home: bool = True,
        home_dir: Path | None = None,
    ) -> None:
        """Link XDG user folders & safe L:\\ ($HOME) drive while keeping Z:\\ isolated."""
        home = (home_dir or Path.home()).resolve()
        dosdevices = prefix_dir / "dosdevices"
        dosdevices.mkdir(parents=True, exist_ok=True)

        if isolate_home:
            z_link = dosdevices / "z:"
            if z_link.is_symlink() or z_link.exists():
                with contextlib.suppress(OSError):
                    if z_link.is_dir() and not z_link.is_symlink():
                        shutil.rmtree(z_link)
                    else:
                        z_link.unlink()

        l_drive = dosdevices / "l:"
        need_l_link = True
        if l_drive.is_symlink():
            with contextlib.suppress(OSError):
                if l_drive.resolve() == home:
                    need_l_link = False
        if need_l_link:
            if l_drive.is_symlink() or l_drive.exists():
                with contextlib.suppress(OSError):
                    if l_drive.is_dir() and not l_drive.is_symlink():
                        shutil.rmtree(l_drive)
                    else:
                        l_drive.unlink()
            with contextlib.suppress(OSError):
                l_drive.symlink_to(home)

        users_dir = prefix_dir / "drive_c" / "users"
        users_dir.mkdir(parents=True, exist_ok=True)
        user_dirs = [
            entry
            for entry in users_dir.iterdir()
            if entry.is_dir() and not entry.is_symlink() and entry.name.lower() != "public"
        ]
        if not user_dirs:
            default_user_dir = users_dir / (os.environ.get("USER") or home.name or "user")
            default_user_dir.mkdir(parents=True, exist_ok=True)
            user_dirs = [default_user_dir]

        for user_entry in user_dirs:
            for folder in USER_XDG_DIRS:
                src_xdg = home / folder
                if not src_xdg.is_dir():
                    continue
                target = user_entry / folder
                if target.is_symlink():
                    with contextlib.suppress(OSError):
                        if target.resolve() == src_xdg.resolve():
                            continue
                        target.unlink(missing_ok=True)
                elif target.is_dir():
                    # Only replace empty placeholder directories created by wineboot
                    try:
                        if any(target.iterdir()):
                            continue
                        target.rmdir()
                    except OSError:
                        continue
                elif target.exists():
                    continue
                with contextlib.suppress(OSError):
                    target.symlink_to(src_xdg)

    @staticmethod
    def _translate_single_arg(
        arg: str,
        prefix_dir: Path,
        exe_dir: Path,
        *,
        home_dir: Path | None = None,
        env: dict[str, str] | None = None,
    ) -> str:
        """Translate Linux file path arg via winepath -w (blocking sensitive dotfiles)."""
        if not arg:
            return arg
        low = arg.lower()
        if low.startswith("file://"):
            from urllib.parse import unquote, urlparse

            parsed_path = unquote(urlparse(arg).path)
            if parsed_path:
                arg = parsed_path
                low = arg.lower()
        if low.startswith(("http://", "https://", "steam://")):
            return arg
        if len(arg) >= 2 and arg[1] == ":" and arg[0].isalpha():
            return arg
        if arg.startswith("-") or (
            arg.startswith("/") and arg.count("/") == 1 and not Path(arg).exists()
        ):
            return arg

        home = (home_dir or Path.home()).resolve()
        expanded = Path(os.path.expanduser(arg))
        linux_prefixes = (
            "~/",
            "./",
            "../",
            "/home/",
            "/tmp/",
            "/var/",
            "/mnt/",
            "/media/",
            "/run/media/",
        )
        is_candidate = (
            expanded.exists()
            or arg.startswith(linux_prefixes)
            or (arg.startswith("/") and arg.count("/") >= 2)
        )
        if not is_candidate:
            return arg

        if _is_sensitive_dot_path(expanded, home_dir=home):
            raise PermissionError(f"Blocked access to sensitive Linux dotfile path: {arg}")

        resolved = expanded.resolve(strict=False)
        winepath_bin = shutil.which("winepath")
        if winepath_bin:
            wp_env = dict(env or os.environ)
            wp_env["WINEPREFIX"] = str(prefix_dir)
            with contextlib.suppress(Exception):
                wp = subprocess.run(
                    [winepath_bin, "-w", str(resolved)],
                    env=wp_env,
                    capture_output=True,
                    text=True,
                    timeout=3.0,
                    check=False,
                )
                converted = (wp.stdout or "").strip()
                if wp.returncode == 0 and converted and not converted.startswith("\\\\?\\unix"):
                    return converted

        drive_c = (prefix_dir / "drive_c").resolve(strict=False)
        with contextlib.suppress(ValueError):
            rel = resolved.relative_to(drive_c)
            return "C:\\" + str(rel).replace("/", "\\")
        with contextlib.suppress(ValueError):
            rel = resolved.relative_to(exe_dir.resolve(strict=False))
            return "X:\\" + str(rel).replace("/", "\\")
        with contextlib.suppress(ValueError):
            rel = resolved.relative_to(home)
            return "L:\\" + str(rel).replace("/", "\\")
        return str(resolved)

    @classmethod
    def translate_linux_path_args(
        cls,
        prefix_dir: Path,
        app_args: list[str],
        *,
        exe_dir: Path,
        home_dir: Path | None = None,
        env: dict[str, str] | None = None,
    ) -> list[str]:
        return [
            cls._translate_single_arg(arg, prefix_dir, exe_dir, home_dir=home_dir, env=env)
            for arg in app_args
        ]

    def refresh_prefix(
        self,
        prefix_dir: Path,
        *,
        isolate_home: bool | None = None,
        theme_mode: str | None = None,
        log_pixels: int | None = None,
    ) -> dict[str, Any]:
        """Refresh fonts, theme colors, ClearType/HiDPI DPI, XDG links, and L:\\ on a prefix."""
        use_iso = self.config.isolate_home if isolate_home is None else isolate_home
        _ensure_wayland_graphics_preferred(prefix_dir)
        self.provision_fonts(prefix_dir)
        mode, dpi = self.sync_theme_and_dpi(
            prefix_dir, theme_mode=theme_mode, log_pixels=log_pixels
        )
        self.sync_user_xdg_and_safe_drives(prefix_dir, isolate_home=use_iso)
        return {"prefix": str(prefix_dir), "theme": mode, "dpi": dpi}

    def refresh_prefixes(self, target_id: str | None = None) -> dict[str, Any]:
        """Rebuild/refresh theme, ClearType/DPI, fonts, and Linux XDG links on existing prefixes."""
        mode = detect_theme_mode()
        dpi = detect_display_dpi()
        refreshed: list[str] = []
        if (
            self.base_dir.is_dir()
            and (self.base_dir / "system.reg").is_file()
            and target_id is None
        ):
            _make_tree_writable(self.base_dir)
            self.provision_fonts(self.base_dir)
            self.sync_theme_and_dpi(self.base_dir, theme_mode=mode, log_pixels=dpi)
            _make_tree_readonly(self.base_dir)

        if self.prefixes_dir.is_dir():
            for entry in sorted(self.prefixes_dir.iterdir()):
                if not entry.is_dir():
                    continue
                if target_id and entry.name != target_id:
                    continue
                meta = self._read_prefix_meta(entry)
                self.refresh_prefix(
                    entry,
                    isolate_home=bool(meta.get("isolated_home", self.config.isolate_home)),
                    theme_mode=mode,
                    log_pixels=dpi,
                )
                meta["theme"] = mode
                meta["dpi"] = dpi
                self._write_prefix_meta(entry, meta)
                self._sync_prefix_desktop_entry(entry, meta)
                self._refresh_fastpath_theme(entry)
                refreshed.append(entry.name)

        return {"ok": True, "refreshed": refreshed, "theme": mode, "dpi": dpi}

    def write_fastpath_env(
        self,
        prefix_dir: Path,
        exe_path: Path,
        *,
        wine_bin: str,
        wineserver_bin: str,
        wine_target: str,
        dxvk: bool,
        vkd3d: bool = False,
        wine_arch: str = "win64",
        wine_debug: str = "-all",
        extra_overrides: str = "",
        default_app_args: list[str] | None = None,
    ) -> Path:
        """Atomically write .sidr-fastpath.env inside prefix_dir for shell fast-path."""
        overrides = _effective_dll_overrides(
            dxvk=dxvk, vkd3d=vkd3d, extra_overrides=extra_overrides
        )
        default_args_str = " ".join(default_app_args) if default_app_args else ""
        fields = {
            "WINEPREFIX": str(prefix_dir),
            "WINEARCH": wine_arch,
            "WINEDLLOVERRIDES": overrides,
            "WINEDEBUG": wine_debug,
            "EXE_MTIME": compute_exe_mtime(exe_path),
            "THEME_HASH": compute_theme_hash(self.config_path),
            "WINE_BIN": wine_bin,
            "WINESERVER_BIN": wineserver_bin,
            "WINE_TARGET": wine_target,
            "SIDR_EXE_PATH": str(exe_path),
            "SIDR_PREFIX_ID": prefix_dir.name,
            "FASTPATH_SCHEMA": FASTPATH_SCHEMA,
            "JAVA_TOOL_OPTIONS": "" if dxvk else WINED3D_JAVA_TOOL_OPTIONS,
            "DEFAULT_APP_ARGS": default_args_str,
        }
        lines = [
            f"{k}={str(v).replace(chr(10), '').replace(chr(13), '')}"
            for k, v in fields.items()
        ]
        dest = prefix_dir / FASTPATH_FILENAME
        tmp = prefix_dir / f"{FASTPATH_FILENAME}.tmp.{os.getpid()}"
        tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
        os.replace(tmp, dest)
        return dest

    @staticmethod
    def read_fastpath_env(prefix_dir: Path) -> dict[str, str]:
        """Parse .sidr-fastpath.env into a dictionary."""
        env_path = prefix_dir / FASTPATH_FILENAME
        if not env_path.is_file():
            return {}
        out: dict[str, str] = {}
        try:
            for line in env_path.read_text(encoding="utf-8").splitlines():
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    out[k.strip()] = v.strip()
        except OSError:
            return {}
        return out

    def _refresh_fastpath_theme(self, prefix_dir: Path) -> None:
        env_path = prefix_dir / FASTPATH_FILENAME
        if not env_path.is_file():
            return
        fields = self.read_fastpath_env(prefix_dir)
        if not fields:
            return
        fields["THEME_HASH"] = compute_theme_hash(self.config_path)
        fields["FASTPATH_SCHEMA"] = FASTPATH_SCHEMA
        meta = self._read_prefix_meta(prefix_dir)
        dxvk_active = bool(meta.get("dxvk", False))
        fields["JAVA_TOOL_OPTIONS"] = "" if dxvk_active else WINED3D_JAVA_TOOL_OPTIONS
        if "DEFAULT_APP_ARGS" not in fields:
            exe_str = fields.get("SIDR_EXE_PATH", "")
            sidr_exe = Path(exe_str) if exe_str else None
            if sidr_exe and sidr_exe.is_file():
                dargs = default_app_args_for_analysis(
                    analyze_exe(sidr_exe), dxvk_active=dxvk_active
                )
                fields["DEFAULT_APP_ARGS"] = " ".join(dargs)
        lines = [
            f"{k}={str(v).replace(chr(10), '').replace(chr(13), '')}"
            for k, v in fields.items()
        ]
        tmp = prefix_dir / f"{FASTPATH_FILENAME}.tmp.{os.getpid()}"
        tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
        os.replace(tmp, env_path)

    def _sync_prefix_desktop_entry(
        self, prefix_dir: Path, meta: dict[str, Any] | None = None
    ) -> Path | None:
        """Ensure an installed GUI app in *prefix_dir* has a sidr-win-*.desktop launcher."""
        pid = prefix_dir.name
        apps_dir = Path.home() / ".local" / "share" / "applications"
        if apps_dir.is_dir():
            for desk in apps_dir.glob("sidr-win-*.desktop"):
                with contextlib.suppress(OSError):
                    if f"--prefix {pid}" in desk.read_text(encoding="utf-8", errors="ignore"):
                        return desk
        cands = sorted(_snapshot_drive_c_exes(prefix_dir))
        if not cands:
            return None
        meta_obj = meta if meta is not None else self._read_prefix_meta(prefix_dir)
        hint = str(meta_obj.get("name") or pid)
        primary_exe = _pick_primary_installed_exe(cands, hint)
        if primary_exe is None:
            return None
        orig = str(meta_obj.get("installer_exe_path") or meta_obj.get("exe_path") or "")
        with contextlib.suppress(OSError):
            if orig and primary_exe.resolve() == Path(orig).resolve():
                return None
        app_title = primary_exe.stem.replace("_", " ").strip() or hint
        app_slug = re.sub(r"[^a-z0-9_-]+", "-", primary_exe.stem.lower()).strip("-") or pid
        return generate_desktop_entry(app_title, app_slug, primary_exe, pid)

    def total_disk_bytes(self) -> int:
        base_roots = [b for b in (self.base_dir, self.base_dir_32) if b.exists()]
        total, seen_inodes = compute_dedup_tree_bytes(base_roots)
        if not self.prefixes_dir.is_dir():
            return total
        base_sigs = _collect_reflink_sigs(self.base_dir)
        if self.base_dir_32.is_dir():
            base_sigs |= _collect_reflink_sigs(self.base_dir_32)
        for entry in sorted(self.prefixes_dir.iterdir()):
            if not entry.is_dir():
                continue
            meta = self._read_prefix_meta(entry)
            use_reflink = meta.get("cow_mode") != "copy"
            delta, seen_inodes = compute_dedup_tree_bytes(
                [entry],
                exclude_inodes=seen_inodes,
                exclude_reflink_sigs=base_sigs if use_reflink else None,
            )
            total += delta
        return total

    def _read_prefix_meta(self, prefix_dir: Path) -> dict[str, Any]:
        meta_path = prefix_dir / META_FILENAME
        if meta_path.is_file():
            try:
                data = json.loads(meta_path.read_text(encoding="utf-8"))
                if isinstance(data, dict):
                    return data
            except Exception:
                pass
        try:
            mtime = prefix_dir.stat().st_mtime
        except OSError:
            mtime = 0.0
        return {
            "id": prefix_dir.name,
            "name": prefix_dir.name,
            "exe_path": "",
            "created_at": mtime,
            "last_used": mtime,
            "dxvk": False,
            "isolated_home": True,
        }

    def _write_prefix_meta(self, prefix_dir: Path, meta: dict[str, Any]) -> None:
        meta_path = prefix_dir / META_FILENAME
        meta_path.write_text(json.dumps(meta, indent=2, ensure_ascii=False), encoding="utf-8")

    def list_prefixes(self) -> list[dict[str, Any]]:
        if not self.prefixes_dir.is_dir():
            return []
        _, base_inodes = compute_dedup_tree_bytes([self.base_dir])
        base_sigs = _collect_reflink_sigs(self.base_dir)
        items: list[dict[str, Any]] = []
        for entry in sorted(self.prefixes_dir.iterdir()):
            if not entry.is_dir():
                continue
            meta = self._read_prefix_meta(entry)
            apparent_bytes, _ = compute_dedup_tree_bytes([entry])
            use_reflink = meta.get("cow_mode") != "copy"
            unique_bytes, _ = compute_dedup_tree_bytes(
                [entry],
                exclude_inodes=base_inodes,
                exclude_reflink_sigs=base_sigs if use_reflink else None,
            )
            items.append(
                {
                    "id": entry.name,
                    "name": str(meta.get("name") or entry.name),
                    "exe_path": str(meta.get("exe_path") or ""),
                    "path": str(entry),
                    "size_bytes": apparent_bytes,
                    "size_mb": round(apparent_bytes / (1024 * 1024), 1),
                    "unique_bytes": unique_bytes,
                    "unique_mb": round(unique_bytes / (1024 * 1024), 1),
                    "last_used": float(meta.get("last_used") or 0.0),
                    "dxvk": bool(meta.get("dxvk", False)),
                    "isolated_home": bool(meta.get("isolated_home", True)),
                }
            )
        items.sort(key=lambda x: x["last_used"], reverse=True)
        return items

    def ensure_base_prefix(self, arch: str = "win64") -> Path:
        eff_arch = "win32" if arch == "win32" else "win64"
        target_base = self.base_dir_32 if eff_arch == "win32" else self.base_dir
        if (target_base / "system.reg").is_file() and (target_base / "drive_c").is_dir():
            return target_base

        wine_bin = find_wine_bin()
        if not wine_bin:
            raise WineMissingError(
                "Wine is not installed. Install wine (e.g. 'sudo pacman -S wine') to run .exe."
            )

        target_base.parent.mkdir(parents=True, exist_ok=True)
        if target_base.exists():
            _make_tree_writable(target_base)

        wineboot = shutil.which("wineboot")
        init_cmd = [wineboot, "--init"] if wineboot else [wine_bin, "wineboot", "--init"]
        env = self._base_env(target_base, dxvk=False, wine_arch=eff_arch)
        env["DISPLAY"] = ""
        env["WAYLAND_DISPLAY"] = ""
        try:
            res = subprocess.run(
                init_cmd,
                env=env,
                capture_output=True,
                text=True,
                timeout=90.0,
                check=False,
            )
            self._wait_wineserver(target_base)
            if res.returncode != 0 and not (target_base / "system.reg").is_file():
                raise RuntimeError(f"wineboot --init failed: {res.stderr.strip()}")
        finally:
            self._kill_wineserver(target_base)

        self.strip_prefix_bloat(target_base)
        self.isolate_prefix_home(target_base)
        self.provision_fonts(target_base)
        _make_tree_readonly(target_base)
        return target_base

    def ensure_base_runtimes(self, *, arch: str = "win64") -> dict[str, Any]:
        """Pre-seed shared DXVK/VKD3D/vcrun2022/fonts once into read-only wine-base."""
        base = self.ensure_base_prefix(arch=arch)
        _make_tree_writable(base)
        applied_verbs: list[str] = []
        dxvk_applied = False
        vkd3d_applied = False
        try:
            self.provision_fonts(base)
            self.sync_theme_and_dpi(base)
            dxvk_applied = self._apply_dxvk(base, self.config.dxvk_enabled)
            vkd3d_applied = self._apply_vkd3d(base, True)
            wtricks = shutil.which("winetricks")
            if wtricks:
                env = self._base_env(base, dxvk=dxvk_applied, wine_arch=arch)
                env["DISPLAY"] = ""
                for verb in ("vcrun2022", "d3dcompiler_47"):
                    res = subprocess.run(
                        [wtricks, "-q", verb],
                        env=env,
                        capture_output=True,
                        text=True,
                        timeout=180.0,
                        check=False,
                    )
                    self._wait_wineserver(base)
                    self._kill_wineserver(base)
                    if res.returncode == 0:
                        applied_verbs.append(verb)
            self.strip_prefix_bloat(base)
        finally:
            _make_tree_readonly(base)

        return {
            "ok": True,
            "base": str(base),
            "arch": arch,
            "dxvk": dxvk_applied,
            "vkd3d": vkd3d_applied,
            "mono": _has_system_mono(),
            "gecko": _has_system_gecko(),
            "verbs": applied_verbs,
        }

    def _copy_cow_prefix(self, src: Path, dst: Path) -> str:
        """Provision per-app CoW prefix via reflink, hardlink+writable-reg fallback, or cp."""
        if dst.exists():
            _make_tree_writable(dst)
            shutil.rmtree(dst)
        dst.parent.mkdir(parents=True, exist_ok=True)

        # 1) Btrfs / XFS true reflink CoW
        reflink_res = subprocess.run(
            ["cp", "-a", "--reflink=always", str(src), str(dst)],
            capture_output=True,
            text=True,
            check=False,
        )
        if reflink_res.returncode == 0:
            _make_tree_writable(dst)
            return "reflink"

        if dst.exists():
            _make_tree_writable(dst)
            shutil.rmtree(dst, ignore_errors=True)

        # 2) Hardlink CoW for immutable files + independent writable copies of registry/user dirs
        hardlink_res = subprocess.run(
            ["cp", "-al", str(src), str(dst)],
            capture_output=True,
            text=True,
            check=False,
        )
        if hardlink_res.returncode == 0:
            with contextlib.suppress(OSError):
                os.chmod(dst, 0o755)
                if (dst / "drive_c").is_dir():
                    os.chmod(dst / "drive_c", 0o755)
            for reg_name in ("system.reg", "user.reg", "userdef.reg", ".update-timestamp"):
                rp = dst / reg_name
                sp = src / reg_name
                if sp.is_file():
                    if rp.exists() or rp.is_symlink():
                        with contextlib.suppress(OSError):
                            os.chmod(rp, 0o644)
                        rp.unlink(missing_ok=True)
                    shutil.copy2(sp, rp)
                    os.chmod(rp, 0o644)

            for mutable_rel in ("dosdevices", "drive_c/users"):
                mp = dst / mutable_rel
                sp = src / mutable_rel
                if sp.exists():
                    if mp.exists():
                        _make_tree_writable(mp)
                        shutil.rmtree(mp, ignore_errors=True)
                    shutil.copytree(sp, mp, symlinks=True)
                    _make_tree_writable(mp)

            # Ensure ProgramData & windows/temp are writable if needed
            for extra_rel in ("drive_c/ProgramData", "drive_c/windows/temp"):
                ep = dst / extra_rel
                if ep.exists():
                    _make_tree_writable(ep)
            os.chmod(dst, 0o755)
            return "hardlink"

        # 3) Plain copy fallback
        shutil.copytree(src, dst, symlinks=True)
        _make_tree_writable(dst)
        return "copy"

    @staticmethod
    def _copy_d3d_dlls(
        prefix_dir: Path,
        dll_names: tuple[str, ...],
        layer_dirs: dict[str, str],
    ) -> bool:
        sys32 = prefix_dir / "drive_c" / "windows" / "system32"
        syswow = prefix_dir / "drive_c" / "windows" / "syswow64"
        installed_any = False

        pairs = ((sys32, layer_dirs.get("x64", "")), (syswow, layer_dirs.get("x32", "")))
        for target_dir, src_str in pairs:
            if not src_str or not target_dir.is_dir():
                continue
            with contextlib.suppress(OSError):
                os.chmod(target_dir, 0o755)
            src_dir = Path(src_str)
            for dll in dll_names:
                src_dll = src_dir / dll
                if src_dll.is_file():
                    dst_dll = target_dir / dll
                    if dst_dll.exists() or dst_dll.is_symlink():
                        with contextlib.suppress(OSError):
                            os.chmod(dst_dll, 0o644)
                        dst_dll.unlink(missing_ok=True)
                    shutil.copy2(src_dll, dst_dll)
                    os.chmod(dst_dll, 0o644)
                    installed_any = True
        return installed_any

    def _apply_dxvk(self, prefix_dir: Path, enabled: bool) -> bool:
        if not enabled:
            return False
        vk = detect_vulkan()
        dxvk = detect_dxvk_dirs()
        if not vk["available"] or not dxvk["available"]:
            return False
        return self._copy_d3d_dlls(prefix_dir, DXVK_DLL_NAMES, dxvk)

    def _apply_vkd3d(self, prefix_dir: Path, enabled: bool) -> bool:
        if not enabled:
            return False
        vk = detect_vulkan()
        vkd3d = detect_vkd3d_dirs()
        if not vk["available"] or not vkd3d["available"]:
            return False
        return self._copy_d3d_dlls(prefix_dir, VKD3D_DLL_NAMES, vkd3d)

    @staticmethod
    def apply_windows_version_and_recipe(
        prefix_dir: Path,
        *,
        windows_version: str = "win10",
        recipe: AppRecipe | None = None,
    ) -> None:
        """Apply Windows build/version reporting and optional MS/Adobe registry tweaks."""
        ver = (windows_version or "win10").strip().lower()
        user_sections: dict[str, dict[str, str]] = {
            "Software\\\\Wine": {"Version": f'"{ver}"'},
        }
        if recipe is not None:
            if recipe.min_vram_mb > 0:
                user_sections["Software\\\\Wine\\\\Direct3D"] = {
                    "VideoMemorySize": f'"{int(recipe.min_vram_mb)}"',
                }
            for sec, kv in recipe.registry_tweaks.items():
                merged = dict(user_sections.get(sec, {}))
                merged.update(kv)
                user_sections[sec] = merged
        _upsert_wine_reg_sections(prefix_dir / "user.reg", user_sections)

        if ver in ("win10", "win11"):
            build = "22631" if ver == "win11" else "19045"
            sys_sections = {
                "Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion": {
                    "CurrentBuild": f'"{build}"',
                    "CurrentBuildNumber": f'"{build}"',
                    "CurrentVersion": '"6.3"',
                    "ProductName": f'"Windows {11 if ver == "win11" else 10} Pro"',
                }
            }
            _upsert_wine_reg_sections(prefix_dir / "system.reg", sys_sections)

    def enforce_disk_ceiling(self, *, reserve_bytes: int = 0) -> list[str]:
        """Prune LRU prefixes if total disk usage + reserve_bytes exceeds disk_cap_bytes."""
        removed: list[str] = []
        while self.total_disk_bytes() + reserve_bytes > self.disk_cap_bytes:
            prefixes = self.list_prefixes()
            if not prefixes:
                break
            oldest = sorted(prefixes, key=lambda p: p["last_used"])[0]
            p_path = Path(oldest["path"])
            self._kill_wineserver(p_path)
            _make_tree_writable(p_path)
            shutil.rmtree(p_path, ignore_errors=True)
            removed.append(oldest["id"])

        if self.total_disk_bytes() + reserve_bytes > self.disk_cap_bytes:
            used_mb = round(self.total_disk_bytes() / (1024 * 1024), 1)
            cap_mb = round(self.disk_cap_bytes / (1024 * 1024), 1)
            raise DiskCeilingExceededError(
                f"Wine storage ({used_mb} MB) exceeds ceiling ({cap_mb} MB) even after pruning."
            )
        return removed

    def provision_app_prefix(
        self,
        exe_path: Path,
        *,
        prefix_id: str | None = None,
        arch: str = "win64",
        dxvk: bool | None = None,
        vkd3d: bool | None = None,
        isolate_home: bool | None = None,
        recipe: AppRecipe | None = None,
    ) -> tuple[Path, dict[str, Any]]:
        eff_arch = "win32" if arch == "win32" else "win64"
        base_src = self.ensure_base_prefix(arch=eff_arch)
        app_id = prefix_id or slugify_app_id(exe_path)
        prefix_dir = self.prefixes_dir / app_id
        use_dxvk = self.config.dxvk_enabled if dxvk is None else dxvk
        use_vkd3d = bool(vkd3d) if vkd3d is not None else False
        use_iso = self.config.isolate_home if isolate_home is None else isolate_home

        created_new = not prefix_dir.exists()
        prev_meta = (
            self._read_prefix_meta(prefix_dir)
            if (not created_new and (prefix_dir / META_FILENAME).is_file())
            else {}
        )
        if created_new:
            # Ensure we have room before creating a new CoW prefix
            self.enforce_disk_ceiling(reserve_bytes=4 * 1024 * 1024)
            cow_mode = self._copy_cow_prefix(base_src, prefix_dir)
        else:
            cow_mode = str(prev_meta.get("cow_mode") or "existing")
            eff_arch = str(prev_meta.get("arch") or eff_arch)

        if use_iso and created_new:
            self.isolate_prefix_home(prefix_dir)

        refresh_info = self.refresh_prefix(prefix_dir, isolate_home=use_iso)
        if recipe is not None and created_new:
            self.apply_windows_version_and_recipe(
                prefix_dir, windows_version=recipe.windows_version, recipe=recipe
            )

        dxvk_active = self._apply_dxvk(prefix_dir, use_dxvk) if created_new else bool(
            self._read_prefix_meta(prefix_dir).get("dxvk", False)
        )
        vkd3d_active = self._apply_vkd3d(prefix_dir, use_vkd3d) if created_new else bool(
            self._read_prefix_meta(prefix_dir).get("vkd3d", False)
        )
        now = time.time()
        meta_file = prefix_dir / META_FILENAME
        prev_meta = self._read_prefix_meta(prefix_dir) if meta_file.is_file() else {}
        try:
            in_prefix = exe_path.resolve().is_relative_to(prefix_dir.resolve())
        except Exception:
            in_prefix = str(exe_path).startswith(str(prefix_dir))
        prev_exe = str(prev_meta.get("exe_path") or "")
        installer_exe_path = str(
            prev_meta.get("installer_exe_path")
            or (
                prev_exe
                if prev_exe and not prev_exe.startswith(str(prefix_dir))
                else ("" if in_prefix else str(exe_path))
            )
        )
        meta = {
            "id": app_id,
            "name": exe_path.stem or app_id,
            "exe_path": str(exe_path),
            "installer_exe_path": installer_exe_path,
            "arch": eff_arch,
            "created_at": float(prev_meta.get("created_at") or now),
            "last_used": now,
            "dxvk": dxvk_active,
            "vkd3d": vkd3d_active,
            "recipe": recipe.id if recipe is not None else str(prev_meta.get("recipe") or ""),
            "isolated_home": use_iso,
            "cow_mode": cow_mode,
            "theme": refresh_info["theme"],
            "dpi": refresh_info["dpi"],
            "installed_verbs": list(prev_meta.get("installed_verbs") or []),
        }
        self._write_prefix_meta(prefix_dir, meta)
        if created_new:
            self.enforce_disk_ceiling()
        return prefix_dir, meta

    def _prepare_launch_target(
        self, prefix_dir: Path, exe_path: Path, *, isolate_home: bool
    ) -> str:
        """Return Wine target path; bind X: to exe parent when Z: is isolated."""
        drive_c = (prefix_dir / "drive_c").resolve()
        resolved_exe = exe_path.resolve()
        try:
            rel_c = resolved_exe.relative_to(drive_c)
            return "C:\\" + str(rel_c).replace("/", "\\")
        except ValueError:
            pass

        if not isolate_home:
            return str(resolved_exe)

        dosdevices = prefix_dir / "dosdevices"
        dosdevices.mkdir(parents=True, exist_ok=True)
        # Use X: rather than D:/E:/F: which collide with Wine block-device symlinks (d::, e::)
        x_drive = dosdevices / "x:"
        if x_drive.is_symlink() or x_drive.exists():
            try:
                if x_drive.is_dir() and not x_drive.is_symlink():
                    shutil.rmtree(x_drive)
                else:
                    x_drive.unlink()
            except OSError:
                pass
        x_drive.symlink_to(resolved_exe.parent)
        return f"X:\\{resolved_exe.name}"

    def _provision_verbs(
        self,
        prefix_dir: Path,
        meta: dict[str, Any],
        analysis: ExeAnalysis,
        *,
        extra_verbs: tuple[str, ...] = (),
        allow_heavy_prompt: bool = True,
        skip_heavy_auto: bool = False,
    ) -> list[str]:
        """Auto-install required winetricks verbs deterministically within disk cap."""
        installed: list[str] = list(meta.get("installed_verbs") or [])
        all_requested: list[str] = list(analysis.winetricks_verbs)
        for v in extra_verbs:
            if v not in all_requested:
                all_requested.append(v)

        needed = [
            v for v in all_requested if v != "dxvk" and v not in installed
        ]
        if skip_heavy_auto:
            needed = [v for v in needed if v not in ("dotnet48", "webview2", "gdiplus")]
        if not needed:
            return []

        wtricks = shutil.which("winetricks")
        if not wtricks:
            return []

        applied: list[str] = []
        env = self._base_env(
            prefix_dir,
            dxvk=bool(meta.get("dxvk", False)),
            vkd3d=bool(meta.get("vkd3d", False)),
            wine_arch=str(meta.get("arch") or "win64"),
        )
        env["DISPLAY"] = env.get("DISPLAY", "")

        for verb in needed:
            if verb == "dotnet48" and _has_system_mono():
                continue
            est_bytes = VERB_ESTIMATED_MB.get(verb, 15) * 1024 * 1024
            if self.total_disk_bytes() + est_bytes > self.disk_cap_bytes:
                self.enforce_disk_ceiling(reserve_bytes=est_bytes)
            if verb == "dotnet48" and allow_heavy_prompt and sys.stdin.isatty():
                sys.stderr.write(
                    f"[hybrid-run] {Path(analysis.path).name} imports mscoree.dll (.NET). "
                    "Install dotnet48 (~450 MB) in isolated prefix? [y/N]: "
                )
                sys.stderr.flush()
                ans = sys.stdin.readline().strip().lower()
                if ans not in ("y", "yes"):
                    continue

            try:
                res = subprocess.run(
                    [wtricks, "-q", verb],
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=180.0,
                    check=False,
                )
                self._wait_wineserver(prefix_dir)
                if res.returncode == 0:
                    applied.append(verb)
                    installed.append(verb)
            finally:
                self._kill_wineserver(prefix_dir)

        if applied:
            meta["installed_verbs"] = installed
            self._write_prefix_meta(prefix_dir, meta)
            self.enforce_disk_ceiling()
        return applied

    @staticmethod
    def _try_extract_installer(
        target: Path,
        prefix_dir: Path,
        installer_type: str,
    ) -> Path | None:
        """Fallback extraction for stubborn Inno/NSIS/7z-SFX/MSI installers."""
        slug = re.sub(r"[^a-z0-9._-]+", "-", target.stem.lower()).strip("-") or "extracted-app"
        extract_dir = prefix_dir / "drive_c" / "Program Files" / "SidrApps" / slug
        extract_dir.mkdir(parents=True, exist_ok=True)
        extracted = False

        if installer_type == "inno":
            innoextract = shutil.which("innoextract")
            if innoextract:
                res = subprocess.run(
                    [innoextract, "-s", "-d", str(extract_dir), str(target)],
                    capture_output=True,
                    timeout=90.0,
                    check=False,
                )
                extracted = res.returncode == 0
        elif installer_type == "msi":
            msiextract = shutil.which("msiextract")
            if msiextract:
                res = subprocess.run(
                    [msiextract, "-C", str(extract_dir), str(target)],
                    capture_output=True,
                    timeout=90.0,
                    check=False,
                )
                extracted = res.returncode == 0

        if not extracted:
            sevenz = shutil.which("7z") or shutil.which("7zz")
            if sevenz:
                res = subprocess.run(
                    [sevenz, "x", "-y", f"-o{extract_dir}", str(target)],
                    capture_output=True,
                    timeout=90.0,
                    check=False,
                )
                extracted = res.returncode == 0

        if not extracted:
            return None
        cands = [
            fp
            for fp in sorted(extract_dir.rglob("*.exe"))
            if not _SKIP_INSTALLER_EXE_RE.search(fp.name)
        ]
        return _pick_primary_installed_exe(cands, target.stem)

    def _ensure_missing_runtimes(
        self,
        analysis: ExeAnalysis,
        *,
        interactive: bool | None = None,
        yes_runtimes: bool = False,
    ) -> list[dict[str, Any]]:
        """Check for missing required runtimes and prompt user to download & install them."""
        reqs = assess_missing_runtimes(
            analysis,
            self.get_status(),
            data_dir=self.data_dir,
        )
        installed: list[dict[str, Any]] = []
        for req in reqs:
            accepted = (
                True
                if yes_runtimes
                else prompt_missing_runtime(req, interactive=interactive)
            )
            if not accepted:
                has_disp = bool(
                    os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")
                )
                if interactive is not False and (sys.stdin.isatty() or has_disp):
                    save_runtime_prompt_decision(self.data_dir, req.kind, "declined")
                continue
            save_runtime_prompt_decision(self.data_dir, req.kind, "accepted")
            res = install_runtime(req.kind, data_dir=self.data_dir)
            if res.get("ok"):
                installed.append(res)
                if req.kind in ("dxvk", "vkd3d") and (self.base_dir / "system.reg").is_file():
                    with contextlib.suppress(Exception):
                        self.refresh_prefixes(target_id="wine-base")
        return installed

    def install_runtimes_cli(
        self, target: str = "all", *, auto_yes: bool = False
    ) -> dict[str, Any]:
        """Install DXVK, VKD3D-Proton, and/or Wine Mono into data_dir cleanly."""
        norm = (target or "all").strip().lower()
        requested = (
            ["dxvk", "vkd3d", "mono"]
            if norm in ("", "all")
            else [p.strip() for p in norm.split(",") if p.strip()]
        )
        results: list[dict[str, Any]] = []
        all_ok = True
        for kind in requested:
            if not auto_yes and sys.stdin.isatty():
                sys.stderr.write(f"[hybrid-run] Download & install runtime '{kind}'? [Y/n]: ")
                sys.stderr.flush()
                ans = sys.stdin.readline().strip().lower()
                if ans not in ("", "y", "yes"):
                    results.append({"ok": False, "kind": kind, "skipped": True})
                    continue
            res = install_runtime(kind, data_dir=self.data_dir)
            results.append(res)
            if not res.get("ok"):
                all_ok = False
        if (self.base_dir / "system.reg").is_file():
            with contextlib.suppress(Exception):
                self.refresh_prefixes()
        return {"ok": all_ok, "installed": results, "status": self.get_status()}

    def run_exe(
        self,
        exe_path: str | Path,
        app_args: list[str] | None = None,
        *,
        prefix_id: str | None = None,
        dxvk: bool | None = None,
        isolate_home: bool | None = None,
        auto_heal: bool | None = None,
        force_wine: bool = False,
        auto_verbs: bool | None = None,
        auto_launch_installed: bool = True,
        engine: str = "auto",
        vm_profile: str | None = None,
        msix_unpack: bool | None = None,
        extract_only: bool = False,
        runtime_prompt: bool | None = None,
        yes_runtimes: bool = False,
        _post_install_scan: bool = True,
    ) -> dict[str, Any]:
        target = Path(os.path.expanduser(str(exe_path)))
        eff_engine = (engine or "auto").strip().lower()
        eff_vm_profile = (vm_profile or self.config.vm_profile or "auto").strip().lower()

        if eff_engine == "vm":
            return self.vm_manager.run_in_vm(
                str(exe_path),
                app_args,
                requested_profile=eff_vm_profile,
            )

        if not target.is_file():
            return {"ok": False, "exit_code": 2, "error": f"Executable not found: {target}"}

        analysis = analyze_exe(target)
        if runtime_prompt is not False and _post_install_scan:
            installed_rts = self._ensure_missing_runtimes(
                analysis,
                interactive=runtime_prompt,
                yes_runtimes=yes_runtimes,
            )
            if installed_rts:
                analysis = analyze_exe(target)
        recipe = match_app_recipe(target, analysis.imports)
        use_iso = self.config.isolate_home if isolate_home is None else isolate_home
        use_heal = self.config.auto_heal_enabled if auto_heal is None else auto_heal
        use_msix = self.config.direct_msix_unpack if msix_unpack is None else msix_unpack

        # Direct Tier-2 escalation when DX12/UWP kernel runtime is required (unless wine forced)
        if (
            analysis.requires_tier2_vm
            and eff_engine == "auto"
            and not force_wine
            and self.config.auto_escalate_vm
            and self.vm_manager.is_configured()
        ):
            return self.vm_manager.run_in_vm(
                target,
                app_args,
                requested_profile=eff_vm_profile,
            )

        # Tier-1.5 Zero-VM MSIX / AppInstaller Unpacker
        if use_msix and analysis.is_msix_or_store_stub and not force_wine:
            try:
                prefix_dir, meta = self.provision_app_prefix(
                    target,
                    prefix_id=prefix_id,
                    dxvk=dxvk,
                    isolate_home=use_iso,
                )
            except DiskCeilingExceededError as exc:
                if use_heal:
                    self._emit_heal(
                        str(target), 28, str(exc), wine_installed=True, disk_over_cap=True
                    )
                return {"ok": False, "exit_code": 28, "error": str(exc)}

            unpack_res = unpack_msix_to_prefix(
                target,
                prefix_dir,
                max_bytes=self.disk_cap_bytes,
            )
            if unpack_res.ok and unpack_res.launch_exe and not unpack_res.requires_tier2:
                inner_exe = Path(unpack_res.launch_exe)
                app_title = unpack_res.app_name or inner_exe.stem
                app_slug = re.sub(r"[^a-z0-9_-]+", "-", inner_exe.stem.lower()).strip("-")
                desktop_path = generate_desktop_entry(
                    app_title,
                    app_slug or str(meta["id"]),
                    inner_exe,
                    str(meta["id"]),
                )
                meta["installed_exe_path"] = str(inner_exe)
                self._write_prefix_meta(prefix_dir, meta)
                inner_res = self.run_exe(
                    inner_exe,
                    app_args,
                    prefix_id=str(meta["id"]),
                    dxvk=dxvk,
                    isolate_home=use_iso,
                    auto_heal=use_heal,
                    force_wine=True,
                    engine="wine",
                    _post_install_scan=False,
                )
                if (
                    inner_res.get("exit_code") == 53
                    and eff_engine == "auto"
                    and self.config.auto_escalate_vm
                    and self.vm_manager.is_configured()
                ):
                    return self.vm_manager.run_in_vm(
                        target,
                        app_args,
                        requested_profile=eff_vm_profile,
                    )
                inner_res["runner"] = "tier1.5-msix"
                inner_res["msix_unpack"] = unpack_res.to_dict()
                inner_res["desktop_file"] = str(desktop_path)
                return inner_res

            # Insufficient for Tier-1.5 -> escalate to Tier 2 if configured, else emit MSIX heal
            if (
                eff_engine == "auto"
                and self.config.auto_escalate_vm
                and self.vm_manager.is_configured()
            ):
                return self.vm_manager.run_in_vm(
                    target,
                    app_args,
                    requested_profile=eff_vm_profile,
                )
            err_msg = unpack_res.error or unpack_res.reason or "MSIX/Store stub requires Tier-2 VM"
            if use_heal:
                self._emit_heal(
                    str(target),
                    53,
                    err_msg,
                    wine_installed=find_wine_bin() is not None,
                    prefix_id=str(meta.get("id") or ""),
                )
            return {
                "ok": False,
                "exit_code": 53,
                "runner": "tier1.5-msix",
                "msix_unpack": unpack_res.to_dict(),
                "error": err_msg,
            }

        # Native Linux Java fast-path for Launch4j/JSmooth JAR wrappers (0 MB Wine footprint)
        if analysis.is_java_wrapper and analysis.has_jar_overlay and not force_wine:
            java_bin = shutil.which("java")
            if java_bin:
                jar_cache = self.data_dir / "jar-cache"
                jar_path = extract_jar_overlay(target, jar_cache)
                if jar_path is not None:
                    proc_j = subprocess.run(
                        [java_bin, "-jar", str(jar_path), *(app_args or [])],
                        cwd=str(target.parent),
                        check=False,
                    )
                    return {
                        "ok": proc_j.returncode == 0,
                        "exit_code": int(proc_j.returncode),
                        "runner": "native-java",
                        "jar_path": str(jar_path),
                        "analysis": analysis.to_dict(),
                    }

        eff_arch = recipe.arch if recipe is not None else "win64"
        eff_dxvk = (
            dxvk
            if dxvk is not None
            else (
                recipe.dxvk
                if (recipe is not None and recipe.dxvk is not None)
                else (True if (analysis.needs_dxvk or analysis.needs_vkd3d) else None)
            )
        )
        eff_vkd3d = bool(analysis.needs_vkd3d or (recipe is not None and recipe.vkd3d))
        extra_overrides = recipe.dll_overrides if recipe is not None else ""

        wine_bin = find_wine_bin()
        if not wine_bin:
            err_msg = "Wine is not installed (missing wine/wine64)."
            if use_heal:
                self._emit_heal(str(target), 127, err_msg, wine_installed=False, dxvk_active=False)
            return {"ok": False, "exit_code": 127, "error": err_msg}

        try:
            prefix_dir, meta = self.provision_app_prefix(
                target,
                prefix_id=prefix_id,
                arch=eff_arch,
                dxvk=eff_dxvk,
                vkd3d=eff_vkd3d,
                isolate_home=use_iso,
                recipe=recipe,
            )
            if auto_verbs is True:
                self._provision_verbs(
                    prefix_dir,
                    meta,
                    analysis,
                    extra_verbs=recipe.verbs if recipe is not None else (),
                )
            elif auto_verbs is None and (analysis.winetricks_verbs or recipe is not None):
                self._provision_verbs(
                    prefix_dir,
                    meta,
                    analysis,
                    extra_verbs=recipe.verbs if recipe is not None else (),
                    allow_heavy_prompt=False,
                    skip_heavy_auto=True,
                )
        except DiskCeilingExceededError as exc:
            if use_heal:
                self._emit_heal(str(target), 28, str(exc), wine_installed=True, disk_over_cap=True)
            return {"ok": False, "exit_code": 28, "error": str(exc)}
        except Exception as exc:
            if use_heal:
                self._emit_heal(str(target), 1, str(exc), wine_installed=True)
            return {"ok": False, "exit_code": 1, "error": str(exc)}

        auto_extract_chromium_sfx = (
            analysis.installer_type == "7z-sfx"
            and getattr(analysis, "is_chromium", False)
            and _post_install_scan
            and not force_wine
        )
        if (extract_only or auto_extract_chromium_sfx) and analysis.installer_type in (
            "inno",
            "nsis",
            "7z-sfx",
            "msi",
        ):
            ext_exe = self._try_extract_installer(target, prefix_dir, analysis.installer_type)
            if ext_exe is not None:
                app_title = ext_exe.stem.replace("_", " ").strip() or target.stem
                app_slug = re.sub(r"[^a-z0-9_-]+", "-", ext_exe.stem.lower()).strip("-")
                desktop_path = generate_desktop_entry(
                    app_title, app_slug or str(meta["id"]), ext_exe, str(meta["id"])
                )
                if auto_launch_installed:
                    inner_res = self.run_exe(
                        ext_exe,
                        app_args,
                        prefix_id=str(meta["id"]),
                        dxvk=eff_dxvk,
                        isolate_home=use_iso,
                        auto_heal=use_heal,
                        force_wine=True,
                        auto_verbs=False,
                        runtime_prompt=False,
                        _post_install_scan=False,
                    )
                    inner_res["installed_exe"] = str(ext_exe)
                    inner_res["desktop_file"] = str(desktop_path)
                    inner_res["runner"] = f"extract-{analysis.installer_type}"
                    return inner_res
                return {
                    "ok": True,
                    "exit_code": 0,
                    "prefix": str(prefix_dir),
                    "installed_exe": str(ext_exe),
                    "desktop_file": str(desktop_path),
                    "runner": f"extract-{analysis.installer_type}",
                }

        pre_exes = _snapshot_drive_c_exes(prefix_dir) if _post_install_scan else set()
        wine_target = self._prepare_launch_target(prefix_dir, target, isolate_home=use_iso)
        dxvk_is_active = bool(meta.get("dxvk", False))
        env = self._base_env(
            prefix_dir,
            dxvk=dxvk_is_active,
            vkd3d=bool(meta.get("vkd3d", False)),
            wine_arch=str(meta.get("arch") or eff_arch),
            extra_overrides=extra_overrides,
        )
        default_flags = default_app_args_for_analysis(analysis, dxvk_active=dxvk_is_active)
        merged_args = list(app_args or [])
        for fl in default_flags:
            if fl not in merged_args:
                merged_args.append(fl)
        try:
            translated_args = self.translate_linux_path_args(
                prefix_dir,
                merged_args,
                exe_dir=target.parent,
                env=env,
            )
        except PermissionError as exc:
            if use_heal:
                self._emit_heal(
                    str(target),
                    13,
                    str(exc),
                    wine_installed=True,
                    dxvk_active=bool(meta.get("dxvk", False)),
                    prefix_id=str(meta.get("id") or ""),
                )
            return {"ok": False, "exit_code": 13, "error": str(exc)}

        if analysis.installer_type == "msi":
            cmd = [wine_bin, "msiexec", "/i", wine_target, *translated_args]
        else:
            cmd = [wine_bin, wine_target, *translated_args]

        stderr_tail = ""
        exit_code = 1
        children_finished = True
        try:
            proc = subprocess.run(
                cmd,
                env=env,
                cwd=str(target.parent),
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            exit_code = int(proc.returncode)
            stderr_tail = (proc.stderr or "")[-16384:]
            if stderr_tail:
                sys.stderr.write(stderr_tail)
                sys.stderr.flush()
            children_finished = self._wait_wineserver(prefix_dir)
        finally:
            if children_finished:
                self._kill_wineserver(prefix_dir)
            else:
                self._linger_wineserver(prefix_dir, 15)

        installed_exe_str = ""
        desktop_file_str = ""
        if _post_install_scan:
            post_exes = _snapshot_drive_c_exes(prefix_dir)
            new_exes = sorted(post_exes - pre_exes)
            primary_exe = _pick_primary_installed_exe(new_exes, target.stem)
            if (
                primary_exe is None
                and exit_code != 0
                and analysis.installer_type in ("inno", "nsis", "7z-sfx", "msi")
            ):
                primary_exe = self._try_extract_installer(
                    target, prefix_dir, analysis.installer_type
                )
                if primary_exe is not None:
                    exit_code = 0
            if primary_exe is not None and primary_exe.resolve() != target.resolve():
                app_title = primary_exe.stem.replace("_", " ").strip() or target.stem
                app_slug = re.sub(r"[^a-z0-9_-]+", "-", primary_exe.stem.lower()).strip("-")
                desktop_path = generate_desktop_entry(
                    app_title,
                    app_slug or str(meta["id"]),
                    primary_exe,
                    str(meta["id"]),
                )
                installed_exe_str = str(primary_exe)
                desktop_file_str = str(desktop_path)
                if exit_code == 0 and auto_launch_installed:
                    self.run_exe(
                        primary_exe,
                        prefix_id=str(meta["id"]),
                        dxvk=eff_dxvk,
                        isolate_home=use_iso,
                        auto_heal=use_heal,
                        force_wine=force_wine,
                        auto_verbs=False,
                        _post_install_scan=False,
                    )

        if (
            exit_code == 53
            and eff_engine == "auto"
            and self.config.auto_escalate_vm
            and self.vm_manager.is_configured()
        ):
            return self.vm_manager.run_in_vm(
                target,
                app_args,
                requested_profile=eff_vm_profile,
            )

        fastpath_file = ""
        if exit_code == 0 and not installed_exe_str and not analysis.is_installer:
            fastpath_file = str(
                self.write_fastpath_env(
                    prefix_dir,
                    target,
                    wine_bin=wine_bin,
                    wineserver_bin=find_wineserver_bin() or "",
                    wine_target=wine_target,
                    dxvk=bool(meta.get("dxvk", False)),
                    vkd3d=bool(meta.get("vkd3d", False)),
                    wine_arch=env.get("WINEARCH", "win64"),
                    wine_debug=env.get("WINEDEBUG", "-all"),
                    extra_overrides=extra_overrides,
                    default_app_args=default_flags,
                )
            )

        if exit_code != 0 and use_heal:
            self._emit_heal(
                str(target),
                exit_code,
                stderr_tail,
                wine_installed=True,
                dxvk_active=bool(meta.get("dxvk", False)),
                prefix_id=str(meta.get("id") or ""),
            )

        return {
            "ok": exit_code == 0,
            "exit_code": exit_code,
            "prefix": str(prefix_dir),
            "dxvk": bool(meta.get("dxvk", False)),
            "isolated_home": use_iso,
            "fastpath_env": fastpath_file,
            "analysis": analysis.to_dict(),
            "installed_exe": installed_exe_str,
            "desktop_file": desktop_file_str,
        }

    @staticmethod
    def _emit_heal(
        exe_path: str,
        exit_code: int,
        stderr_text: str,
        *,
        wine_installed: bool = True,
        dxvk_active: bool = False,
        disk_over_cap: bool = False,
        prefix_id: str = "",
    ) -> None:
        try:
            from sidr_ai.exe_heal import emit_exe_diagnostic_event

            emit_exe_diagnostic_event(
                exe_path=exe_path,
                exit_code=exit_code,
                stderr_text=stderr_text,
                wine_installed=wine_installed,
                dxvk_active=dxvk_active,
                disk_over_cap=disk_over_cap,
                prefix_id=prefix_id,
            )
        except Exception:
            pass

    def prune_prefixes(
        self,
        target_id: str | None = None,
        *,
        include_base: bool = False,
    ) -> dict[str, Any]:
        before_bytes = self.total_disk_bytes()
        removed: list[str] = []

        if target_id:
            safe_id = re.sub(r"[^a-zA-Z0-9._-]", "", target_id)
            if safe_id:
                p = self.prefixes_dir / safe_id
                if p.is_dir():
                    self._kill_wineserver(p)
                    _make_tree_writable(p)
                    shutil.rmtree(p, ignore_errors=True)
                    removed.append(safe_id)
        else:
            if self.prefixes_dir.is_dir():
                for entry in sorted(self.prefixes_dir.iterdir()):
                    if entry.is_dir():
                        self._kill_wineserver(entry)
                        _make_tree_writable(entry)
                        shutil.rmtree(entry, ignore_errors=True)
                        removed.append(entry.name)
            if include_base and self.base_dir.is_dir():
                self._kill_wineserver(self.base_dir)
                _make_tree_writable(self.base_dir)
                shutil.rmtree(self.base_dir, ignore_errors=True)
                removed.append("wine-base")

        # Clean up orphaned .desktop launchers whose Wine prefix was just pruned
        apps_dir = Path.home() / ".local" / "share" / "applications"
        if removed and apps_dir.is_dir():
            for desk in apps_dir.glob("sidr-win-*.desktop"):
                with contextlib.suppress(OSError):
                    txt = desk.read_text(encoding="utf-8", errors="ignore")
                    if any(f"--prefix {rid}" in txt for rid in removed if rid != "wine-base"):
                        desk.unlink(missing_ok=True)

        after_bytes = self.total_disk_bytes()
        reclaimed_mb = round(max(0, before_bytes - after_bytes) / (1024 * 1024), 1)
        return {
            "ok": True,
            "removed": removed,
            "reclaimed_mb": reclaimed_mb,
            "total_mb": round(after_bytes / (1024 * 1024), 1),
            "limit_mb": round(self.disk_cap_bytes / (1024 * 1024)),
        }

    def get_status(self) -> dict[str, Any]:
        wine_bin = find_wine_bin()
        vk = detect_vulkan()
        dxvk = detect_dxvk_dirs()
        vkd3d = detect_vkd3d_dirs()
        mono = detect_mono_dirs()
        base_exists = (self.base_dir / "system.reg").is_file()
        base_bytes = (
            compute_dedup_tree_bytes([self.base_dir])[0] if self.base_dir.exists() else 0
        )
        total_bytes = self.total_disk_bytes()
        prefixes = self.list_prefixes()

        return {
            "ok": True,
            "wine_installed": wine_bin is not None,
            "wine_bin": wine_bin or "",
            "wineserver_bin": find_wineserver_bin() or "",
            "winetricks_installed": shutil.which("winetricks") is not None,
            "vulkan_available": bool(vk["available"]),
            "vulkan_icds": vk["icds"],
            "dxvk_available": bool(dxvk["available"]),
            "vkd3d_available": bool(vkd3d["available"]),
            "mono_available": bool(mono["available"]),
            "gecko_available": _has_system_gecko(),
            "dxvk_enabled": self.config.dxvk_enabled,
            "backend": (
                "dxvk"
                if (self.config.dxvk_enabled and vk["available"] and dxvk["available"])
                else "wined3d"
            ),
            "isolate_home": self.config.isolate_home,
            "auto_heal_enabled": self.config.auto_heal_enabled,
            "direct_msix_unpack": self.config.direct_msix_unpack,
            "auto_escalate_vm": self.config.auto_escalate_vm,
            "vm_profile": self.config.vm_profile,
            "binfmt_registered": is_binfmt_registered(),
            "binfmt_conf_exists": Path("/etc/binfmt.d/sidr-exe.conf").is_file(),
            "base_exists": base_exists,
            "base_path": str(self.base_dir),
            "base_mb": round(base_bytes / (1024 * 1024), 1),
            "total_bytes": total_bytes,
            "total_mb": round(total_bytes / (1024 * 1024), 1),
            "limit_mb": round(self.disk_cap_bytes / (1024 * 1024)),
            "prefixes": prefixes,
            "vm": self.vm_manager.get_status(requested_profile=self.config.vm_profile),
        }


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="hybrid-run",
        description="Sidr Zero-Idle-RAM native Windows (.exe) runner",
    )
    p.add_argument("--status", action="store_true", help="Print JSON Wine prefix and quota status")
    p.add_argument("--prune", nargs="?", const="__ALL__", default=None, metavar="ID",
                   help="Prune unused per-app prefixes (or a specific prefix ID)")
    p.add_argument(
        "--refresh",
        nargs="?",
        const="__ALL__",
        default=None,
        metavar="ID",
        help="Rebuild/refresh theme, HiDPI fonts, and Linux XDG links on existing prefixes",
    )
    p.add_argument(
        "--include-base",
        action="store_true",
        help="Also remove wine-base during --prune",
    )
    p.add_argument("--dxvk", dest="dxvk", action="store_const", const=True, default=None,
                   help="Force DXVK when Vulkan & DXVK DLLs are present")
    p.add_argument("--no-dxvk", dest="dxvk", action="store_const", const=False,
                   help="Force wined3d OpenGL backend")
    p.add_argument("--expose-home", action="store_true",
                   help="Disable Z:\\ and home folder isolation for this run")
    p.add_argument(
        "--no-heal",
        action="store_true",
        help="Suppress AI auto-heal event emission on failure",
    )
    p.add_argument(
        "--analyze",
        action="store_true",
        help="Run deterministic PE/installer/overlay static analysis and print JSON",
    )
    p.add_argument(
        "--force-wine",
        action="store_true",
        help="Bypass native Java fast-path for Launch4j/JAR wrappers",
    )
    p.add_argument(
        "--auto-verbs",
        action="store_true",
        help="Run winetricks verb pre-provisioning before launching",
    )
    p.add_argument(
        "--no-auto-launch",
        action="store_true",
        help="Do not auto-launch newly installed .exe after installer finishes",
    )
    p.add_argument(
        "--setup-runtimes",
        action="store_true",
        help="Pre-seed shared DXVK/VKD3D/vcrun2022/fonts into read-only wine-base",
    )
    p.add_argument(
        "--install-runtimes",
        nargs="?",
        const="all",
        default=None,
        metavar="LIST",
        help="Download & set up missing user-space Wine runtimes (dxvk, vkd3d, mono, or all)",
    )
    p.add_argument(
        "--yes-runtimes",
        action="store_true",
        help="Auto-accept runtime download prompts without interactive confirmation",
    )
    p.add_argument(
        "--no-runtime-prompt",
        action="store_true",
        help="Skip missing runtime download prompts before launching an .exe",
    )
    p.add_argument(
        "--extract",
        action="store_true",
        help="Extract installer (.exe/.msi) directly into prefix without running setup GUI",
    )
    p.add_argument("--prefix", default=None, help="Explicit prefix ID override")
    p.add_argument(
        "--engine",
        choices=["auto", "wine", "vm"],
        default="auto",
        help="Execution tier override (auto, wine, or Tier-2 vm)",
    )
    p.add_argument(
        "--profile",
        choices=["auto", "nano", "creative"],
        default=None,
        help="Tier-2 VM hardware scaling profile override",
    )
    p.add_argument(
        "--msix-unpack",
        action="store_true",
        help="Extract MSIX/AppX/AppInstaller package into a Tier-1 CoW prefix without a VM",
    )
    p.add_argument(
        "--vm-wake",
        action="store_true",
        help="Wake Tier-2 Seamless Windows VM from pre-warmed hot snapshot",
    )
    p.add_argument(
        "--vm-teardown",
        action="store_true",
        help="Tear down Tier-2 Seamless Windows VM immediately (0 MB idle RAM)",
    )
    p.add_argument(
        "--vm-scan",
        action="store_true",
        help="Scan VM Start Menu apps into sidr-win-vm-*.desktop launchers",
    )
    p.add_argument("exe", nargs="?", help="Path to Windows .exe executable")
    p.add_argument("app_args", nargs=argparse.REMAINDER, help="Arguments passed to the .exe")
    return p


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    mgr = WinePrefixManager()

    if args.status:
        print(json.dumps(mgr.get_status(), ensure_ascii=False))
        return 0

    if args.setup_runtimes:
        res = mgr.ensure_base_runtimes()
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if args.install_runtimes is not None:
        res = mgr.install_runtimes_cli(
            args.install_runtimes,
            auto_yes=bool(args.yes_runtimes),
        )
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if args.vm_wake:
        res = mgr.vm_manager.wake_vm(requested_profile=args.profile or mgr.config.vm_profile)
        print(json.dumps(res, ensure_ascii=False))
        return 0 if res.get("ok") else 1

    if args.vm_teardown:
        res = mgr.vm_manager.teardown_vm()
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if args.vm_scan:
        res = mgr.vm_manager.scan_installed_apps()
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if args.prune is not None:
        tid = None if args.prune == "__ALL__" else str(args.prune)
        res = mgr.prune_prefixes(target_id=tid, include_base=bool(args.include_base))
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if args.refresh is not None:
        tid = None if args.refresh == "__ALL__" else str(args.refresh)
        res = mgr.refresh_prefixes(target_id=tid)
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if not args.exe:
        parser.print_help()
        return 2

    if args.analyze:
        print(json.dumps(analyze_exe(Path(os.path.expanduser(args.exe))).to_dict(), indent=2))
        return 0

    if args.msix_unpack:
        target = Path(os.path.expanduser(args.exe))
        prefix_dir, _meta = mgr.provision_app_prefix(target, prefix_id=args.prefix)
        ures = unpack_msix_to_prefix(target, prefix_dir, max_bytes=mgr.disk_cap_bytes)
        print(json.dumps(ures.to_dict(), ensure_ascii=False))
        return 0 if ures.ok else 1

    res = mgr.run_exe(
        args.exe,
        args.app_args,
        prefix_id=args.prefix,
        dxvk=args.dxvk,
        isolate_home=False if args.expose_home else None,
        auto_heal=False if args.no_heal else None,
        force_wine=bool(args.force_wine),
        auto_verbs=True if args.auto_verbs else None,
        auto_launch_installed=not bool(args.no_auto_launch),
        engine=args.engine,
        vm_profile=args.profile,
        extract_only=bool(args.extract),
        runtime_prompt=False if args.no_runtime_prompt else None,
        yes_runtimes=bool(args.yes_runtimes),
    )
    if not res.get("ok") and res.get("error"):
        sys.stderr.write(f"[hybrid-run] {res['error']}\n")
    return int(res.get("exit_code", 1))


if __name__ == "__main__":
    sys.exit(main())
