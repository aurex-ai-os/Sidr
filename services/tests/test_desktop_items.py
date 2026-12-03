"""Unit tests for shell/modules/desktop/desktop_items.py."""

from __future__ import annotations

import pathlib
import struct
import sys

DESKTOP_MOD_DIR = pathlib.Path(__file__).resolve().parents[2] / "shell" / "modules" / "desktop"
if str(DESKTOP_MOD_DIR) not in sys.path:
    sys.path.insert(0, str(DESKTOP_MOD_DIR))

import desktop_items  # noqa: E402


def _build_minimal_lnk(
    *,
    local_base_path: str,
    working_dir: str = "",
    arguments: str = "",
    icon_location: str = "",
) -> bytes:
    """Build a minimal valid MS-SHLLINK (.lnk) binary payload for testing."""
    flags = 0x02 | 0x80  # HasLinkInfo | IsUnicode
    if working_dir:
        flags |= 0x10
    if arguments:
        flags |= 0x20
    if icon_location:
        flags |= 0x40

    header = bytearray(0x4C)
    struct.pack_into("<I", header, 0, 0x4C)
    header[4:20] = desktop_items.LNK_CLSID
    struct.pack_into("<I", header, 20, flags)

    # LinkInfo with Unicode LocalBasePath at header size 0x24
    ansi_path = local_base_path.encode("cp1252", errors="ignore") + b"\x00"
    uni_path = local_base_path.encode("utf-16le") + b"\x00\x00"
    vol_id = struct.pack("<IIII", 16, 3, 0, 16) + b"\x00"
    info_hdr_size = 0x24
    vol_off = info_hdr_size
    ansi_off = vol_off + len(vol_id)
    uni_off = ansi_off + len(ansi_path)
    total_info = uni_off + len(uni_path)
    info = bytearray(info_hdr_size)
    struct.pack_into("<IIIIIII", info, 0, total_info, info_hdr_size, 0x01, vol_off, ansi_off, 0, 0)
    struct.pack_into("<II", info, 28, uni_off, 0)
    link_info = bytes(info) + vol_id + ansi_path + uni_path

    strings = bytearray()
    for val in (working_dir, arguments, icon_location):
        if not val:
            continue
        strings += struct.pack("<H", len(val)) + val.encode("utf-16le")

    return bytes(header) + link_info + bytes(strings)


