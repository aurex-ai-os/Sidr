"""Unit tests for Omarchy-style Sidr Web App installer and launcher."""

from __future__ import annotations

import json
import os
import pathlib
import stat
import subprocess
import sys
from typing import Any

import pytest
from sidr_ai import webapp

DESKTOP_MOD_DIR = pathlib.Path(__file__).resolve().parents[2] / "shell" / "modules" / "desktop"
if str(DESKTOP_MOD_DIR) not in sys.path:
    sys.path.insert(0, str(DESKTOP_MOD_DIR))

import desktop_items  # noqa: E402

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
PNG_BYTES = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32


def test_normalize_url_and_titles() -> None:
    assert webapp.normalize_url("whatsapp") == ("https://web.whatsapp.com", "WhatsApp")
    assert webapp.normalize_url("figma.com") == ("https://figma.com", "Figma")
    assert webapp.normalize_url("https://notion.so/workspace") == (
        "https://notion.so/workspace",
        "Notion",
    )
    assert webapp.normalize_url("localhost:3000") == ("http://localhost:3000", "Localhost")
    assert webapp.resolve_target("https://docs.python.org/3/", "Python Docs") == (
        "https://docs.python.org/3/",
        "Python Docs",
        "python-docs",
    )

    with pytest.raises(ValueError):
        webapp.normalize_url("")
    with pytest.raises(ValueError):
        webapp.normalize_url("bad host.com")
    with pytest.raises(ValueError):
        webapp.normalize_url("javascript:alert(1)")


