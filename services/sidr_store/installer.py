"""Multi-engine installer, uninstaller, launcher, and <=1024 MB Tier-1 quota guard."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import urllib.parse
import urllib.request
from collections.abc import Callable
from pathlib import Path
from typing import Any

from sidr_ai.webapp import install_webapp, remove_webapp
from sidr_exe.manager import WinePrefixManager

from .catalog import (
    CommandRunner,
    _default_runner,
    resolve_catalog_entry,
)

ProgressCallback = Callable[[dict[str, Any]], None]


def _emit(
    cb: ProgressCallback | None,
    stage: str,
    percent: int,
    message: str,
    *,
    stream_stdout: bool = False,
) -> None:
    evt = {"event": "progress", "stage": stage, "percent": percent, "message": message}
    if cb is not None:
        cb(evt)
    if stream_stdout:
        print(json.dumps(evt, ensure_ascii=False), flush=True)


def install_store_item(
    item_or_id: str | dict[str, Any],
    *,
    engine: str = "",
    name: str = "",
    source_override: str = "",
    remote_override: str = "",
    home_dir: Path | None = None,
    data_dir: Path | None = None,
    catalog_path: Path | None = None,
    runner: CommandRunner = _default_runner,
    which_fn: Callable[[str], str | None] = shutil.which,
    stream_cb: ProgressCallback | None = None,
    stream_stdout: bool = False,
) -> dict[str, Any]:
    """Install a Store item via Native Linux, Windows Tier-1/1.5/2, or Web App engine."""
    item = (
        dict(item_or_id)
        if isinstance(item_or_id, dict)
        else resolve_catalog_entry(
            str(item_or_id),
            engine=engine,
            home_dir=home_dir,
            data_dir=data_dir,
            catalog_path=catalog_path,
        )
    )
    eff_engine = str(item.get("engine") or engine or "native_linux")
    source = source_override or str(item.get("source") or "")
    pkg_id = str(item.get("package_id") or item.get("id") or "")
    display_name = name.strip() or str(item.get("name") or pkg_id)

    _emit(
        stream_cb,
        "prepare",
        10,
        f"Preparing {display_name} ({item.get('engine_badge', eff_engine)})…",
        stream_stdout=stream_stdout,
    )

    if eff_engine == "webapp" or source == "webapp":
        _emit(
            stream_cb,
            "install",
            55,
            f"Fetching icon & creating desktop app for {display_name}…",
            stream_stdout=stream_stdout,
        )
        res = install_webapp(
            pkg_id,
            name=name or display_name,
            home_dir=home_dir,
        )
        _emit(
            stream_cb,
            "complete",
            100,
            f"Installed {res.get('name', display_name)} (0 MB idle RAM)",
            stream_stdout=stream_stdout,
        )
        return {"ok": bool(res.get("ok")), "engine": "webapp", "item": item, "result": res}

    if eff_engine in ("windows_tier1", "windows_msix", "windows_vm"):
        mgr = WinePrefixManager(data_dir=data_dir)
        est_bytes = int(float(item.get("disk_mb") or 0) * 1024 * 1024)
        if eff_engine in ("windows_tier1", "windows_msix"):
            current_bytes = mgr.total_disk_bytes()
            if current_bytes + est_bytes > mgr.disk_cap_bytes:
                return {
                    "ok": False,
                    "engine": eff_engine,
                    "error": (
                        f"Tier-1 Wine quota ceiling reached "
                        f"({round(current_bytes / (1024 * 1024), 1)} MB / "
                        f"{round(mgr.disk_cap_bytes / (1024 * 1024))} MB). "
                        "Prune unused prefixes or use Tier-2 VM."
                    ),
                    "disk_cap_exceeded": True,
                }

        target_path = Path(os.path.expanduser(pkg_id))
        if (
            not target_path.is_file()
            and pkg_id.startswith(("https://", "http://"))
            and urllib.parse.urlsplit(pkg_id)
            .path.lower()
            .endswith((".exe", ".msi", ".msix", ".msixbundle", ".appinstaller"))
        ):
            dl_dir = (home_dir or Path.home()) / "Downloads"
            dl_dir.mkdir(parents=True, exist_ok=True)
            fname = Path(urllib.parse.urlsplit(pkg_id).path).name or f"{display_name}.exe"
            dl_target = dl_dir / fname
            if not dl_target.is_file():
                _emit(
                    stream_cb,
                    "install",
                    35,
                    f"Downloading {fname} to ~/Downloads…",
                    stream_stdout=stream_stdout,
                )
                try:
                    req = urllib.request.Request(
                        pkg_id,
                        headers={"User-Agent": "Mozilla/5.0 SidrStore/1.0"},
                    )
                    with urllib.request.urlopen(req, timeout=30.0) as resp:  # noqa: S310
                        dl_target.write_bytes(resp.read())
                except Exception as exc:
                    return {
                        "ok": False,
                        "engine": eff_engine,
                        "needs_payload": True,
                        "download_url": pkg_id,
                        "error": f"Download failed ({exc}). Open {pkg_id} in browser.",
                    }
            target_path = dl_target

        if target_path.is_file():
            _emit(
                stream_cb,
                "install",
                60,
                f"Provisioning {display_name} via hybrid-run ({eff_engine})…",
                stream_stdout=stream_stdout,
            )
            run_res = mgr.run_exe(
                target_path,
                engine="vm" if eff_engine == "windows_vm" else "auto",
            )
            _emit(
                stream_cb,
                "complete",
                100 if run_res.get("ok") else 90,
                f"Finished {display_name}",
                stream_stdout=stream_stdout,
            )
            return {
                "ok": bool(run_res.get("ok")),
                "engine": eff_engine,
                "item": item,
                "result": run_res,
            }

        if eff_engine == "windows_vm" and mgr.vm_manager.is_configured():
            _emit(
                stream_cb,
                "install",
                65,
                f"Launching {display_name} in Tier-2 Seamless Windows VM…",
                stream_stdout=stream_stdout,
            )
            vm_res = mgr.vm_manager.run_in_vm(pkg_id)
            _emit(
                stream_cb,
                "complete",
                100,
                f"Closed {display_name}",
                stream_stdout=stream_stdout,
            )
            return {
                "ok": bool(vm_res.get("ok")),
                "engine": eff_engine,
                "item": item,
                "result": vm_res,
            }

        return {
            "ok": False,
            "engine": eff_engine,
            "needs_payload": True,
            "download_url": pkg_id if pkg_id.startswith("http") else "",
            "error": (
                f"Place the Windows installer (.exe/.msix) for {display_name} in ~/Downloads "
                "or configure Tier-2 Nano-VM via scripts/setup-winapps-vm.sh."
            ),
        }

    # Native Linux (Flatpak / pacman / AUR)
    if source == "flatpak":
        if not which_fn("flatpak"):
            return {"ok": False, "engine": "native_linux", "error": "flatpak is not installed"}
        _emit(
            stream_cb,
            "install",
            55,
            f"Installing Flatpak {pkg_id}…",
            stream_stdout=stream_stdout,
        )
        proc = runner(
            [
                "flatpak",
                "install",
                "-y",
                "--noninteractive",
                remote_override or str(item.get("remote") or "flathub"),
                pkg_id,
            ],
            timeout=180.0,
        )
        ok = proc.returncode == 0
        _emit(
            stream_cb,
            "complete",
            100 if ok else 0,
            f"Installed {display_name}" if ok else (proc.stderr or "Flatpak install failed"),
            stream_stdout=stream_stdout,
        )
        return {
            "ok": ok,
            "engine": "native_linux",
            "source": "flatpak",
            "item": item,
            "stdout": proc.stdout,
            "error": "" if ok else (proc.stderr or proc.stdout or f"exit {proc.returncode}"),
        }

    aur_helper = next((m for m in ("paru", "yay") if which_fn(m)), None)
    if source == "aur" and not aur_helper:
        return {"ok": False, "engine": "native_linux", "error": "AUR installs require paru or yay"}
    if source == "aur":
        aur_cmd = [str(aur_helper), "-S", "--noconfirm", pkg_id]
        terminal = next(
            (term for term in ("kitty", "foot", "alacritty", "xterm") if which_fn(term)), None
        )
        if terminal == "kitty":
            cmd = [terminal, "--title", f"Installing {display_name}", "-e", *aur_cmd]
        elif terminal == "foot":
            cmd = [terminal, "--title", f"Installing {display_name}", *aur_cmd]
        elif terminal:
            cmd = [terminal, "-e", *aur_cmd]
        else:
            cmd = aur_cmd
    elif which_fn("pkexec") and which_fn("pacman"):
        cmd = ["pkexec", "pacman", "-S", "--noconfirm", pkg_id]
    elif which_fn("pacman"):
        cmd = ["pacman", "-S", "--noconfirm", pkg_id]
    else:
        return {
            "ok": False,
            "engine": "native_linux",
            "error": "No native Linux package manager found",
        }

    _emit(
        stream_cb,
        "install",
        55,
        f"Installing {pkg_id} via {cmd[0]}…",
        stream_stdout=stream_stdout,
    )
    proc = runner(cmd, timeout=180.0)
    ok = proc.returncode == 0
    _emit(
        stream_cb,
        "complete",
        100 if ok else 0,
        f"Installed {display_name}" if ok else (proc.stderr or "Package install failed"),
        stream_stdout=stream_stdout,
    )
    return {
        "ok": ok,
        "engine": "native_linux",
        "source": source or "pacman",
        "item": item,
        "stdout": proc.stdout,
        "error": "" if ok else (proc.stderr or proc.stdout or f"exit {proc.returncode}"),
    }


def uninstall_store_item(
    item_or_id: str | dict[str, Any],
    *,
    engine: str = "",
    source_override: str = "",
    home_dir: Path | None = None,
    data_dir: Path | None = None,
    catalog_path: Path | None = None,
    runner: CommandRunner = _default_runner,
    which_fn: Callable[[str], str | None] = shutil.which,
    stream_cb: ProgressCallback | None = None,
    stream_stdout: bool = False,
) -> dict[str, Any]:
    """Cleanly uninstall an item by engine (Web App, Wine prefix, VM launcher, or Linux package)."""
    item = (
        dict(item_or_id)
        if isinstance(item_or_id, dict)
        else resolve_catalog_entry(
            str(item_or_id),
            engine=engine,
            home_dir=home_dir,
            data_dir=data_dir,
            catalog_path=catalog_path,
        )
    )
    eff_engine = str(item.get("engine") or engine or "native_linux")
    source = source_override or str(item.get("source") or "")
    pkg_id = str(item.get("package_id") or item.get("id") or "")
    display_name = str(item.get("name") or pkg_id)

    _emit(stream_cb, "uninstall", 30, f"Removing {display_name}…", stream_stdout=stream_stdout)

    if eff_engine == "webapp" or source == "webapp":
        slug = str(item.get("slug") or pkg_id)
        if slug.startswith("http") or "." in slug:
            from sidr_ai.webapp import resolve_target

            _, _, slug = resolve_target(slug, display_name)
        res = remove_webapp(slug, home_dir=home_dir)
        msg = (
            f"Removed {display_name}" if res.get("ok") else str(res.get("error") or "Remove failed")
        )
        _emit(
            stream_cb,
            "complete",
            100 if res.get("ok") else 0,
            msg,
            stream_stdout=stream_stdout,
        )
        return {"ok": bool(res.get("ok")), "engine": "webapp", "result": res}

    if eff_engine in ("windows_tier1", "windows_msix"):
        mgr = WinePrefixManager(data_dir=data_dir)
        pid = str(item.get("prefix_id") or pkg_id)
        res = mgr.prune_prefixes(target_id=pid)
        removed = list(res.get("removed") or [])
        ok = bool(res.get("ok")) and bool(removed)
        _emit(
            stream_cb,
            "complete",
            100 if ok else 0,
            f"Removed Wine prefix {pid}" if ok else f"Prefix {pid} not found",
            stream_stdout=stream_stdout,
        )
        return {"ok": ok, "engine": eff_engine, "result": res}

    if eff_engine == "windows_vm":
        home = (home_dir or Path.home()).expanduser()
        apps_dir = home / ".local" / "share" / "applications"
        desk_name = pkg_id if pkg_id.endswith(".desktop") else f"{pkg_id}.desktop"
        if not desk_name.startswith("sidr-win-vm-"):
            desk_name = f"sidr-win-vm-{desk_name}"
        target_desk = apps_dir / desk_name
        if target_desk.is_file():
            target_desk.unlink()
            _emit(
                stream_cb,
                "complete",
                100,
                f"Removed VM shortcut {desk_name}",
                stream_stdout=stream_stdout,
            )
            return {"ok": True, "engine": "windows_vm", "removed": str(target_desk)}
        return {"ok": False, "engine": "windows_vm", "error": f"VM shortcut not found: {desk_name}"}

    if source == "flatpak":
        if not which_fn("flatpak"):
            return {"ok": False, "engine": "native_linux", "error": "flatpak is not installed"}
        proc = runner(["flatpak", "uninstall", "-y", pkg_id], timeout=120.0)
        ok = proc.returncode == 0
        _emit(
            stream_cb,
            "complete",
            100 if ok else 0,
            f"Uninstalled {pkg_id}",
            stream_stdout=stream_stdout,
        )
        return {
            "ok": ok,
            "engine": "native_linux",
            "error": "" if ok else (proc.stderr or "Uninstall failed"),
        }

    if source == "aur" and which_fn("pkexec") and which_fn("pacman"):
        cmd = ["pkexec", "pacman", "-Rns", "--noconfirm", pkg_id]
    elif source == "aur":
        aur_helper = next((manager for manager in ("paru", "yay") if which_fn(manager)), None)
        if not aur_helper:
            return {
                "ok": False,
                "engine": "native_linux",
                "error": "AUR removal requires paru or yay",
            }
        terminal = next(
            (term for term in ("kitty", "foot", "alacritty", "xterm") if which_fn(term)), None
        )
        aur_cmd = [aur_helper, "-Rns", "--noconfirm", pkg_id]
        if terminal == "kitty":
            cmd = [terminal, "--title", f"Removing {display_name}", "-e", *aur_cmd]
        elif terminal == "foot":
            cmd = [terminal, "--title", f"Removing {display_name}", *aur_cmd]
        elif terminal:
            cmd = [terminal, "-e", *aur_cmd]
        else:
            cmd = aur_cmd
    elif which_fn("pkexec") and which_fn("pacman"):
        cmd = ["pkexec", "pacman", "-Rns", "--noconfirm", pkg_id]
    elif which_fn("pacman"):
        cmd = ["pacman", "-Rns", "--noconfirm", pkg_id]
    else:
        return {"ok": False, "engine": "native_linux", "error": "pacman not found"}

    proc = runner(cmd, timeout=120.0)
    ok = proc.returncode == 0
    _emit(
        stream_cb,
        "complete",
        100 if ok else 0,
        f"Removed {pkg_id}",
        stream_stdout=stream_stdout,
    )
    return {
        "ok": ok,
        "engine": "native_linux",
        "error": "" if ok else (proc.stderr or "Uninstall failed"),
    }


def launch_store_item(
    item_or_id: str | dict[str, Any],
    *,
    engine: str = "",
    home_dir: Path | None = None,
    data_dir: Path | None = None,
    catalog_path: Path | None = None,
) -> dict[str, Any]:
    """Launch an installed Store app using the appropriate Sidr runtime."""
    item = (
        dict(item_or_id)
        if isinstance(item_or_id, dict)
        else resolve_catalog_entry(
            str(item_or_id),
            engine=engine,
            home_dir=home_dir,
            data_dir=data_dir,
            catalog_path=catalog_path,
        )
    )
    eff_engine = str(item.get("engine") or engine or "native_linux")
    repo_root = Path(__file__).resolve().parents[2]

    if eff_engine == "webapp":
        slug = str(item.get("slug") or item.get("package_id") or "")
        url = str(item.get("package_id") or "")
        if not url.startswith("http"):
            from sidr_ai.webapp import normalize_url

            url, _ = normalize_url(url)
        launcher = repo_root / "bin" / "sidr-launch-webapp"
        subprocess.Popen(
            [str(launcher), url, "--slug", slug],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return {"ok": True, "engine": "webapp", "url": url}

    if eff_engine.startswith("windows"):
        hrun = repo_root / "bin" / "hybrid-run"
        exe_target = str(item.get("exe_path") or item.get("package_id") or "")
        cmd = [str(hrun)]
        if eff_engine == "windows_vm":
            cmd.append("--engine=vm")
        elif item.get("prefix_id"):
            cmd.extend(["--prefix", str(item["prefix_id"])])
        cmd.append(exe_target)
        subprocess.Popen(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return {"ok": True, "engine": eff_engine, "command": cmd}

    launch_cmd = str(item.get("launch_cmd") or item.get("package_id") or "").strip()
    if not launch_cmd:
        return {"ok": False, "error": "No launch command available"}
    parts = launch_cmd.split()
    subprocess.Popen(
        parts,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return {"ok": True, "engine": eff_engine, "command": parts}
