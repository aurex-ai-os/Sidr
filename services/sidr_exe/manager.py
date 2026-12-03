"""Zero-idle-RAM Wine prefix manager, CoW provisioning, Z:\\ isolation, and 1024 MB quota."""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import json
import os
import re
import shlex
import shutil
import stat
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .analyzer import VERB_ESTIMATED_MB, ExeAnalysis, analyze_exe, extract_jar_overlay

DEFAULT_DISK_CAP_MB = 1024
BASE_DLL_OVERRIDES = "mscoree,mshtml,winemenubuilder.exe="
DXVK_DLL_OVERRIDES = "mscoree,mshtml,winemenubuilder.exe=;d3d9,d3d10core,d3d11,dxgi=n,b"
DXVK_DLL_NAMES = ("d3d9.dll", "d3d10core.dll", "d3d11.dll", "dxgi.dll")


SYSTEM_GECKO_DIRS = (
    Path("/usr/share/wine/gecko"),
    Path("/usr/share/wine-gecko"),
    Path("/opt/wine/gecko"),
)


def _has_system_gecko(gecko_dirs: tuple[Path, ...] = SYSTEM_GECKO_DIRS) -> bool:
    """Return True when Wine Gecko is preinstalled locally (never triggers download popup)."""
    for gecko_dir in gecko_dirs:
        try:
            if gecko_dir.is_dir() and any(gecko_dir.iterdir()):
                return True
        except OSError:
            continue
    return False


def _effective_dll_overrides(
    *, dxvk: bool = False, gecko_dirs: tuple[Path, ...] = SYSTEM_GECKO_DIRS
) -> str:
    """Return WINEDLLOVERRIDES, keeping mshtml disabled unless local Gecko exists."""
    overrides = DXVK_DLL_OVERRIDES if dxvk else BASE_DLL_OVERRIDES
    if _has_system_gecko(gecko_dirs):
        return overrides.replace(",mshtml,", ",")
    return overrides
USER_ISOLATE_DIRS = (
    "Desktop",
    "Documents",
    "Downloads",
    "Music",
    "Pictures",
    "Videos",
    "Templates",
)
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
        cap_int = max(128, min(DEFAULT_DISK_CAP_MB, cap_int))
        return ExeRuntimeConfig(
            dxvk_enabled=bool(exe_sec.get("dxvk_enabled", True)),
            isolate_home=bool(exe_sec.get("isolate_home", True)),
            auto_heal_enabled=bool(exe_sec.get("auto_heal_enabled", True)),
            disk_cap_mb=cap_int,
        )
    except Exception:
        return ExeRuntimeConfig()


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


def detect_dxvk_dirs() -> dict[str, str]:
    candidates = [
        Path.home() / ".local/share/sidr/dxvk",
        Path("/usr/share/dxvk"),
        Path("/usr/lib/dxvk"),
        Path("/usr/share/wine/dxvk"),
    ]
    x64_dir = ""
    x32_dir = ""
    for root in candidates:
        if not root.is_dir():
            continue
        for sub64 in ("x64", "lib64", "64"):
            p64 = root / sub64
            if (p64 / "d3d11.dll").is_file() or (p64 / "dxgi.dll").is_file():
                x64_dir = str(p64)
                break
        for sub32 in ("x32", "lib32", "32", "x86"):
            p32 = root / sub32
            if (p32 / "d3d11.dll").is_file() or (p32 / "dxgi.dll").is_file():
                x32_dir = str(p32)
                break
        if x64_dir or x32_dir:
            break
    return {"available": bool(x64_dir or x32_dir), "x64": x64_dir, "x32": x32_dir}  # type: ignore[dict-item]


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
    r"(^unins|uninstall|vc_redist|vcredist|dxsetup|ndp\d|dotnetfx|crashpad|update|setup)",
    re.IGNORECASE,
)