def test_install_generates_executable_desktop_entries_and_icon(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    home.mkdir()

    def fake_fetcher(url: str) -> tuple[bytes, str]:
        if url == "https://figma.com":
            html = (
                b'<html><head><link rel="apple-touch-icon" sizes="180x180" '
                b'href="/icons/apple-180.png"></head></html>'
            )
            return html, "text/html"
        if url == "https://figma.com/icons/apple-180.png":
            return PNG_BYTES, "image/png"
        raise OSError(f"Unexpected URL: {url}")

    res = webapp.install_webapp(
        "figma.com",
        isolated_profile=True,
        home_dir=home,
        fetcher=fake_fetcher,
    )
    assert res["ok"] is True
    assert res["slug"] == "figma"
    assert res["name"] == "Figma"
    assert res["url"] == "https://figma.com"

    app_desktop = home / ".local" / "share" / "applications" / "sidr-webapp-figma.desktop"
    desk_shortcut = home / "Desktop" / "Figma.desktop"
    cached_icon = home / ".local" / "share" / "sidr" / "webapp-icons" / "figma.png"
    profile_dir = home / ".local" / "share" / "sidr" / "webapp-profiles" / "figma"

    assert app_desktop.is_file()
    assert desk_shortcut.is_file()
    assert cached_icon.is_file()
    assert cached_icon.read_bytes() == PNG_BYTES
    assert profile_dir.is_dir()

    assert bool(app_desktop.stat().st_mode & stat.S_IXUSR)
    assert bool(desk_shortcut.stat().st_mode & stat.S_IXUSR)

    content = desk_shortcut.read_text(encoding="utf-8")
    assert "StartupWMClass=sidr-webapp-figma" in content
    assert "X-Sidr-WebApp=true" in content
    assert "X-Sidr-WebApp-Slug=figma" in content
    assert "X-Sidr-WebApp-URL=https://figma.com" in content
    assert "--profile-dir" in content
    assert str(cached_icon) in content

    # Verify desktop_items.py surfaces Web App metadata for DesktopCanvas & DesktopContextMenu
    scanned = desktop_items.scan_desktop(home / "Desktop", home_dir=home)
    assert len(scanned) == 1
    assert scanned[0]["isWebApp"] is True
    assert scanned[0]["webAppSlug"] == "figma"
    assert scanned[0]["webAppUrl"] == "https://figma.com"
    assert scanned[0]["kindLabel"] == "Web App"


def test_install_manifest_and_offline_svg_fallback_and_no_desktop(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    home.mkdir()

    def manifest_fetcher(url: str) -> tuple[bytes, str]:
        if url == "https://linear.app":
            return (
                b'<html><head><link rel="manifest" href="/manifest.webmanifest"></head></html>',
                "text/html",
            )
        if url == "https://linear.app/manifest.webmanifest":
            payload = {"icons": [{"src": "/icon-512.png", "sizes": "512x512", "type": "image/png"}]}
            return json.dumps(payload).encode(), "application/manifest+json"
        if url == "https://linear.app/icon-512.png":
            return PNG_BYTES, "image/png"
        raise OSError("404")

    res1 = webapp.install_webapp(
        "linear.app",
        no_desktop=True,
        home_dir=home,
        fetcher=manifest_fetcher,
    )
    assert res1["desktop_shortcut"] == ""
    assert not (home / "Desktop" / "Linear.desktop").exists()
    assert (home / ".local" / "share" / "sidr" / "webapp-icons" / "linear.png").is_file()

    def offline_fetcher(_url: str) -> tuple[bytes, str]:
        raise OSError("offline")

    res2 = webapp.install_webapp(
        "https://example.org",
        name="My Portal",
        home_dir=home,
        fetcher=offline_fetcher,
    )
    icon_svg = pathlib.Path(res2["icon"])
    assert icon_svg.name == "my-portal.svg"
    assert icon_svg.is_file()
    assert "<svg" in icon_svg.read_text(encoding="utf-8")


def test_browser_fallback_command_construction() -> None:
    def make_which(available: set[str]) -> Any:
        return lambda name: f"/usr/bin/{name}" if name in available else None

    cmd_brave = webapp.build_launch_command(
        "https://web.whatsapp.com",
        slug="whatsapp",
        profile_dir="/tmp/prof-wa",
        which_fn=make_which({"brave", "chromium", "firefox"}),
    )
    assert cmd_brave == [
        "/usr/bin/brave",
        "--app=https://web.whatsapp.com",
        "--class=sidr-webapp-whatsapp",
        "--user-data-dir=/tmp/prof-wa",
    ]

    cmd_chrom = webapp.build_launch_command(
        "figma.com",
        which_fn=make_which({"chromium", "firefox"}),
    )
    assert cmd_chrom == [
        "/usr/bin/chromium",
        "--app=https://figma.com",
        "--class=sidr-webapp-figma",
    ]

    cmd_zen = webapp.build_launch_command(
        "https://notion.so",
        which_fn=make_which({"zen-browser", "firefox"}),
    )
    assert cmd_zen == ["/usr/bin/zen-browser", "--new-window", "https://notion.so"]

    cmd_ff = webapp.build_launch_command(
        "https://notion.so",
        profile_dir="/tmp/ff-prof",
        which_fn=make_which({"firefox"}),
    )
    assert cmd_ff == [
        "/usr/bin/firefox",
        "--profile",
        "/tmp/ff-prof",
        "--no-remote",
        "--new-window",
        "https://notion.so",
    ]


def test_launch_script_bash_with_mocked_browsers(tmp_path: pathlib.Path) -> None:
    launch_bin = REPO_ROOT / "bin" / "sidr-launch-webapp"
    out_file = tmp_path / "invoked.txt"

    def write_stub(bin_dir: pathlib.Path, name: str) -> None:
        stub = bin_dir / name
        stub.write_text(
            f'#!/bin/bash\nprintf "%s\\n" "{name}" "$@" > "{out_file}"\n',
            encoding="utf-8",
        )
        os.chmod(stub, 0o755)

    # 1. Chromium-family browser present
    chrom_dir = tmp_path / "chrom_bin"
    chrom_dir.mkdir()
    write_stub(chrom_dir, "chromium")
    write_stub(chrom_dir, "firefox")
    prof = tmp_path / "prof"
    res1 = subprocess.run(
        [
            "/bin/bash",
            str(launch_bin),
            "https://figma.com",
            "--slug",
            "figma",
            "--profile-dir",
            str(prof),
        ],
        env={"PATH": str(chrom_dir)},
        capture_output=True,
        text=True,
        check=False,
    )
    assert res1.returncode == 0, res1.stderr
    assert prof.is_dir()
    assert out_file.read_text(encoding="utf-8").splitlines() == [
        "chromium",
        "--app=https://figma.com",
        "--class=sidr-webapp-figma",
        f"--user-data-dir={prof}",
    ]

    # 2. Only Firefox present -> clean --new-window fallback
    ff_dir = tmp_path / "ff_bin"
    ff_dir.mkdir()
    write_stub(ff_dir, "firefox")
    res2 = subprocess.run(
        ["/bin/bash", str(launch_bin), "https://figma.com"],
        env={"PATH": str(ff_dir)},
        capture_output=True,
        text=True,
        check=False,
    )
    assert res2.returncode == 0, res2.stderr
    assert out_file.read_text(encoding="utf-8").splitlines() == [
        "firefox",
        "--new-window",
        "https://figma.com",
    ]


def test_list_and_clean_removal(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    home.mkdir()
    local_icon = tmp_path / "custom.png"
    local_icon.write_bytes(PNG_BYTES)

    webapp.install_webapp(
        "whatsapp",
        icon=str(local_icon),
        isolated_profile=True,
        home_dir=home,
    )

    listed = webapp.list_webapps(home_dir=home)
    assert len(listed) == 1
    assert listed[0]["slug"] == "whatsapp"
    assert listed[0]["isolated_profile"] is True

    rm_res = webapp.remove_webapp("whatsapp", home_dir=home)
    assert rm_res["ok"] is True
    app_entry = home / ".local" / "share" / "applications" / "sidr-webapp-whatsapp.desktop"
    assert not app_entry.exists()
    assert not (home / "Desktop" / "WhatsApp.desktop").exists()
    assert not (home / ".local" / "share" / "sidr" / "webapp-icons" / "whatsapp.png").exists()
    assert not (home / ".local" / "share" / "sidr" / "webapp-profiles" / "whatsapp").exists()
    assert webapp.list_webapps(home_dir=home) == []

    missing = webapp.remove_webapp("whatsapp", home_dir=home)
    assert missing["ok"] is False
