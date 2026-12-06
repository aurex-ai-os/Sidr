"""Unit tests for Sidr Store Bento catalog, library aggregation, and multi-engine routing."""

from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path
from typing import Any

import pytest
from sidr_ai import webapp
from sidr_exe.manager import WinePrefixManager
from sidr_store.catalog import (
    filter_catalog,
    get_library,
    load_featured_catalog,
    search_store,
)
from sidr_store.installer import install_store_item, uninstall_store_item

REPO_ROOT = Path(__file__).resolve().parents[2]
PNG_BYTES = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32


def test_catalog_filtering_by_engine_and_live_search(tmp_path: Path) -> None:
    featured = load_featured_catalog()
    assert len(featured) >= 15

    linux_only = filter_catalog(featured, engine="native_linux")
    assert linux_only
    assert all(it["engine"] == "native_linux" for it in linux_only)

    win_all = filter_catalog(featured, engine="windows")
    assert {it["engine"] for it in win_all} >= {"windows_tier1", "windows_msix", "windows_vm"}

    web_only = filter_catalog(featured, engine="webapp")
    assert web_only
    assert all(it["engine_badge"] == "Web App" for it in web_only)

    def fake_runner(cmd: list[str], **_kw: Any) -> subprocess.CompletedProcess[str]:
        if cmd[:2] == ["pacman", "-Ss"]:
            return subprocess.CompletedProcess(
                cmd,
                0,
                stdout="extra/ripgrep 14.1.1-1\n    A fast search tool written in Rust\n",
                stderr="",
            )
        if cmd[:2] == ["flatpak", "search"]:
            return subprocess.CompletedProcess(
                cmd,
                0,
                stdout="Ripgrep GUI\tSearch files\torg.example.Ripgrep\n",
                stderr="",
            )
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    res = search_store(
        "ripgrep",
        engine="native_linux",
        home_dir=tmp_path,
        data_dir=tmp_path / "sidr-data",
        runner=fake_runner,
        which_fn=lambda name: f"/usr/bin/{name}" if name in {"pacman", "flatpak"} else None,
    )
    assert res["ok"] is True
    pkgs = {it["package_id"] for it in res["items"]}
    assert "ripgrep" in pkgs
    assert "org.example.Ripgrep" in pkgs

    # URL search synthesizes dynamic Web App candidate
    url_res = search_store(
        "https://docs.python.org",
        engine="webapp",
        home_dir=tmp_path,
        data_dir=tmp_path / "sidr-data",
        which_fn=lambda _n: None,
    )
    assert any(
        it["engine"] == "webapp" and it["package_id"] == "https://docs.python.org"
        for it in url_res["items"]
    )


def test_library_aggregation_across_all_engines(tmp_path: Path) -> None:
    home = tmp_path / "home"
    home.mkdir()
    data_dir = tmp_path / "sidr-data"

    # 1. Web App installed
    icon = tmp_path / "wa.png"
    icon.write_bytes(PNG_BYTES)
    webapp.install_webapp("whatsapp", icon=str(icon), home_dir=home)

    # 2. Windows Tier-1 prefix
    pfx_dir = data_dir / "prefixes" / "notepad-123456"
    pfx_dir.mkdir(parents=True)
    (pfx_dir / ".sidr-prefix.json").write_text(
        json.dumps(
            {
                "id": "notepad-123456",
                "name": "Notepad++",
                "exe_path": str(pfx_dir / "drive_c" / "npp.exe"),
                "dxvk": False,
                "isolated_home": True,
            }
        ),
        encoding="utf-8",
    )

    # 3. Windows Tier-2 VM desktop launcher
    apps_dir = home / ".local" / "share" / "applications"
    apps_dir.mkdir(parents=True, exist_ok=True)
    (apps_dir / "sidr-win-vm-photoshop.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=Adobe Photoshop\n"
        "Exec=hybrid-run --engine=vm ps.exe\n",
        encoding="utf-8",
    )

    def fake_runner(cmd: list[str], **_kw: Any) -> subprocess.CompletedProcess[str]:
        if cmd[:2] == ["pacman", "-Qe"]:
            return subprocess.CompletedProcess(cmd, 0, stdout="kitty 0.40.0-1\n", stderr="")
        if cmd[:2] == ["flatpak", "list"]:
            return subprocess.CompletedProcess(
                cmd, 0, stdout="org.localsend.localsend_app\tLocalSend\n", stderr=""
            )
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    lib = get_library(
        home_dir=home,
        data_dir=data_dir,
        runner=fake_runner,
        which_fn=lambda n: f"/usr/bin/{n}" if n in {"pacman", "flatpak"} else None,
    )
    assert lib["ok"] is True
    engines = {it["engine"] for it in lib["items"]}
    assert engines == {"webapp", "windows_tier1", "windows_vm", "native_linux"}
    assert lib["vm_idle_ram_mb"] == 0
    assert lib["wine_limit_mb"] == 1024