def _snapshot_drive_c_exes(prefix_dir: Path) -> set[Path]:
    drive_c = prefix_dir / "drive_c"
    if not drive_c.is_dir():
        return set()
    found: set[Path] = set()
    for dirpath, dirnames, filenames in os.walk(drive_c, followlinks=False):
        rel = Path(dirpath).relative_to(drive_c)
        rel_l = str(rel).lower()
        dirnames[:] = [
            d
            for d in dirnames
            if d.lower() not in ("windows", "installer", "temp", "tmp", "$recycle.bin")
        ]
        if rel_l.startswith("windows"):
            continue
        for fn in filenames:
            if fn.lower().endswith(".exe") and not _SKIP_INSTALLER_EXE_RE.search(fn):
                found.add(Path(dirpath) / fn)
    return found


def _pick_primary_installed_exe(new_exes: list[Path], installer_stem: str) -> Path | None:
    if not new_exes:
        return None
    clean_stem = re.sub(r"(setup|install|installer|x64|x86|\d+)", "", installer_stem.lower())
    clean_words = [w for w in re.split(r"[^a-z0-9]+", clean_stem) if len(w) >= 3]

    def score(p: Path) -> tuple[int, int, int]:
        p_low = str(p).lower()
        name_low = p.stem.lower()
        in_prog = 1 if ("program files" in p_low or "appdata/local/programs" in p_low) else 0
        name_match = 1 if any(w in name_low for w in clean_words) else 0
        try:
            sz = p.stat().st_size
        except OSError:
            sz = 0
        return (in_prog, name_match, sz)

    return max(new_exes, key=score)


def _hybrid_run_exec() -> str:
    local_bin = Path.home() / ".local" / "bin" / "hybrid-run"
    if local_bin.is_file():
        return str(local_bin)
    repo_bin = Path(__file__).resolve().parents[2] / "bin" / "hybrid-run"
    if repo_bin.is_file():
        return str(repo_bin)
    return "hybrid-run"