def test_parse_lnk_and_resolve_sidr_prefix(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    desktop = home / "Desktop"
    desktop.mkdir(parents=True)

    prefix_dir = home / ".local" / "share" / "sidr" / "prefixes" / "demo-app-123456"
    exe_path = prefix_dir / "drive_c" / "Program Files" / "DemoApp" / "DemoApp.exe"
    exe_path.parent.mkdir(parents=True)
    exe_path.write_bytes(b"MZ" + b"\x00" * 64)

    ico_path = exe_path.parent / "app.png"
    ico_path.write_bytes(b"\x89PNG\r\n\x1a\n" + b"\x00" * 16)

    lnk_bytes = _build_minimal_lnk(
        local_base_path=r"C:\Program Files\DemoApp\DemoApp.exe",
        working_dir=r"C:\Program Files\DemoApp",
        arguments="--fast",
        icon_location=r"C:\Program Files\DemoApp\app.png",
    )
    lnk_file = desktop / "DemoApp.lnk"
    lnk_file.write_bytes(lnk_bytes)

    items = desktop_items.scan_desktop(desktop, home_dir=home)
    assert len(items) == 1
    it = items[0]
    assert it["displayName"] == "DemoApp"
    assert it["isShortcut"] is True
    assert it["launchKind"] == "lnk"
    assert it["prefixId"] == "demo-app-123456"
    assert it["targetPath"] == str(exe_path)
    assert it["launchArgs"] == ["--fast"]
    assert it["iconPath"] == str(ico_path)
    assert it["sizeStr"] == "App"
    assert it["stackCategory"] == "Apps & EXEs"


def test_parse_desktop_ignores_action_sections(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    desktop = home / "Desktop"
    desktop.mkdir(parents=True)

    desk_file = desktop / "zen.desktop"
    desk_file.write_text(
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=Zen Browser\n"
        "Icon=zen-browser\n"
        "Exec=zen %u\n"
        "\n"
        "[Desktop Action new-private-window]\n"
        "Name=Open a New Private Window\n"
        "Exec=zen --private-window\n",
        encoding="utf-8",
    )

    items = desktop_items.scan_desktop(desktop, home_dir=home)
    assert len(items) == 1
    assert items[0]["displayName"] == "Zen Browser"
    assert items[0]["iconPath"] == "zen-browser"
    assert items[0]["launchKind"] == "desktop_app"


def test_parse_desktop_link_and_url_shortcut(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    desktop = home / "Desktop"
    desktop.mkdir(parents=True)

    (desktop / "Docs.desktop").write_text(
        "[Desktop Entry]\nType=Link\nName=Docs\nURL=https://example.com\nIcon=web-browser\n",
        encoding="utf-8",
    )
    (desktop / "Portal.url").write_text(
        "[InternetShortcut]\nURL=https://portal.example.com\n",
        encoding="utf-8",
    )

    items = desktop_items.scan_desktop(desktop, home_dir=home)
    by_name = {it["name"]: it for it in items}

    assert by_name["Docs.desktop"]["launchKind"] == "desktop_link"
    assert by_name["Docs.desktop"]["launchUrl"] == "https://example.com"
    assert by_name["Docs.desktop"]["displayName"] == "Docs"

    assert by_name["Portal.url"]["launchKind"] == "url"
    assert by_name["Portal.url"]["launchUrl"] == "https://portal.example.com"
    assert by_name["Portal.url"]["displayName"] == "Portal"
    assert by_name["Portal.url"]["isShortcut"] is True


def test_folder_and_appimage_metadata(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    desktop = home / "Desktop"
    folder = desktop / "Projects"
    folder.mkdir(parents=True)
    (folder / "notes.txt").write_text("hi", encoding="utf-8")
    (folder / ".hidden").write_text("ignore", encoding="utf-8")
    (desktop / "MyTool.AppImage").write_bytes(b"\x7fELF")

    items = desktop_items.scan_desktop(desktop, home_dir=home)
    by_name = {it["name"]: it for it in items}

    assert by_name["Projects"]["isDir"] is True
    assert by_name["Projects"]["launchKind"] == "dir"
    assert by_name["Projects"]["sizeStr"] == "1 items"

    assert by_name["MyTool.AppImage"]["launchKind"] == "appimage"
    assert by_name["MyTool.AppImage"]["displayName"] == "MyTool"
    assert by_name["MyTool.AppImage"]["stackCategory"] == "Apps & EXEs"


def test_expand_desktop_exec_placeholders(tmp_path: pathlib.Path) -> None:
    target = tmp_path / "My Note.txt"
    desktop = tmp_path / "kate.desktop"

    assert desktop_items._expand_desktop_exec("kate -b %F", target, desktop, "Kate") == [
        "kate",
        "-b",
        str(target),
    ]
    assert desktop_items._expand_desktop_exec(
        "app --icon %i --file=%u", target, desktop, "App"
    ) == [
        "app",
        "--icon",
        f"--file={target.as_uri()}",
    ]
    assert desktop_items._expand_desktop_exec("simple-editor", target, desktop, "Simple") == [
        "simple-editor",
        str(target),
    ]


def test_open_with_data_for_file_and_apps(tmp_path: pathlib.Path, monkeypatch) -> None:
    home = tmp_path / "home"
    apps_dir = home / ".local" / "share" / "applications"
    desktop = home / "Desktop"
    apps_dir.mkdir(parents=True)
    desktop.mkdir(parents=True)

    (apps_dir / "kate.desktop").write_text(
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=Kate\n"
        "GenericName=Text Editor\n"
        "Icon=kate\n"
        "Exec=kate %F\n"
        "MimeType=text/plain;\n",
        encoding="utf-8",
    )
    (apps_dir / "micro.desktop").write_text(
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=Micro\n"
        "Icon=micro\n"
        "Exec=micro %F\n"
        "Terminal=true\n"
        "MimeType=text/plain;\n",
        encoding="utf-8",
    )
    (apps_dir / "hidden-tool.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=Hidden Tool\nExec=hidden %f\nNoDisplay=true\n",
        encoding="utf-8",
    )

    note = desktop / "Note.txt"
    note.write_text("hello", encoding="utf-8")

    monkeypatch.setattr(desktop_items, "_application_search_dirs", lambda h=None: [apps_dir])
    monkeypatch.setattr(
        desktop_items,
        "_query_mime_type",
        lambda p: "text/plain" if p == note else "application/x-ms-shortcut",
    )
    monkeypatch.setattr(
        desktop_items,
        "_query_gio_mime",
        lambda m: (
            ("kate.desktop", ["kate.desktop", "micro.desktop"]) if m == "text/plain" else ("", [])
        ),
    )

    data = desktop_items.get_open_with_data(note, home_dir=home)
    assert data["ok"] is True
    assert data["file"]["mimeType"] == "text/plain"
    assert data["file"]["defaultAppId"] == "kate.desktop"
    assert data["file"]["defaultAppName"] == "Kate"

    by_id = {a["desktopId"]: a for a in data["apps"]}
    assert "kate.desktop" in by_id
    assert by_id["kate.desktop"]["isDefault"] is True
    assert by_id["kate.desktop"]["recommended"] is True
    assert by_id["micro.desktop"]["terminal"] is True
    assert by_id["micro.desktop"]["recommended"] is True
    assert "hidden-tool.desktop" not in by_id

    # Also verify Windows .lnk app Open With includes Sidr Hybrid Wine Runner
    lnk = desktop / "Game.lnk"
    lnk.write_bytes(_build_minimal_lnk(local_base_path=r"C:\Game\Game.exe"))
    lnk_data = desktop_items.get_open_with_data(lnk, home_dir=home)
    assert lnk_data["ok"] is True
    assert lnk_data["file"]["isApp"] is True
    lnk_ids = [a["desktopId"] for a in lnk_data["apps"] if a["recommended"]]
    assert "__sidr_hybrid_run__" in lnk_ids
    assert "kate.desktop" in lnk_ids


def test_launch_open_with_sets_default_and_wraps_terminal(
    tmp_path: pathlib.Path, monkeypatch
) -> None:
    home = tmp_path / "home"
    apps_dir = home / ".local" / "share" / "applications"
    apps_dir.mkdir(parents=True)
    micro_desk = apps_dir / "micro.desktop"
    micro_desk.write_text(
        "[Desktop Entry]\nType=Application\nName=Micro\nExec=micro %F\nTerminal=true\n",
        encoding="utf-8",
    )
    note = tmp_path / "Note.txt"
    note.write_text("hi", encoding="utf-8")

    calls: list[tuple[str, object]] = []
    monkeypatch.setattr(
        desktop_items,
        "set_default_app",
        lambda mime, did: calls.append(("default", (mime, did))) or True,
    )
    monkeypatch.setattr(
        desktop_items, "_resolve_terminal_argv", lambda inner: ["kitty", "-e", *inner]
    )
    monkeypatch.setattr(
        desktop_items.subprocess, "Popen", lambda argv, **kw: calls.append(("popen", argv))
    )

    rc = desktop_items.launch_open_with(
        note,
        desktop_id="micro.desktop",
        desktop_path=str(micro_desk),
        mime_type="text/plain",
        always_open=True,
        home_dir=home,
    )
    assert rc == 0
    assert ("default", ("text/plain", "micro.desktop")) in calls
    assert ("popen", ["kitty", "-e", "micro", str(note)]) in calls


def test_scan_desktop_resolves_all_file_type_icons(tmp_path: pathlib.Path) -> None:
    home = tmp_path / "home"
    desktop = home / "Desktop"
    desktop.mkdir(parents=True)

    (desktop / "Note.txt").write_text("hello", encoding="utf-8")
    (desktop / "Report.pdf").write_bytes(b"%PDF-1.4\n")
    (desktop / "script.py").write_text("print(1)\n", encoding="utf-8")
    (desktop / "archive.zip").write_bytes(b"PK\x03\x04")
    (desktop / "clip.mp4").write_bytes(b"\x00\x00\x00\x18ftypmp42")
    (desktop / "track.mp3").write_bytes(b"ID3")
    (desktop / "data.json").write_text("{}", encoding="utf-8")

    pics = desktop / "Pictures"
    pics.mkdir()
    custom_dir = desktop / "Custom"
    custom_dir.mkdir()
    (custom_dir / ".directory").write_text("[Desktop Entry]\nIcon=folder-red\n", encoding="utf-8")

    items = desktop_items.scan_desktop(desktop, home_dir=home)
    by_name = {it["name"]: it for it in items}

    assert by_name["Note.txt"]["iconPath"] == "text-plain"
    assert by_name["Report.pdf"]["iconPath"] == "application-pdf"
    assert by_name["script.py"]["iconPath"] == "text-x-python"
    assert by_name["archive.zip"]["iconPath"] == "application-zip"
    assert by_name["clip.mp4"]["iconPath"] == "video-mp4"
    assert by_name["track.mp3"]["iconPath"] == "audio-mpeg"
    assert by_name["data.json"]["iconPath"] == "application-json"
    assert by_name["Pictures"]["iconPath"] == "folder-pictures"
    assert by_name["Custom"]["iconPath"] == "folder-red"