def test_install_uninstall_routing_and_disk_cap_guard(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    home = tmp_path / "home"
    home.mkdir()
    data_dir = tmp_path / "sidr-data"
    local_icon = tmp_path / "fig.png"
    local_icon.write_bytes(PNG_BYTES)

    # Mocked webapp install + uninstall via Store
    events: list[dict[str, Any]] = []
    monkeypatch.setattr(
        "sidr_store.installer.install_webapp",
        lambda pkg, **kw: webapp.install_webapp(
            pkg,
            name=kw.get("name", ""),
            icon=str(local_icon),
            home_dir=home,
        ),
    )

    inst_wa = install_store_item(
        "figma-web",
        home_dir=home,
        data_dir=data_dir,
        stream_cb=events.append,
    )
    assert inst_wa["ok"] is True
    assert inst_wa["engine"] == "webapp"
    assert [e["stage"] for e in events] == ["prepare", "install", "complete"]
    assert (home / ".local" / "share" / "applications" / "sidr-webapp-figma.desktop").is_file()

    rm_wa = uninstall_store_item("figma", engine="webapp", home_dir=home, data_dir=data_dir)
    assert rm_wa["ok"] is True
    assert not (home / ".local" / "share" / "applications" / "sidr-webapp-figma.desktop").exists()

    # Native Linux pacman + flatpak routing
    calls: list[list[str]] = []

    def fake_runner(cmd: list[str], **_kw: Any) -> subprocess.CompletedProcess[str]:
        calls.append(cmd)
        return subprocess.CompletedProcess(cmd, 0, stdout="ok", stderr="")

    inst_nat = install_store_item(
        "vlc",
        runner=fake_runner,
        which_fn=lambda n: f"/usr/bin/{n}" if n in {"pkexec", "pacman"} else None,
    )
    assert inst_nat["ok"] is True
    assert calls[-1] == ["pkexec", "pacman", "-S", "--noconfirm", "vlc"]

    inst_aur = install_store_item(
        "localsend",
        runner=fake_runner,
        which_fn=lambda n: f"/usr/bin/{n}" if n == "paru" else None,
    )
    assert inst_aur["ok"] is True
    assert calls[-1] == ["paru", "-S", "--noconfirm", "localsend-bin"]

    inst_fp = install_store_item(
        "org.localsend.localsend_app",
        runner=fake_runner,
        which_fn=lambda n: f"/usr/bin/{n}" if n == "flatpak" else None,
    )
    assert inst_fp["ok"] is True
    assert calls[-1] == [
        "flatpak",
        "install",
        "-y",
        "--noninteractive",
        "flathub",
        "org.localsend.localsend_app",
    ]

    rm_fp = uninstall_store_item(
        "org.localsend.localsend_app",
        runner=fake_runner,
        which_fn=lambda n: f"/usr/bin/{n}" if n == "flatpak" else None,
    )
    assert rm_fp["ok"] is True
    assert calls[-1] == ["flatpak", "uninstall", "-y", "org.localsend.localsend_app"]

    # Tier-1 <= 1024 MB disk cap check blocks oversized Windows install
    mgr = WinePrefixManager(data_dir=data_dir)
    mgr.base_dir.mkdir(parents=True, exist_ok=True)
    # Create a 900 MB sparse-ish check by patching total_disk_bytes
    monkeypatch.setattr(WinePrefixManager, "total_disk_bytes", lambda _self: 950 * 1024 * 1024)
    over_cap = install_store_item(
        {
            "id": "big-win-app",
            "name": "Big Win App",
            "engine": "windows_tier1",
            "engine_badge": "Windows · Tier 1",
            "source": "hybrid-run",
            "package_id": "big.exe",
            "disk_mb": 200,
        },
        data_dir=data_dir,
    )
    assert over_cap["ok"] is False
    assert over_cap["disk_cap_exceeded"] is True


def test_sidr_store_cli_entrypoint(tmp_path: Path) -> None:
    sidr_bin = REPO_ROOT / "bin" / "sidr"
    env = {**os.environ, "HOME": str(tmp_path)}
    res = subprocess.run(
        [str(sidr_bin), "store", "search", "figma", "--offline", "--json"],
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert res.returncode == 0, res.stderr
    payload = json.loads(res.stdout)
    assert payload["ok"] is True
    assert any(it["id"] == "figma-web" for it in payload["items"])