def generate_desktop_entry(
    app_name: str,
    app_slug: str,
    installed_exe: Path,
    prefix_id: str,
    *,
    applications_dir: Path | None = None,
) -> Path:
    """Create a Spotlight-indexed .desktop launcher for a Wine-installed Windows app."""
    apps_dir = applications_dir or (Path.home() / ".local" / "share" / "applications")
    apps_dir.mkdir(parents=True, exist_ok=True)
    safe_slug = re.sub(r"[^a-z0-9_-]+", "-", app_slug.lower()).strip("-") or "app"
    desktop_path = apps_dir / f"sidr-win-{safe_slug}.desktop"
    hrun = _hybrid_run_exec()
    exec_line = (
        f"{shlex.quote(hrun)} --prefix {shlex.quote(prefix_id)} "
        f"{shlex.quote(str(installed_exe))}"
    )
    content = (
        "[Desktop Entry]\n"
        "Type=Application\n"
        f"Name={app_name}\n"
        f"Exec={exec_line}\n"
        "Icon=application-x-executable\n"
        "Terminal=false\n"
        "Categories=Utility;\n"
        "Comment=Windows application managed by Sidr (0 MB idle RAM)\n"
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
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        dp = Path(dirpath)
        try:
            st = dp.lstat()
            if not stat.S_ISLNK(st.st_mode):
                os.chmod(dp, st.st_mode | stat.S_IWUSR | stat.S_IXUSR)
        except OSError:
            pass
        for fn in filenames:
            fp = dp / fn
            try:
                st = fp.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(fp, st.st_mode | stat.S_IWUSR)
            except OSError:
                pass
        for dn in dirnames:
            sub = dp / dn
            try:
                st = sub.lstat()
                if not stat.S_ISLNK(st.st_mode):
                    os.chmod(sub, st.st_mode | stat.S_IWUSR | stat.S_IXUSR)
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


def compute_dedup_tree_bytes(
    roots: list[Path],
    *,
    exclude_inodes: set[tuple[int, int]] | None = None,
) -> tuple[int, set[tuple[int, int]]]:
    """Return deduplicated allocated bytes (falling back to st_size for 0-block small files)."""
    seen: set[tuple[int, int]] = set(exclude_inodes) if exclude_inodes else set()
    total = 0
    for root in roots:
        if not root.exists():
            continue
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
        self.data_dir = (data_dir or (Path.home() / ".local" / "share" / "sidr")).expanduser()
        self.base_dir = self.data_dir / "wine-base"
        self.prefixes_dir = self.data_dir / "prefixes"
        self.config = load_exe_runtime_config(config_path)
        cap = disk_cap_mb if disk_cap_mb is not None else self.config.disk_cap_mb
        self.disk_cap_bytes = max(128, min(DEFAULT_DISK_CAP_MB, cap)) * 1024 * 1024

    def _base_env(
        self,
        prefix_dir: Path,
        *,
        dxvk: bool = False,
        extra_env: dict[str, str] | None = None,
    ) -> dict[str, str]:
        env = os.environ.copy()
        env["WINEPREFIX"] = str(prefix_dir)
        env["WINEDLLOVERRIDES"] = _effective_dll_overrides(dxvk=dxvk)
        env.setdefault("WINEDEBUG", "-all")
        env["WINEARCH"] = env.get("WINEARCH", "win64")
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

    def _wait_wineserver(self, prefix_dir: Path) -> None:
        wserver = find_wineserver_bin()
        if not wserver or not prefix_dir.exists():
            return
        env = self._base_env(prefix_dir)
        with contextlib.suppress(Exception):
            subprocess.run(
                [wserver, "-w"],
                env=env,
                capture_output=True,
                timeout=8.0,
                check=False,
            )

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
        font_version = "2"
        if marker.is_file():
            with contextlib.suppress(OSError):
                if marker.read_text(encoding="utf-8", errors="ignore").strip() == font_version:
                    return

        fonts_dir.mkdir(parents=True, exist_ok=True)
        with contextlib.suppress(OSError):
            os.chmod(fonts_dir, 0o755)

        def link_font(src: Path, dest_name: str | None = None) -> Path | None:
            if not src.is_file():
                return None
            dst = fonts_dir / (dest_name or src.name)
            if dst.exists() or dst.is_symlink():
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
                        if (
                            fp.suffix.lower() in (".ttf", ".ttc", ".otf")
                            and fp.name not in available_fonts
                        ):
                            available_fonts[fp.name] = fp

        def find_font(*filenames: str) -> Path | None:
            for name in filenames:
                if name in available_fonts:
                    return available_fonts[name]
                p = Path(name)
                if p.is_absolute() and p.is_file():
                    return p
            return None

        font_aliases: list[tuple[str, tuple[str, ...]]] = [
            ("arial.ttf", ("LiberationSans-Regular.ttf", "DejaVuSans.ttf")),
            ("arialbd.ttf", ("LiberationSans-Bold.ttf", "DejaVuSans-Bold.ttf")),
            ("ariali.ttf", ("LiberationSans-Italic.ttf",)),
            ("arialbi.ttf", ("LiberationSans-BoldItalic.ttf",)),
            ("times.ttf", ("LiberationSerif-Regular.ttf", "DejaVuSerif.ttf")),
            ("timesbd.ttf", ("LiberationSerif-Bold.ttf", "DejaVuSerif-Bold.ttf")),
            ("cour.ttf", ("LiberationMono-Regular.ttf", "DejaVuSansMono.ttf")),
            ("courbd.ttf", ("LiberationMono-Bold.ttf", "DejaVuSansMono-Bold.ttf")),
            ("segoeui.ttf", ("NotoSans-Regular.ttf", "DejaVuSans.ttf")),
            ("segoeuib.ttf", ("NotoSans-Bold.ttf", "DejaVuSans-Bold.ttf")),
            ("seguisym.ttf", ("NotoSansSymbols2-Regular.ttf", "NotoSansSymbols-Regular.ttf")),
            ("segmdl2.ttf", ("NotoSansSymbols2-Regular.ttf", "NotoSansSymbols-Regular.ttf")),
            ("verdana.ttf", ("DejaVuSans.ttf", "NotoSans-Regular.ttf")),
            ("verdanab.ttf", ("DejaVuSans-Bold.ttf", "NotoSans-Bold.ttf")),
            ("calibri.ttf", ("LiberationSans-Regular.ttf", "NotoSans-Regular.ttf")),
            ("calibrib.ttf", ("LiberationSans-Bold.ttf", "NotoSans-Bold.ttf")),
        ]
        for alias, candidates in font_aliases:
            found = find_font(*candidates)
            if found is not None:
                link_font(found, alias)
                link_font(found)

        fallback_fonts: list[tuple[str, str]] = [
            ("DejaVuSans.ttf", "DejaVu Sans"),
            ("NotoSans-Regular.ttf", "Noto Sans"),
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
                reg_txt = sys_reg.read_text(encoding="utf-8", errors="ignore")
                if f'"SidrFontLink"="{font_version}"' not in reg_txt:
                    sys_link_block = ""
                    if linked_fallbacks:
                        sys_link_items = "\\0".join(linked_fallbacks)
                        sys_link_line = f'"{{face}}"=str(7):"{sys_link_items}\\0"\n'
                        target_faces = (
                            "Arial",
                            "Liberation Sans",
                            "Tahoma",
                            "DejaVu Sans",
                            "Noto Sans",
                            "Times New Roman",
                            "Courier New",
                        )
                        entries = "".join(
                            sys_link_line.format(face=face) for face in target_faces
                        )
                        sys_link_block = (
                            "\n[Software\\\\Microsoft\\\\Windows NT\\\\"
                            "CurrentVersion\\\\FontLink\\\\SystemLink]\n"
                            f"{entries}"
                        )
                    reg_patch = (
                        "\n[Software\\\\Microsoft\\\\Windows NT\\\\"
                        "CurrentVersion\\\\FontSubstitutes]\n"
                        f'"SidrFontLink"="{font_version}"\n'
                        '"Segoe UI"="Arial"\n'
                        '"Calibri"="Arial"\n'
                        '"Verdana"="Arial"\n'
                        '"Microsoft Sans Serif"="Tahoma"\n'
                        '"MS Shell Dlg"="Tahoma"\n'
                        '"MS Shell Dlg 2"="Tahoma"\n'
                        f"{sys_link_block}"
                    )
                    os.chmod(sys_reg, 0o644)
                    sys_reg.write_text(reg_txt + reg_patch, encoding="utf-8")

        with contextlib.suppress(OSError):
            marker.write_text(f"{font_version}\n", encoding="utf-8")

    def total_disk_bytes(self) -> int:
        total, _ = compute_dedup_tree_bytes([self.base_dir, self.prefixes_dir])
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
        items: list[dict[str, Any]] = []
        for entry in sorted(self.prefixes_dir.iterdir()):
            if not entry.is_dir():
                continue
            meta = self._read_prefix_meta(entry)
            apparent_bytes, _ = compute_dedup_tree_bytes([entry])
            unique_bytes, _ = compute_dedup_tree_bytes([entry], exclude_inodes=base_inodes)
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

    def ensure_base_prefix(self) -> Path:
        if (self.base_dir / "system.reg").is_file() and (self.base_dir / "drive_c").is_dir():
            return self.base_dir

        wine_bin = find_wine_bin()
        if not wine_bin:
            raise WineMissingError(
                "Wine is not installed. Install wine (e.g. 'sudo pacman -S wine') to run .exe."
            )

        self.base_dir.parent.mkdir(parents=True, exist_ok=True)
        if self.base_dir.exists():
            _make_tree_writable(self.base_dir)

        wineboot = shutil.which("wineboot")
        init_cmd = [wineboot, "--init"] if wineboot else [wine_bin, "wineboot", "--init"]
        env = self._base_env(self.base_dir, dxvk=False)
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
            self._wait_wineserver(self.base_dir)
            if res.returncode != 0 and not (self.base_dir / "system.reg").is_file():
                raise RuntimeError(f"wineboot --init failed: {res.stderr.strip()}")
        finally:
            self._kill_wineserver(self.base_dir)

        self.strip_prefix_bloat(self.base_dir)
        self.isolate_prefix_home(self.base_dir)
        self.provision_fonts(self.base_dir)
        _make_tree_readonly(self.base_dir)
        return self.base_dir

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

    def _apply_dxvk(self, prefix_dir: Path, enabled: bool) -> bool:
        if not enabled:
            return False
        vk = detect_vulkan()
        dxvk = detect_dxvk_dirs()
        if not vk["available"] or not dxvk["available"]:
            return False

        sys32 = prefix_dir / "drive_c" / "windows" / "system32"
        syswow = prefix_dir / "drive_c" / "windows" / "syswow64"
        installed_any = False

        for target_dir, src_str in ((sys32, dxvk["x64"]), (syswow, dxvk["x32"])):
            if not src_str or not target_dir.is_dir():
                continue
            src_dir = Path(src_str)
            for dll in DXVK_DLL_NAMES:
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
        dxvk: bool | None = None,
        isolate_home: bool | None = None,
    ) -> tuple[Path, dict[str, Any]]:
        self.ensure_base_prefix()
        app_id = prefix_id or slugify_app_id(exe_path)
        prefix_dir = self.prefixes_dir / app_id
        use_dxvk = self.config.dxvk_enabled if dxvk is None else dxvk
        use_iso = self.config.isolate_home if isolate_home is None else isolate_home

        created_new = not prefix_dir.exists()
        if created_new:
            # Ensure we have room before creating a new CoW prefix
            self.enforce_disk_ceiling(reserve_bytes=4 * 1024 * 1024)
            cow_mode = self._copy_cow_prefix(self.base_dir, prefix_dir)
        else:
            cow_mode = "existing"

        if use_iso and created_new:
            self.isolate_prefix_home(prefix_dir)

        self.provision_fonts(prefix_dir)

        dxvk_active = self._apply_dxvk(prefix_dir, use_dxvk) if created_new else bool(
            self._read_prefix_meta(prefix_dir).get("dxvk", False)
        )
        now = time.time()
        meta_file = prefix_dir / META_FILENAME
        prev_meta = self._read_prefix_meta(prefix_dir) if meta_file.is_file() else {}
        meta = {
            "id": app_id,
            "name": exe_path.stem or app_id,
            "exe_path": str(exe_path),
            "created_at": float(prev_meta.get("created_at") or now),
            "last_used": now,
            "dxvk": dxvk_active,
            "isolated_home": use_iso,
            "cow_mode": cow_mode,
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
        allow_heavy_prompt: bool = True,
    ) -> list[str]:
        """Auto-install required winetricks verbs deterministically within disk cap."""
        installed: list[str] = list(meta.get("installed_verbs") or [])
        needed = [
            v for v in analysis.winetricks_verbs if v != "dxvk" and v not in installed
        ]
        if not needed:
            return []

        wtricks = shutil.which("winetricks")
        if not wtricks:
            return []

        applied: list[str] = []
        env = self._base_env(prefix_dir, dxvk=bool(meta.get("dxvk", False)))
        env["DISPLAY"] = env.get("DISPLAY", "")

        for verb in needed:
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
        auto_verbs: bool = False,
        auto_launch_installed: bool = True,
        _post_install_scan: bool = True,
    ) -> dict[str, Any]:
        target = Path(os.path.expanduser(str(exe_path)))
        if not target.is_file():
            return {"ok": False, "exit_code": 2, "error": f"Executable not found: {target}"}

        analysis = analyze_exe(target)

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

        use_iso = self.config.isolate_home if isolate_home is None else isolate_home
        use_heal = self.config.auto_heal_enabled if auto_heal is None else auto_heal
        eff_dxvk = True if (dxvk is None and analysis.needs_dxvk) else dxvk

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
                dxvk=eff_dxvk,
                isolate_home=use_iso,
            )
            if auto_verbs:
                self._provision_verbs(prefix_dir, meta, analysis)
        except DiskCeilingExceededError as exc:
            if use_heal:
                self._emit_heal(str(target), 28, str(exc), wine_installed=True, disk_over_cap=True)
            return {"ok": False, "exit_code": 28, "error": str(exc)}
        except Exception as exc:
            if use_heal:
                self._emit_heal(str(target), 1, str(exc), wine_installed=True)
            return {"ok": False, "exit_code": 1, "error": str(exc)}

        pre_exes = _snapshot_drive_c_exes(prefix_dir) if _post_install_scan else set()
        wine_target = self._prepare_launch_target(prefix_dir, target, isolate_home=use_iso)
        env = self._base_env(prefix_dir, dxvk=bool(meta.get("dxvk", False)))
        if analysis.installer_type == "msi":
            cmd = [wine_bin, "msiexec", "/i", wine_target, *(app_args or [])]
        else:
            cmd = [wine_bin, wine_target, *(app_args or [])]

        stderr_tail = ""
        exit_code = 1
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
            self._wait_wineserver(prefix_dir)
        finally:
            self._kill_wineserver(prefix_dir)

        installed_exe_str = ""
        desktop_file_str = ""
        if exit_code == 0 and _post_install_scan:
            post_exes = _snapshot_drive_c_exes(prefix_dir)
            new_exes = sorted(post_exes - pre_exes)
            primary_exe = _pick_primary_installed_exe(new_exes, target.stem)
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
                if auto_launch_installed:
                    self.run_exe(
                        primary_exe,
                        prefix_id=str(meta["id"]),
                        dxvk=eff_dxvk,
                        isolate_home=use_iso,
                        auto_heal=use_heal,
                        force_wine=force_wine,
                        _post_install_scan=False,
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
            "dxvk_enabled": self.config.dxvk_enabled,
            "backend": (
                "dxvk"
                if (self.config.dxvk_enabled and vk["available"] and dxvk["available"])
                else "wined3d"
            ),
            "isolate_home": self.config.isolate_home,
            "auto_heal_enabled": self.config.auto_heal_enabled,
            "binfmt_registered": is_binfmt_registered(),
            "binfmt_conf_exists": Path("/etc/binfmt.d/sidr-exe.conf").is_file(),
            "base_exists": base_exists,
            "base_path": str(self.base_dir),
            "base_mb": round(base_bytes / (1024 * 1024), 1),
            "total_bytes": total_bytes,
            "total_mb": round(total_bytes / (1024 * 1024), 1),
            "limit_mb": round(self.disk_cap_bytes / (1024 * 1024)),
            "prefixes": prefixes,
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
    p.add_argument("--prefix", default=None, help="Explicit prefix ID override")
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

    if args.prune is not None:
        tid = None if args.prune == "__ALL__" else str(args.prune)
        res = mgr.prune_prefixes(target_id=tid, include_base=bool(args.include_base))
        print(json.dumps(res, ensure_ascii=False))
        return 0

    if not args.exe:
        parser.print_help()
        return 2

    if args.analyze:
        print(json.dumps(analyze_exe(Path(os.path.expanduser(args.exe))).to_dict(), indent=2))
        return 0

    res = mgr.run_exe(
        args.exe,
        args.app_args,
        prefix_id=args.prefix,
        dxvk=args.dxvk,
        isolate_home=False if args.expose_home else None,
        auto_heal=False if args.no_heal else None,
        force_wine=bool(args.force_wine),
        auto_verbs=bool(args.auto_verbs),
        auto_launch_installed=not bool(args.no_auto_launch),
    )
    if not res.get("ok") and res.get("error"):
        sys.stderr.write(f"[hybrid-run] {res['error']}\n")
    return int(res.get("exit_code", 1))


if __name__ == "__main__":
    sys.exit(main())
