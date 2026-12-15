"""Unified Sidr Store catalog, live multi-engine search, and installed library aggregation."""

from __future__ import annotations

import contextlib
import functools
import gzip
import json
import platform
import re
import shutil
import subprocess
import xml.etree.ElementTree as ET
from collections.abc import Callable
from pathlib import Path
from typing import Any

from sidr_ai.webapp import BARE_NAME_ALIASES, list_webapps, normalize_url, slugify
from sidr_exe.manager import WinePrefixManager

FEATURED_CATALOG_PATH = Path(__file__).resolve().parent / "data" / "featured_catalog.json"

ENGINE_BADGES: dict[str, str] = {
    "native_linux": "Native Linux",
    "windows_tier1": "Windows · Tier 1",
    "windows_msix": "Windows · MSIX",
    "windows_vm": "Windows · VM",
    "webapp": "Web App",
}

CommandRunner = Callable[..., subprocess.CompletedProcess[str]]


def _default_runner(
    cmd: list[str],
    *,
    timeout: float = 4.0,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


def load_featured_catalog(catalog_path: Path | None = None) -> list[dict[str, Any]]:
    """Load the deterministic featured Bento catalog."""
    src = catalog_path or FEATURED_CATALOG_PATH
    if not src.is_file():
        return []
    try:
        raw = json.loads(src.read_text(encoding="utf-8"))
        if not isinstance(raw, list):
            return []
        items: list[dict[str, Any]] = []
        for entry in raw:
            if not isinstance(entry, dict) or not entry.get("id"):
                continue
            item = dict(entry)
            eng = str(item.get("engine") or "native_linux")
            item.setdefault("engine_badge", ENGINE_BADGES.get(eng, "Native Linux"))
            item.setdefault("disk_mb", 0)
            item.setdefault("ram_mb", 0)
            item.setdefault("featured", False)
            item.setdefault("installed", False)
            items.append(item)
        return items
    except Exception:
        return []


def _engine_matches(item_engine: str, filter_engine: str) -> bool:
    fe = (filter_engine or "all").strip().lower()
    if fe in ("", "all", "home"):
        return True
    if fe == "windows":
        return item_engine.startswith("windows")
    if fe in ("linux", "native", "native_linux"):
        return item_engine == "native_linux"
    if fe in ("web", "webapp", "webapps"):
        return item_engine == "webapp"
    return item_engine == fe


def filter_catalog(
    items: list[dict[str, Any]],
    *,
    query: str = "",
    category: str = "all",
    engine: str = "all",
) -> list[dict[str, Any]]:
    """Filter catalog items by query substring, category, and engine bucket."""
    q = query.strip().lower()
    cat = (category or "all").strip().lower()
    out: list[dict[str, Any]] = []
    for item in items:
        if not _engine_matches(str(item.get("engine") or ""), engine):
            continue
        if cat not in ("", "all") and str(item.get("category") or "").lower() != cat:
            continue
        if q:
            hay = " ".join(
                [
                    str(item.get("id") or ""),
                    str(item.get("name") or ""),
                    str(item.get("summary") or ""),
                    str(item.get("category") or ""),
                    str(item.get("package_id") or ""),
                    str(item.get("engine_badge") or ""),
                ]
            ).lower()
            if q not in hay:
                continue
        out.append(dict(item))
    return out


def search_native_linux(
    query: str,
    *,
    limit: int = 250,
    runner: CommandRunner = _default_runner,
    which_fn: Callable[[str], str | None] = shutil.which,
) -> list[dict[str, Any]]:
    """Search native Linux packages via paru/yay/pacman and Flatpak."""
    q = query.strip()
    if len(q) < 2:
        return []
    results: list[dict[str, Any]] = []
    seen: set[str] = set()

    pkg_mgr = next((m for m in ("paru", "yay", "pacman") if which_fn(m)), None)
    if pkg_mgr:
        with contextlib.suppress(Exception):
            res = runner([pkg_mgr, "-Ss", q], timeout=4.0)
            if res.returncode == 0 and res.stdout:
                lines = res.stdout.splitlines()
                idx = 0
                while idx < len(lines) and len(results) < limit:
                    head = lines[idx].strip()
                    if "/" in head and not lines[idx].startswith(" "):
                        repo_pkg = head.split()[0]
                        pkg_name = repo_pkg.split("/", 1)[-1]
                        repo = repo_pkg.split("/", 1)[0]
                        desc = (
                            lines[idx + 1].strip()
                            if idx + 1 < len(lines) and lines[idx + 1].startswith(" ")
                            else f"{repo} package"
                        )
                        is_installed = "[installed" in head.lower()
                        if pkg_name not in seen:
                            seen.add(pkg_name)
                            metadata = _appstream_metadata(pkg_name)
                            category = metadata.get("category") or _guess_category(pkg_name, desc)
                            results.append(
                                {
                                    "id": f"pkg-{slugify(pkg_name)}",
                                    "name": pkg_name,
                                    "summary": desc[:110],
                                    "description": f"{repo}/{pkg_name} — {desc}",
                                    "category": category,
                                    "engine": "native_linux",
                                    "engine_badge": "Native Linux",
                                    "source": "aur" if repo == "aur" else "pacman",
                                    "package_id": pkg_name,
                                    "launch_cmd": pkg_name,
                                    "disk_mb": 64,
                                    "ram_mb": 0,
                                    "featured": False,
                                    "hero_color": "#89B4FA",
                                    "icon": metadata.get("icon") or _find_app_icon(pkg_name),
                                    "installed": is_installed,
                                }
                            )
                        idx += 2
                        continue
                    idx += 1

    if which_fn("flatpak") and len(results) < limit:
        with contextlib.suppress(Exception):
            res = runner(
                ["flatpak", "search", "--columns=name,description,application,remotes", q],
                timeout=4.0,
            )
            if res.returncode == 0 and res.stdout:
                for line in res.stdout.splitlines():
                    parts = [p.strip() for p in line.split("\t")]
                    if len(parts) < 3:
                        continue
                    fname, fdesc, app_id = parts[0], parts[1], parts[2]
                    remote = parts[3].split(",")[0].strip() if len(parts) > 3 else "flathub"
                    if not app_id or app_id in seen:
                        continue
                    seen.add(app_id)
                    results.append(
                        {
                            "id": f"flatpak-{slugify(app_id)}",
                            "name": fname or app_id,
                            "summary": (fdesc or "Flatpak application")[:110],
                            "description": fdesc or f"Flatpak ({app_id})",
                            "category": _guess_category(fname or app_id, fdesc or ""),
                            "engine": "native_linux",
                            "engine_badge": "Native Linux",
                            "source": "flatpak",
                            "remote": remote or "flathub",
                            "package_id": app_id,
                            "launch_cmd": f"flatpak run {app_id}",
                            "disk_mb": 180,
                            "ram_mb": 0,
                            "featured": False,
                            "hero_color": "#94E2D5",
                            "icon": _find_app_icon(app_id),
                            "installed": False,
                        }
                    )
                    if len(results) >= limit:
                        break
    return results


def _guess_category(name: str, summary: str) -> str:
    text = f"{name} {summary}".lower()
    for category, terms in (
        ("Graphics", ("image", "photo", "graphics", "paint", "design", "drawing")),
        ("Development", ("editor", "ide", "code", "compiler", "programming", "git")),
        ("Media", ("video", "audio", "music", "player", "stream", "camera")),
        ("Internet", ("browser", "web", "mail", "chat", "messenger", "network")),
        ("Office", ("office", "document", "spreadsheet", "presentation", "calendar")),
        ("Games", ("game", "gaming", "steam")),
        ("Education", ("education", "learn", "course", "science")),
    ):
        if any(term in text for term in terms):
            return category
    return "Utilities"


@functools.lru_cache(maxsize=1)
def _desktop_icon_index() -> dict[str, str]:
    index: dict[str, str] = {}
    roots = (Path("/usr/share/applications"), Path.home() / ".local/share/applications")
    for root in roots:
        if not root.is_dir():
            continue
        for desktop in root.glob("*.desktop"):
            try:
                content = desktop.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            match = re.search(r"(?m)^Icon=(.+)$", content)
            if not match:
                continue
            icon = match.group(1).strip()
            index[desktop.stem.lower()] = icon
            name_match = re.search(r"(?m)^Name=(.+)$", content)
            if name_match:
                index[slugify(name_match.group(1)).lower()] = icon
    return index


@functools.lru_cache(maxsize=1)
def _flatpak_icon_index() -> dict[str, str]:
    home = Path.home()
    flatpak_roots = (
        Path("/var/lib/flatpak/appstream"),
        home / ".local/share/flatpak/appstream",
    )
    arch = {"x86_64": "x86_64", "aarch64": "aarch64"}.get(platform.machine(), platform.machine())
    index: dict[str, str] = {}
    for root in flatpak_roots:
        with contextlib.suppress(OSError):
            for candidate in root.glob(f"*/{arch}/active/icons/*/*"):
                if (
                    candidate.suffix.lower() in {".png", ".svg", ".jpg", ".jpeg"}
                    and candidate.is_file()
                ):
                    index.setdefault(candidate.stem.lower(), str(candidate))
    return index


@functools.lru_cache(maxsize=1)
def _appstream_index() -> dict[str, dict[str, str]]:
    """Index cached AppStream app metadata supplied by the distribution."""
    xml_root = Path("/usr/share/swcatalog/xml")
    catalogs = sorted(xml_root.glob("*.xml.gz"))
    signature = []
    for catalog in catalogs:
        with contextlib.suppress(OSError):
            stat = catalog.stat()
            signature.append([catalog.name, stat.st_mtime_ns, stat.st_size])
    cache_path = Path.home() / ".cache/sidr/store/appstream-index.json"
    try:
        cached = json.loads(cache_path.read_text(encoding="utf-8"))
        if cached.get("signature") == signature and isinstance(cached.get("index"), dict):
            return cached["index"]
    except (OSError, ValueError, AttributeError):
        pass

    index: dict[str, dict[str, str]] = {}
    category_names = {
        "AudioVideo": "Media",
        "Graphics": "Graphics",
        "Photography": "Graphics",
        "Development": "Development",
        "IDE": "Development",
        "Office": "Office",
        "Game": "Games",
        "Network": "Internet",
        "WebBrowser": "Internet",
        "Education": "Education",
        "Utility": "Utilities",
        "System": "System",
    }
    for catalog in catalogs:
        try:
            with gzip.open(catalog, "rb") as stream:
                root = ET.parse(stream).getroot()
        except (OSError, ET.ParseError):
            continue
        origin = str(root.get("origin") or catalog.stem)
        for component in root.findall("component"):
            pkg = (component.findtext("pkgname") or "").strip().lower()
            app_id = (component.findtext("id") or "").strip().lower()
            categories = [node.text or "" for node in component.findall("./categories/category")]
            category = next(
                (category_names[value] for value in categories if value in category_names), ""
            )
            icon_value = ""
            cached_icon = component.find("icon[@type='cached']")
            if cached_icon is not None and cached_icon.text:
                filename = cached_icon.text.strip()
                for size in ("128x128", "64x64", "48x48"):
                    candidate = Path("/usr/share/swcatalog/icons") / origin / size / filename
                    if candidate.is_file():
                        icon_value = str(candidate)
                        break
            icon_value = icon_value or (component.findtext("icon[@type='stock']") or "").strip()
            entry = {
                "id": app_id,
                "package_id": pkg,
                "engine": "native_linux",
                "source": "pacman",
                "name": (component.findtext("name") or "").strip(),
                "summary": (component.findtext("summary") or "").strip(),
                "category": category,
                "icon": icon_value,
            }
            if pkg:
                index.setdefault(pkg, entry)
            if app_id:
                index.setdefault(app_id, entry)
    with contextlib.suppress(OSError):
        cache_path.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = cache_path.with_suffix(".tmp")
        tmp_path.write_text(
            json.dumps({"signature": signature, "index": index}, ensure_ascii=False),
            encoding="utf-8",
        )
        tmp_path.replace(cache_path)
    return index


def _appstream_metadata(app_id: str) -> dict[str, str]:
    return _appstream_index().get(app_id.lower(), {})


@functools.lru_cache(maxsize=4096)
def _find_app_icon(app_id: str) -> str:
    """Find a cached app icon or return a desktop theme icon fallback."""
    key = app_id.lower()
    return _flatpak_icon_index().get(key) or _desktop_icon_index().get(key) or app_id


def list_native_linux(
    *,
    runner: CommandRunner = _default_runner,
    which_fn: Callable[[str], str | None] = shutil.which,
) -> list[dict[str, Any]]:
    """Enumerate packages from enabled pacman repositories and configured Flatpak remotes."""
    results: list[dict[str, Any]] = []
    if which_fn("pacman"):
        with contextlib.suppress(Exception):
            res = runner(["pacman", "-Sl"], timeout=30.0)
            if res.returncode == 0:
                for line in res.stdout.splitlines():
                    parts = line.split()
                    if len(parts) < 2:
                        continue
                    repo, pkg = parts[:2]
                    installed = "[installed" in line
                    metadata = _appstream_metadata(pkg)
                    results.append(
                        {
                            "id": f"pkg-{slugify(pkg)}",
                            "name": metadata.get("name") or pkg,
                            "summary": metadata.get("summary") or f"{repo} repository package",
                            "description": f"{repo}/{pkg}",
                            "category": metadata.get("category")
                            or _guess_category(pkg, metadata.get("summary", "")),
                            "engine": "native_linux",
                            "engine_badge": "Native Linux",
                            "source": "pacman",
                            "repository": repo,
                            "package_id": pkg,
                            "launch_cmd": pkg,
                            "disk_mb": 0,
                            "ram_mb": 0,
                            "featured": False,
                            "hero_color": "#89B4FA",
                            "icon": metadata.get("icon") or _find_app_icon(pkg),
                            "installed": installed,
                        }
                    )
    if which_fn("flatpak"):
        with contextlib.suppress(Exception):
            res = runner(
                ["flatpak", "remote-ls", "--app", "--columns=origin,application,name,description"],
                timeout=30.0,
            )
            if res.returncode == 0:
                for line in res.stdout.splitlines():
                    parts = [p.strip() for p in line.split("\t")]
                    if len(parts) < 3 or not parts[1]:
                        continue
                    remote, app_id, name = parts[:3]
                    summary = parts[3] if len(parts) > 3 else "Flatpak application"
                    results.append(
                        {
                            "id": f"flatpak-{slugify(app_id)}",
                            "name": name or app_id,
                            "summary": summary[:160],
                            "description": summary or f"Flatpak ({app_id})",
                            "category": _guess_category(name or app_id, summary),
                            "engine": "native_linux",
                            "engine_badge": "Native Linux",
                            "source": "flatpak",
                            "remote": remote or "flathub",
                            "package_id": app_id,
                            "launch_cmd": f"flatpak run {app_id}",
                            "disk_mb": 0,
                            "ram_mb": 0,
                            "featured": False,
                            "hero_color": "#94E2D5",
                            "icon": _find_app_icon(app_id),
                            "installed": False,
                        }
                    )
    return results


def search_windows_local(
    query: str,
    *,
    home_dir: Path | None = None,
    data_dir: Path | None = None,
) -> list[dict[str, Any]]:
    """Search provisioned Wine prefixes and local .exe/.msix binaries in ~/Downloads."""
    q = query.strip().lower()
    home = (home_dir or Path.home()).expanduser()
    mgr = WinePrefixManager(data_dir=data_dir)
    out: list[dict[str, Any]] = []
    seen_paths: set[str] = set()

    for pfx in mgr.list_prefixes():
        name = str(pfx.get("name") or pfx.get("id") or "")
        exe_p = str(pfx.get("exe_path") or "")
        if q and q not in name.lower() and q not in exe_p.lower():
            continue
        seen_paths.add(exe_p)
        out.append(
            {
                "id": f"win-pfx-{pfx['id']}",
                "name": name,
                "summary": f"Installed Tier-1 Wine prefix ({pfx.get('unique_mb', 0)} MB unique)",
                "description": f"Executable: {exe_p}\nPrefix: {pfx['path']}",
                "category": "Utilities",
                "engine": "windows_tier1",
                "engine_badge": "Windows · Tier 1",
                "source": "hybrid-run",
                "package_id": exe_p or str(pfx["id"]),
                "prefix_id": str(pfx["id"]),
                "launch_cmd": f"hybrid-run --prefix {pfx['id']} {exe_p}",
                "disk_mb": float(pfx.get("unique_mb") or 0),
                "ram_mb": 0,
                "featured": False,
                "hero_color": "#94E2D5",
                "icon": "application-x-ms-dos-executable",
                "installed": True,
            }
        )

    dl_dir = home / "Downloads"
    if dl_dir.is_dir():
        for ext in ("*.exe", "*.msi", "*.msix", "*.msixbundle", "*.appinstaller"):
            for fp in sorted(dl_dir.glob(ext))[:20]:
                sp = str(fp)
                if sp in seen_paths:
                    continue
                if q and q not in fp.name.lower():
                    continue
                suf = fp.suffix.lower()
                is_msix = suf in (".msix", ".msixbundle", ".appinstaller")
                out.append(
                    {
                        "id": f"win-dl-{slugify(fp.stem)}",
                        "name": fp.name,
                        "summary": f"Local Windows installer in ~/Downloads ({suf})",
                        "description": f"Path: {sp}",
                        "category": "Utilities",
                        "engine": "windows_msix" if is_msix else "windows_tier1",
                        "engine_badge": "Windows · MSIX" if is_msix else "Windows · Tier 1",
                        "source": "msix" if is_msix else "hybrid-run",
                        "package_id": sp,
                        "launch_cmd": f"hybrid-run {sp}",
                        "disk_mb": round(fp.stat().st_size / (1024 * 1024), 1),
                        "ram_mb": 0,
                        "featured": False,
                        "hero_color": "#A6E3A1" if is_msix else "#89B4FA",
                        "icon": "application-x-ms-dos-executable",
                        "installed": False,
                    }
                )
    return out


def search_webapps_catalog(query: str, *, home_dir: Path | None = None) -> list[dict[str, Any]]:
    """Return matching bare-name Web App aliases or dynamic URL-to-WebApp install entries."""
    q = query.strip()
    ql = q.lower()
    installed = {w["slug"]: w for w in list_webapps(home_dir=home_dir)}
    items: list[dict[str, Any]] = []
    seen_slugs: set[str] = set()

    for key, (title, url) in BARE_NAME_ALIASES.items():
        if ql and ql not in key and ql not in title.lower() and ql not in url.lower():
            continue
        sl = slugify(title)
        if sl in seen_slugs:
            continue
        seen_slugs.add(sl)
        inst = installed.get(sl)
        items.append(
            {
                "id": f"{sl}-web",
                "name": title,
                "summary": f"Install {url} as a zero-idle-RAM desktop Web App",
                "description": f"URL: {url}\nLaunches chromeless via sidr-launch-webapp.",
                "category": "Web",
                "engine": "webapp",
                "engine_badge": "Web App",
                "source": "webapp",
                "package_id": url,
                "slug": sl,
                "launch_cmd": f"sidr-launch-webapp {url} --slug {sl}",
                "disk_mb": 1,
                "ram_mb": 0,
                "featured": False,
                "hero_color": "#CBA6F7",
                "icon": inst["icon"] if inst else sl,
                "installed": inst is not None,
            }
        )

    # Dynamic URL or domain install candidate (e.g. "linear.app" or "https://example.org")
    if q and ("." in q or "://" in q) and " " not in q:
        with contextlib.suppress(ValueError):
            url, title = normalize_url(q)
            sl = slugify(title)
            if sl not in seen_slugs:
                inst = installed.get(sl)
                items.insert(
                    0,
                    {
                        "id": f"webapp-{sl}",
                        "name": title,
                        "summary": f"Install {url} as Desktop Web App",
                        "description": (
                            f"URL: {url}\nCached icon + StartupWMClass=sidr-webapp-{sl}."
                        ),
                        "category": "Web",
                        "engine": "webapp",
                        "engine_badge": "Web App",
                        "source": "webapp",
                        "package_id": url,
                        "slug": sl,
                        "launch_cmd": f"sidr-launch-webapp {url} --slug {sl}",
                        "disk_mb": 1,
                        "ram_mb": 0,
                        "featured": False,
                        "hero_color": "#89B4FA",
                        "icon": inst["icon"] if inst else sl,
                        "installed": inst is not None,
                    },
                )
    return items


def _read_vm_desktop_apps(home_dir: Path) -> list[dict[str, Any]]:
    apps_dir = home_dir / ".local" / "share" / "applications"
    if not apps_dir.is_dir():
        return []
    out: list[dict[str, Any]] = []
    for desk in sorted(apps_dir.glob("sidr-win-vm-*.desktop")):
        kv: dict[str, str] = {}
        with contextlib.suppress(OSError):
            for line in desk.read_text(encoding="utf-8", errors="ignore").splitlines():
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    kv[k.strip()] = v.strip()
        name = kv.get("Name") or desk.stem.removeprefix("sidr-win-vm-")
        slug = desk.stem.removeprefix("sidr-win-vm-")
        out.append(
            {
                "id": f"vm-{slug}",
                "name": name,
                "summary": "Tier-2 Seamless Windows VM app (0 MB idle RAM)",
                "description": f"Launcher: {desk}\nExec: {kv.get('Exec', '')}",
                "category": "Productivity",
                "engine": "windows_vm",
                "engine_badge": "Windows · VM",
                "source": "vm",
                "package_id": desk.stem,
                "desktop_file": str(desk),
                "launch_cmd": kv.get("Exec", ""),
                "disk_mb": 0,
                "ram_mb": 0,
                "installed": True,
                "hero_color": "#FAB387",
                "icon": kv.get("Icon") or "application-x-ms-dos-executable",
            }
        )
    return out


def get_library(
    *,
    home_dir: Path | None = None,
    data_dir: Path | None = None,
    runner: CommandRunner = _default_runner,
    which_fn: Callable[[str], str | None] = shutil.which,
) -> dict[str, Any]:
    """Aggregate installed apps across Native Linux, Windows (.exe/VM), and Web Apps."""
    home = (home_dir or Path.home()).expanduser()
    items: list[dict[str, Any]] = []

    # 1. Web Apps
    for wa in list_webapps(home_dir=home):
        items.append(
            {
                "id": f"webapp-{wa['slug']}",
                "name": wa["name"],
                "summary": f"Web App · {wa['url']}",
                "description": f"Desktop Entry: {wa['desktop_entry']}\nWMClass: {wa['wm_class']}",
                "category": "Web",
                "engine": "webapp",
                "engine_badge": "Web App",
                "source": "webapp",
                "package_id": wa["slug"],
                "slug": wa["slug"],
                "launch_cmd": f"sidr-launch-webapp {wa['url']} --slug {wa['slug']}",
                "disk_mb": 1,
                "ram_mb": 0,
                "installed": True,
                "hero_color": "#CBA6F7",
                "icon": wa.get("icon") or "",
            }
        )

    # 2. Windows Tier-1 / Tier-1.5 prefixes
    mgr = WinePrefixManager(data_dir=data_dir)
    for pfx in mgr.list_prefixes():
        pid = str(pfx["id"])
        exe_p = str(pfx.get("exe_path") or "")
        is_msix = "/SidrApps/" in exe_p or "msix" in pid.lower()
        items.append(
            {
                "id": f"win-pfx-{pid}",
                "name": str(pfx.get("name") or pid),
                "summary": f"Wine prefix · {pfx.get('unique_mb', 0)} MB unique",
                "description": f"Executable: {exe_p}\nPrefix: {pfx['path']}",
                "category": "Utilities",
                "engine": "windows_msix" if is_msix else "windows_tier1",
                "engine_badge": "Windows · MSIX" if is_msix else "Windows · Tier 1",
                "source": "msix" if is_msix else "hybrid-run",
                "package_id": pid,
                "prefix_id": pid,
                "exe_path": exe_p,
                "launch_cmd": f"hybrid-run --prefix {pid} {exe_p}".strip(),
                "disk_mb": float(pfx.get("unique_mb") or 0),
                "ram_mb": 0,
                "installed": True,
                "hero_color": "#94E2D5",
                "icon": "application-x-ms-dos-executable",
            }
        )

    # 3. Windows Tier-2 VM desktop apps
    items.extend(_read_vm_desktop_apps(home))

    # 4. Native Linux (explicit pacman + Flatpak)
    if which_fn("pacman"):
        with contextlib.suppress(Exception):
            res = runner(["pacman", "-Qe"], timeout=3.0)
            if res.returncode == 0 and res.stdout:
                for line in res.stdout.splitlines():
                    parts = line.split()
                    if not parts:
                        continue
                    pkg = parts[0]
                    ver = parts[1] if len(parts) > 1 else ""
                    items.append(
                        {
                            "id": f"pkg-{slugify(pkg)}",
                            "name": pkg,
                            "summary": f"Native pacman package ({ver})".strip(),
                            "description": f"Installed pacman package: {pkg} {ver}",
                            "category": "System",
                            "engine": "native_linux",
                            "engine_badge": "Native Linux",
                            "source": "pacman",
                            "package_id": pkg,
                            "launch_cmd": pkg,
                            "disk_mb": 0,
                            "ram_mb": 0,
                            "installed": True,
                            "hero_color": "#89B4FA",
                            "icon": pkg,
                        }
                    )

    if which_fn("flatpak"):
        with contextlib.suppress(Exception):
            res = runner(
                ["flatpak", "list", "--app", "--columns=application,name"],
                timeout=3.0,
            )
            if res.returncode == 0 and res.stdout:
                for line in res.stdout.splitlines():
                    parts = [p.strip() for p in line.split("\t")]
                    if not parts or not parts[0]:
                        continue
                    app_id = parts[0]
                    fname = parts[1] if len(parts) > 1 else app_id
                    items.append(
                        {
                            "id": f"flatpak-{slugify(app_id)}",
                            "name": fname,
                            "summary": f"Flatpak app ({app_id})",
                            "description": f"Flatpak ID: {app_id}",
                            "category": "Utilities",
                            "engine": "native_linux",
                            "engine_badge": "Native Linux",
                            "source": "flatpak",
                            "package_id": app_id,
                            "launch_cmd": f"flatpak run {app_id}",
                            "disk_mb": 0,
                            "ram_mb": 0,
                            "installed": True,
                            "hero_color": "#94E2D5",
                            "icon": app_id,
                        }
                    )

    total_wine_mb = round(mgr.total_disk_bytes() / (1024 * 1024), 1)
    limit_mb = round(mgr.disk_cap_bytes / (1024 * 1024))
    return {
        "ok": True,
        "items": items,
        "total_count": len(items),
        "wine_disk_mb": total_wine_mb,
        "wine_limit_mb": limit_mb,
        "vm_idle_ram_mb": 0,
    }


def search_store(
    query: str = "",
    *,
    engine: str = "all",
    category: str = "all",
    include_live: bool = True,
    home_dir: Path | None = None,
    data_dir: Path | None = None,
    catalog_path: Path | None = None,
    runner: CommandRunner = _default_runner,
    which_fn: Callable[[str], str | None] = shutil.which,
) -> dict[str, Any]:
    """Unified search across featured Bento catalog + live Linux, Windows, and Web Apps."""
    featured = load_featured_catalog(catalog_path)
    filtered = filter_catalog(featured, query=query, category=category, engine=engine)

    lib = get_library(home_dir=home_dir, data_dir=data_dir, runner=runner, which_fn=which_fn)
    installed_pkgs = {
        str(it.get("package_id") or "").lower() for it in lib["items"] if it.get("installed")
    }
    installed_slugs = {str(it.get("slug") or "").lower() for it in lib["items"] if it.get("slug")}

    combined: list[dict[str, Any]] = []
    seen_keys: set[tuple[str, str]] = set()

    def add_item(item: dict[str, Any]) -> None:
        pkg_low = str(item.get("package_id") or "").lower()
        slug_low = str(item.get("slug") or slugify(str(item.get("name") or ""))).lower()
        key = (str(item.get("engine") or ""), pkg_low or str(item.get("id") or ""))
        if key in seen_keys:
            return
        seen_keys.add(key)
        is_inst = (
            bool(item.get("installed"))
            or (pkg_low in installed_pkgs)
            or (item.get("engine") == "webapp" and slug_low in installed_slugs)
        )
        item_copy = dict(item)
        item_copy["installed"] = is_inst
        combined.append(item_copy)

    for item in filtered:
        add_item(item)

    if include_live and not query.strip() and _engine_matches("native_linux", engine):
        for item in list_native_linux(runner=runner, which_fn=which_fn):
            if category in ("", "all") or str(item.get("category", "")).lower() == category.lower():
                add_item(item)

    if include_live and query.strip():
        if _engine_matches("native_linux", engine):
            for item in search_native_linux(query, runner=runner, which_fn=which_fn):
                if (
                    category in ("", "all")
                    or str(item.get("category", "")).lower() == category.lower()
                ):
                    add_item(item)
        if _engine_matches("windows_tier1", engine) or _engine_matches("windows_msix", engine):
            for item in search_windows_local(query, home_dir=home_dir, data_dir=data_dir):
                if _engine_matches(str(item["engine"]), engine) and (
                    category in ("", "all")
                    or str(item.get("category", "")).lower() == category.lower()
                ):
                    add_item(item)
        if _engine_matches("webapp", engine):
            for item in search_webapps_catalog(query, home_dir=home_dir):
                if (
                    category in ("", "all")
                    or str(item.get("category", "")).lower() == category.lower()
                ):
                    add_item(item)

    # Category peers make useful recommendations without sending package names to a service.
    by_category: dict[str, list[dict[str, Any]]] = {}
    recommendation_pool = [*combined, *featured]
    recommendation_pool.extend(search_webapps_catalog("", home_dir=home_dir))
    for candidate in recommendation_pool:
        by_category.setdefault(str(candidate.get("category") or "Other"), []).append(candidate)
    for candidate in _appstream_index().values():
        if candidate.get("package_id") and candidate.get("category"):
            by_category.setdefault(str(candidate["category"]), []).append(candidate)
    for item in combined:
        peers = []
        seen_peer_packages = {
            str(item.get("package_id") or "").lower(),
            str(item.get("id") or "").lower(),
        }
        for peer in by_category.get(str(item.get("category") or "Other"), []):
            peer_package = str(peer.get("package_id") or "").lower()
            peer_id = str(peer.get("id") or "").lower()
            if (
                peer is item
                or not peer_package
                or peer_package in seen_peer_packages
                or peer_id in seen_peer_packages
            ):
                continue
            seen_peer_packages.add(peer_package)
            if peer_id:
                seen_peer_packages.add(peer_id)
            peers.append(peer)
            if len(peers) == 4:
                break
        item["recommendations"] = [
            {
                "id": peer.get("id"),
                "name": peer.get("name"),
                "package_id": peer.get("package_id"),
                "category": peer.get("category"),
                "engine": peer.get("engine"),
                "installed": peer.get("installed"),
                "icon": peer.get("icon"),
                "summary": peer.get("summary"),
            }
            for peer in peers
        ]

    return {
        "ok": True,
        "query": query,
        "engine": engine,
        "category": category,
        "items": combined,
        "count": len(combined),
        "wine_disk_mb": lib["wine_disk_mb"],
        "wine_limit_mb": lib["wine_limit_mb"],
    }


def resolve_catalog_entry(
    item_id: str,
    *,
    engine: str = "",
    home_dir: Path | None = None,
    data_dir: Path | None = None,
    catalog_path: Path | None = None,
) -> dict[str, Any]:
    """Resolve an ID, package name, or URL into a normalized Store entry."""
    needle = item_id.strip()
    low = needle.lower()
    for entry in load_featured_catalog(catalog_path):
        if (
            str(entry["id"]).lower() == low
            or str(entry["package_id"]).lower() == low
            or str(entry["name"]).lower() == low
        ) and (not engine or _engine_matches(str(entry["engine"]), engine)):
            return entry

    is_flatpak_rdns = bool(
        re.match(r"^[a-z0-9_-]+(?:\.[a-z0-9_-]+){2,}$", needle, re.I)
        and not re.search(r"\.(?:com|org|net|io|app|ai|dev|so|tv|gg|me|edu|gov)$", needle, re.I)
    )
    if (not engine or engine == "native_linux") and is_flatpak_rdns:
        return {
            "id": f"flatpak-{slugify(needle)}",
            "name": needle,
            "summary": "Flatpak application",
            "engine": "native_linux",
            "engine_badge": "Native Linux",
            "source": "flatpak",
            "package_id": needle,
            "disk_mb": 100,
            "ram_mb": 0,
        }

    # Fallback: treat as Web App if engine=='webapp' or bare alias/URL
    if engine == "webapp" or (
        engine in ("", "all")
        and (
            low in BARE_NAME_ALIASES
            or (
                ("." in needle or "://" in needle)
                and not needle.lower().endswith(
                    (".exe", ".msi", ".msix", ".msixbundle", ".appinstaller")
                )
            )
        )
    ):
        with contextlib.suppress(ValueError):
            url, title = normalize_url(needle)
            sl = slugify(title)
            return {
                "id": f"webapp-{sl}",
                "name": title,
                "summary": f"Web App ({url})",
                "engine": "webapp",
                "engine_badge": "Web App",
                "source": "webapp",
                "package_id": url,
                "slug": sl,
                "disk_mb": 1,
                "ram_mb": 0,
            }

    # Local Windows binary
    p = Path(needle).expanduser()
    if p.suffix.lower() in (".exe", ".msi", ".msix", ".msixbundle", ".appx", ".appinstaller"):
        is_msix = p.suffix.lower() in (".msix", ".msixbundle", ".appx", ".appinstaller")
        eng = engine or ("windows_msix" if is_msix else "windows_tier1")
        return {
            "id": f"win-{slugify(p.stem)}",
            "name": p.name,
            "summary": f"Windows package ({p.suffix.lower()})",
            "engine": eng,
            "engine_badge": ENGINE_BADGES.get(eng, "Windows · Tier 1"),
            "source": "vm" if eng == "windows_vm" else ("msix" if is_msix else "hybrid-run"),
            "package_id": str(p),
            "disk_mb": round(p.stat().st_size / (1024 * 1024), 1) if p.is_file() else 50,
            "ram_mb": 0,
        }

    # Native Linux fallback package
    eng = engine or "native_linux"
    if eng == "native_linux":
        is_flatpak = bool(re.match(r"^[a-z0-9_-]+\.[a-z0-9_-]+\.[a-z0-9_.-]+$", needle, re.I))
        return {
            "id": f"pkg-{slugify(needle)}",
            "name": needle,
            "summary": "Flatpak application" if is_flatpak else "Native Linux package",
            "engine": "native_linux",
            "engine_badge": "Native Linux",
            "source": "flatpak" if is_flatpak else "pacman",
            "package_id": needle,
            "disk_mb": 100,
            "ram_mb": 0,
        }

    # Check library for prefix IDs
    lib = get_library(home_dir=home_dir, data_dir=data_dir)
    for it in lib["items"]:
        if low in (
            str(it.get("id") or "").lower(),
            str(it.get("package_id") or "").lower(),
            str(it.get("prefix_id") or "").lower(),
        ):
            return dict(it)

    return {
        "id": slugify(needle),
        "name": needle,
        "engine": eng,
        "engine_badge": ENGINE_BADGES.get(eng, "Native Linux"),
        "source": "pacman",
        "package_id": needle,
        "disk_mb": 0,
        "ram_mb": 0,
    }
