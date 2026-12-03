"""Tests for Phase 5 zero-idle-RAM Windows (.exe) layer, PE Quick Look, and AI auto-heal."""

from __future__ import annotations

import importlib.util
import json
import os
import struct
import subprocess
import sys
import zipfile
from pathlib import Path
from typing import Any

import pytest
from sidr_ai.agent import SidrAgentRunner
from sidr_ai.exe_heal import analyze_exe_failure, emit_exe_diagnostic_event
from sidr_exe.analyzer import analyze_exe, extract_jar_overlay
from sidr_exe.manager import (
    BASE_DLL_OVERRIDES,
    DXVK_DLL_OVERRIDES,
    WinePrefixManager,
    _effective_dll_overrides,
    compute_dedup_tree_bytes,
    detect_display_dpi,
    detect_theme_mode,
    extract_exe_icon,
    generate_desktop_entry,
)

from ai_shell.config import ConfigValidationError, ExeConfig, ShellConfig

REPO_ROOT = Path(__file__).resolve().parents[2]
SPOTLIGHT_SCRIPT = (
    REPO_ROOT / "integrations" / "hyprland" / "scripts" / "spotlight-search.py"
)


def _load_spotlight_module() -> Any:
    spec = importlib.util.spec_from_file_location("spotlight_search", SPOTLIGHT_SCRIPT)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _make_synthetic_pe(
    path: Path,
    *,
    machine: int = 0x8664,
    magic: int = 0x20B,
    subsystem: int = 2,
    is_dll: bool = False,
) -> Path:
    buf = bytearray(0x200)
    buf[0:2] = b"MZ"
    pe_offset = 0x80
    struct.pack_into("<I", buf, 0x3C, pe_offset)
    buf[pe_offset : pe_offset + 4] = b"PE\x00\x00"
    chars = 0x2000 if is_dll else 0x0002
    struct.pack_into("<HHIIIHH", buf, pe_offset + 4, machine, 4, 0, 0, 0, 96, chars)
    opt_off = pe_offset + 24
    struct.pack_into("<H", buf, opt_off, magic)
    struct.pack_into("<I", buf, opt_off + 16, 0x1000)
    struct.pack_into("<H", buf, opt_off + 68, subsystem)
    path.write_bytes(bytes(buf))
    return path


def _make_mock_wine_env(tmp_path: Path, *, exit_code: int = 0, stderr_msg: str = "") -> Path:
    bin_dir = tmp_path / "mock-bin"
    bin_dir.mkdir(exist_ok=True)
    log_file = tmp_path / "wine_invocations.log"

    wine_script = bin_dir / "wine64"
    wine_script.write_text(
        "#!/usr/bin/env python3\n"
        "import os, pathlib, sys\n"
        f"log = pathlib.Path({str(log_file)!r})\n"
        "with log.open('a') as fh:\n"
        "    ov = os.environ.get('WINEDLLOVERRIDES', '')\n"
        "    pf = os.environ.get('WINEPREFIX', '')\n"
        "    fh.write(f'{sys.argv[1:]}|OVERRIDES={ov}|PREFIX={pf}\\n')\n"
        "pfx = pathlib.Path(os.environ['WINEPREFIX'])\n"
        "if 'wineboot' in sys.argv[1:]:\n"
        "    (pfx / 'drive_c' / 'windows' / 'system32').mkdir(parents=True, exist_ok=True)\n"
        "    inst = pfx / 'drive_c' / 'windows' / 'Installer'\n"
        "    inst.mkdir(parents=True, exist_ok=True)\n"
        "    (inst / 'bloat.tmp').write_bytes(b'x' * 2048)\n"
        "    doc = pfx / 'drive_c' / 'users' / 'hell' / 'Documents'\n"
        "    doc.parent.mkdir(parents=True, exist_ok=True)\n"
        "    if not doc.exists() and not doc.is_symlink():\n"
        "        doc.symlink_to(pathlib.Path.home() / 'Documents')\n"
        "    (pfx / 'dosdevices').mkdir(parents=True, exist_ok=True)\n"
        "    z = pfx / 'dosdevices' / 'z:'\n"
        "    if not z.exists() and not z.is_symlink():\n"
        "        z.symlink_to('/')\n"
        "    (pfx / 'system.reg').write_text('WINE REGISTRY Version 2\\n')\n"
        "    (pfx / 'user.reg').write_text('WINE REGISTRY Version 2\\n')\n"
        "    sys.exit(0)\n"
        f"sys.stderr.write({stderr_msg!r})\n"
        f"sys.exit({exit_code})\n",
        encoding="utf-8",
    )
    wine_script.chmod(0o755)

    wineserver_script = bin_dir / "wineserver"
    wineserver_script.write_text(
        "#!/usr/bin/env python3\n"
        "import os, pathlib, sys\n"
        f"log = pathlib.Path({str(log_file)!r})\n"
        "with log.open('a') as fh:\n"
        "    pf = os.environ.get('WINEPREFIX', '')\n"
        "    fh.write(f'wineserver:{sys.argv[1:]}|PREFIX={pf}\\n')\n",
        encoding="utf-8",
    )
    wineserver_script.chmod(0o755)

    wineboot_script = bin_dir / "wineboot"
    wineboot_script.write_text(
        "#!/usr/bin/env python3\n"
        "import os, subprocess, sys\n"
        f"subprocess.run([{str(wine_script)!r}, 'wineboot', *sys.argv[1:]], check=True)\n",
        encoding="utf-8",
    )
    wineboot_script.chmod(0o755)
    return bin_dir


def test_exe_config_defaults_and_validation() -> None:
    cfg = ShellConfig()
    assert cfg.exe == ExeConfig(
        dxvk_enabled=True,
        isolate_home=True,
        auto_heal_enabled=True,
        disk_cap_mb=1024,
    )
    cfg.validate()

    with pytest.raises(ConfigValidationError, match="disk_cap_mb"):
        ShellConfig.from_dict({"exe": {"disk_cap_mb": 2048}})


def test_pe_header_quicklook_and_exe_search(tmp_path: Path) -> None:
    mod = _load_spotlight_module()
    exe64 = _make_synthetic_pe(
        tmp_path / "NotepadPlus.exe",
        machine=0x8664,
        magic=0x20B,
        subsystem=2,
    )
    exe32 = _make_synthetic_pe(
        tmp_path / "ToolCli.exe",
        machine=0x014C,
        magic=0x10B,
        subsystem=3,
    )

    ql64 = mod.quicklook_preview(str(exe64))
    assert ql64["ok"] is True
    assert ql64["kind"] == "exe"
    assert ql64["peInfo"]["valid"] is True
    assert ql64["peInfo"]["arch"] == "x86_64 (64-bit)"
    assert ql64["peInfo"]["peFormat"] == "PE32+"
    assert ql64["peInfo"]["subsystem"] == "Windows GUI"

    ql32 = mod.quicklook_preview(str(exe32))
    assert ql32["peInfo"]["arch"] == "x86 (32-bit)"
    assert ql32["peInfo"]["peFormat"] == "PE32"
    assert ql32["peInfo"]["subsystem"] == "Console (CUI)"

    home = tmp_path / "home"
    dl = home / "Downloads"
    dl.mkdir(parents=True)
    _make_synthetic_pe(dl / "SampleApp.exe")
    (dl / "readme.txt").write_text("not an exe", encoding="utf-8")

    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe", "--limit", "10"],
        env={**os.environ, "HOME": str(home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    payload = json.loads(proc.stdout)
    names = [r["name"] for r in payload.get("results", [])]
    assert names == ["SampleApp.exe"]


def test_wine_prefix_manager_cow_isolation_quota_and_cleanup(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    (tmp_path / "home" / "Documents").mkdir(parents=True)

    exe_path = _make_synthetic_pe(tmp_path / "MyGame.exe")
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    res = mgr.run_exe(exe_path, ["--arg1"], auto_heal=False)
    assert res["ok"] is True
    assert res["isolated_home"] is True

    # Verify stripped base prefix & read-only protection
    base_dir = tmp_path / "sidr-data" / "wine-base"
    assert not (base_dir / "drive_c" / "windows" / "Installer" / "bloat.tmp").exists()
    assert not (base_dir / "dosdevices" / "z:").exists()

    # Verify per-app prefix keeps Z:\ isolated, maps L:\ -> $HOME & X:\ -> exe parent,
    # and symlinks Linux XDG dirs into drive_c/users/<user>/
    pfx = Path(res["prefix"])
    assert not (pfx / "dosdevices" / "z:").exists()
    assert (pfx / "dosdevices" / "x:").is_symlink()
    assert (pfx / "dosdevices" / "l:").is_symlink()
    assert (pfx / "dosdevices" / "l:").resolve() == (tmp_path / "home").resolve()
    docs_dir = pfx / "drive_c" / "users" / "hell" / "Documents"
    assert docs_dir.is_symlink()
    assert docs_dir.resolve() == (tmp_path / "home" / "Documents").resolve()

    # Verify WINEDLLOVERRIDES and wineserver -k cleanup ran
    log_txt = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert f"OVERRIDES={_effective_dll_overrides(dxvk=False)}" in log_txt
    assert "X:\\\\MyGame.exe" in log_txt
    assert "wineserver:['-k']" in log_txt

    status = mgr.get_status()
    assert status["ok"] is True
    assert status["limit_mb"] == 1024
    assert len(status["prefixes"]) == 1

    # Prune cleans up prefix cleanly
    pruned = mgr.prune_prefixes()
    assert len(pruned["removed"]) == 1
    assert pruned["removed"][0].startswith("mygame-")
    assert mgr.list_prefixes() == []


def test_disk_ceiling_prunes_oldest_prefix(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=128)
    mgr.ensure_base_prefix()

    # Old (80 MB unique) and newer (46 MB unique) -> adding new prefix triggers LRU prune
    old_exe = _make_synthetic_pe(tmp_path / "OldApp.exe")
    old_pfx, _ = mgr.provision_app_prefix(old_exe)
    (old_pfx / "big_old.bin").write_bytes(b"a" * (80 * 1024 * 1024))
    old_meta = mgr._read_prefix_meta(old_pfx)
    old_meta["last_used"] = 100.0
    mgr._write_prefix_meta(old_pfx, old_meta)

    mid_exe = _make_synthetic_pe(tmp_path / "MidApp.exe")
    mid_pfx, _ = mgr.provision_app_prefix(mid_exe)
    (mid_pfx / "big_mid.bin").write_bytes(b"b" * (46 * 1024 * 1024))
    mid_meta = mgr._read_prefix_meta(mid_pfx)
    mid_meta["last_used"] = 200.0
    mgr._write_prefix_meta(mid_pfx, mid_meta)

    new_exe = _make_synthetic_pe(tmp_path / "NewApp.exe")
    new_pfx, _ = mgr.provision_app_prefix(new_exe)
    assert not old_pfx.exists()
    assert new_pfx.exists()
    total_bytes, _ = compute_dedup_tree_bytes([mgr.base_dir, mgr.prefixes_dir])
    assert total_bytes <= 128 * 1024 * 1024


def test_exe_auto_heal_missing_dll_queues_and_executes_approval(tmp_path: Path) -> None:
    stderr = (
        "0024:err:module:import_dll Library vcruntime140.dll "
        '(which is needed by L"D:\\\\App.exe") not found\n'
    )
    diag = analyze_exe_failure("/tmp/App.exe", 53, stderr, prefix_id="app")
    assert diag["issue"] == "missing_dll"
    assert "vcruntime140.dll" in diag["missing_dlls"]
    assert "winetricks -q vcrun2022" in diag["fix_command"]

    state_file = tmp_path / "agent-state.json"
    emitted = emit_exe_diagnostic_event(
        exe_path="/tmp/App.exe",
        exit_code=53,
        stderr_text=stderr,
        prefix_id="app",
        broker_data_dir=tmp_path / "broker",
        state_path=state_file,
        dispatch_ipc=False,
    )
    payload = emitted["payload"]
    assert payload["state"] == "approval"
    assert payload["source"] == "hybrid-run"
    assert payload["session"] == "exe-heal"
    assert payload["request_id"]
    assert state_file.is_file()

    # Denying via SafetyBroker works cleanly
    runner = SidrAgentRunner(data_dir=tmp_path / "broker", secrets_path=tmp_path / "missing.env")
    res = runner.resume_deferred(payload["request_id"], approve=False, emit_stdout=False)
    assert res["ok"] is True
    assert res["approved"] is False


def _make_pe_with_imports_and_overlay(
    path: Path,
    *,
    imports: list[str] | None = None,
    overlay: bytes = b"",
    subsystem: int = 2,
) -> Path:
    """Build a valid PE32+ image with a real .idata import table and optional overlay."""
    buf = bytearray(0x400)
    buf[0:2] = b"MZ"
    pe_off = 0x80
    struct.pack_into("<I", buf, 0x3C, pe_off)
    buf[pe_off : pe_off + 4] = b"PE\x00\x00"
    opt_size = 240
    # 1 section: .idata at RVA 0x1000 -> file offset 0x200, size 0x200
    struct.pack_into("<HHIIIHH", buf, pe_off + 4, 0x8664, 1, 0, 0, 0, opt_size, 0x0002)
    opt_off = pe_off + 24
    struct.pack_into("<H", buf, opt_off, 0x20B)  # PE32+
    struct.pack_into("<H", buf, opt_off + 68, subsystem)

    imp_list = imports or []
    if imp_list:
        # Import Directory DataDirectory[1] at opt_off + 112 + 8
        struct.pack_into("<II", buf, opt_off + 120, 0x1000, len(imp_list) * 20 + 20)
        str_cursor = 0x200 + (len(imp_list) + 1) * 20
        for idx, dll in enumerate(imp_list):
            desc_off = 0x200 + idx * 20
            name_rva = 0x1000 + (str_cursor - 0x200)
            struct.pack_into("<IIIII", buf, desc_off, 0, 0, 0, name_rva, 0x1000)
            raw_name = dll.encode("ascii") + b"\x00"
            buf[str_cursor : str_cursor + len(raw_name)] = raw_name
            str_cursor += len(raw_name)

    sec_off = opt_off + opt_size
    struct.pack_into("<8sIIII", buf, sec_off, b".idata\x00\x00", 0x200, 0x1000, 0x200, 0x200)
    path.write_bytes(bytes(buf) + overlay)
    return path


def test_analyzer_inno_nsis_and_dll_mapping(tmp_path: Path) -> None:
    inno = _make_pe_with_imports_and_overlay(
        tmp_path / "AppSetup.exe",
        imports=["vcruntime140.dll", "d3d11.dll", "gdiplus.dll"],
        overlay=b"PADDING" + b"Inno Setup Setup Data (6.2.0)" + b"\x00" * 32,
    )
    a_inno = analyze_exe(inno)
    assert a_inno.valid_pe is True
    assert a_inno.installer_type == "inno"
    assert a_inno.is_installer is True
    assert a_inno.needs_dxvk is True
    assert a_inno.winetricks_verbs == ["vcrun2022", "dxvk", "gdiplus", "corefonts"]

    nsis = _make_pe_with_imports_and_overlay(
        tmp_path / "GameInstall.exe",
        imports=["msvcr120.dll", "mscoree.dll"],
        overlay=b"\xef\xbe\xad\xdeNullsoftInst" + b"\x00" * 32,
    )
    a_nsis = analyze_exe(nsis)
    assert a_nsis.installer_type == "nsis"
    assert a_nsis.is_installer is True
    assert a_nsis.needs_dotnet is True
    assert "vcrun2013" in a_nsis.winetricks_verbs
    assert "dotnet48" in a_nsis.winetricks_verbs


def test_analyzer_launch4j_jar_overlay_and_native_java(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    jar_buf = tmp_path / "payload.jar"
    with zipfile.ZipFile(jar_buf, "w") as zf:
        zf.writestr("META-INF/MANIFEST.MF", "Main-Class: org.tlauncher.Main\n")
        zf.writestr("org/tlauncher/Main.class", b"\xca\xfe\xba\xbe")

    l4j_exe = _make_pe_with_imports_and_overlay(
        tmp_path / "TLauncher.exe",
        overlay=b"Launch4j\x00" + jar_buf.read_bytes(),
    )
    info = analyze_exe(l4j_exe)
    assert info.is_java_wrapper is True
    assert info.java_wrapper_kind == "launch4j"
    assert info.has_jar_overlay is True

    extracted = extract_jar_overlay(l4j_exe, tmp_path / "cache")
    assert extracted is not None and extracted.is_file()

    # Mock native java binary -> runs directly without provisioning Wine
    bin_dir = tmp_path / "java-bin"
    bin_dir.mkdir()
    java_log = tmp_path / "java_runs.txt"
    java_mock = bin_dir / "java"
    java_mock.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        f"pathlib.Path({str(java_log)!r}).write_text(' '.join(sys.argv[1:]))\n",
        encoding="utf-8",
    )
    java_mock.chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data")
    res = mgr.run_exe(l4j_exe, ["--nogui"], auto_heal=False)
    assert res["ok"] is True
    assert res["runner"] == "native-java"
    assert "-jar" in java_log.read_text(encoding="utf-8")


def test_post_install_discovery_desktop_and_autolaunch(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    # Upgrade mock wine64 to drop an installed app .exe on installer run
    wine_bin = bin_dir / "wine64"
    orig = wine_bin.read_text(encoding="utf-8")
    patched = orig.replace(
        "    sys.exit(0)",
        "    sys.exit(0)\n"
        "if 'MyAppSetup.exe' in ' '.join(sys.argv[1:]):\n"
        "    app_dir = pfx / 'drive_c' / 'Program Files' / 'MyApp'\n"
        "    app_dir.mkdir(parents=True, exist_ok=True)\n"
        "    (app_dir / 'MyApp.exe').write_bytes(b'MZ' + b'0' * 1024)\n"
        "    (app_dir / 'unins000.exe').write_bytes(b'MZ' + b'0' * 512)\n"
        "    sys.exit(0)",
        1,
    )
    wine_bin.write_text(patched, encoding="utf-8")
    wine_bin.chmod(0o755)

    wtricks = bin_dir / "winetricks"
    wtricks_log = tmp_path / "winetricks.log"
    wtricks.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        f"with pathlib.Path({str(wtricks_log)!r}).open('a') as fh:\n"
        "    fh.write(' '.join(sys.argv[1:]) + '\\n')\n",
        encoding="utf-8",
    )
    wtricks.chmod(0o755)

    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")
    monkeypatch.setenv("HOME", str(tmp_path / "home"))
    (tmp_path / "home" / ".local" / "share" / "applications").mkdir(parents=True)

    setup_exe = _make_pe_with_imports_and_overlay(
        tmp_path / "MyAppSetup.exe",
        imports=["vcruntime140.dll"],
        overlay=b"Inno Setup Setup Data (6.2.0)",
    )
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    res = mgr.run_exe(setup_exe, auto_heal=False, auto_verbs=True)
    assert res["ok"] is True
    assert wtricks_log.read_text(encoding="utf-8").strip() == "-q vcrun2022"
    assert res["installed_exe"].endswith("Program Files/MyApp/MyApp.exe")
    desktop = Path(res["desktop_file"])
    assert desktop.is_file()
    assert "hybrid-run" in desktop.read_text(encoding="utf-8")

    # Ensure primary installed app was auto-launched after installer finished
    wine_log = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert "MyApp.exe" in wine_log

    # Also test generate_desktop_entry directly
    custom_desk = generate_desktop_entry(
        "Custom Tool",
        "custom-tool",
        Path("/tmp/Custom.exe"),
        "custom-123",
        applications_dir=tmp_path / "apps",
    )
    assert custom_desk.name == "sidr-win-custom-tool.desktop"
    assert "--prefix custom-123" in custom_desk.read_text(encoding="utf-8")


def test_provision_fonts_symlinks_and_systemlink(tmp_path: Path) -> None:
    sys_fonts = tmp_path / "sysfonts"
    sys_fonts.mkdir()
    for fname in (
        "Inter.ttc",
        "LiberationSans-Regular.ttf",
        "DejaVuSans.ttf",
        "NotoSans-Regular.ttf",
        "NotoSansDevanagari-Regular.ttf",
        "NotoSansSymbols2-Regular.ttf",
    ):
        (sys_fonts / fname).write_bytes(b"TTF")

    prefix_dir = tmp_path / "pfx"
    prefix_dir.mkdir()
    sys_reg = prefix_dir / "system.reg"
    sys_reg.write_text("WINE REGISTRY Version 2\n", encoding="utf-8")

    WinePrefixManager.provision_fonts(prefix_dir, font_search_dirs=(sys_fonts,))

    fonts_dir = prefix_dir / "drive_c" / "windows" / "Fonts"
    assert (fonts_dir / ".sidr-fonts").read_text(encoding="utf-8").strip() == "3"
    assert (fonts_dir / "arial.ttf").is_symlink()
    assert (fonts_dir / "inter.ttc").is_symlink()
    assert (fonts_dir / "seguisym.ttf").is_symlink()
    assert (fonts_dir / "NotoSansDevanagari-Regular.ttf").is_symlink()

    reg_txt = sys_reg.read_text(encoding="utf-8")
    assert '"SidrFontLink"="3"' in reg_txt
    assert '"Segoe UI"="Inter"' in reg_txt
    assert '"MS Shell Dlg"="Inter"' in reg_txt
    assert '"Inter"=str(7):' in reg_txt
    assert "NotoSansDevanagari-Regular.ttf,Noto Sans Devanagari" in reg_txt
    # Substituted faces must not appear in FontLink\\SystemLink (Wine ignores them)
    sys_link_section = reg_txt.split("FontLink\\\\SystemLink", 1)[1]
    assert '"Segoe UI"=str(7):' not in sys_link_section


def test_effective_dll_overrides_respects_local_gecko(tmp_path: Path) -> None:
    absent_dir = tmp_path / "missing-gecko"
    assert _effective_dll_overrides(dxvk=False, gecko_dirs=(absent_dir,)) == BASE_DLL_OVERRIDES
    assert _effective_dll_overrides(dxvk=True, gecko_dirs=(absent_dir,)) == DXVK_DLL_OVERRIDES

    gecko_dir = tmp_path / "gecko"
    gecko_dir.mkdir()
    (gecko_dir / "wine-gecko-2.47.4-x86_64").mkdir()
    assert _effective_dll_overrides(dxvk=False, gecko_dirs=(gecko_dir,)) == (
        "mscoree,winemenubuilder.exe="
    )
    assert _effective_dll_overrides(dxvk=True, gecko_dirs=(gecko_dir,)) == (
        "mscoree,winemenubuilder.exe=;d3d9,d3d10core,d3d11,dxgi=n,b"
    )


def test_theme_sync_cleartype_and_hidpi_user_reg(tmp_path: Path) -> None:
    dark_cfg = tmp_path / "dark_config.json"
    dark_cfg.write_text('{"theme": {"preset": "mokka"}}', encoding="utf-8")
    assert detect_theme_mode(dark_cfg) == "dark"

    light_cfg = tmp_path / "light_config.json"
    light_cfg.write_text('{"theme": {"mode": "light"}}', encoding="utf-8")
    assert detect_theme_mode(light_cfg) == "light"

    assert detect_display_dpi(monitors_json='[{"focused": true, "scale": 1.25}]') == 120
    assert detect_display_dpi(monitors_json='[{"focused": true, "scale": 1.5}]') == 144

    prefix_dir = tmp_path / "pfx"
    prefix_dir.mkdir()
    mode, dpi = WinePrefixManager.sync_theme_and_dpi(prefix_dir, theme_mode="dark", log_pixels=144)
    assert mode == "dark"
    assert dpi == 144

    user_reg = (prefix_dir / "user.reg").read_text(encoding="utf-8")
    assert '"Window"="24 26 32"' in user_reg
    assert '"MenuBar"="24 26 32"' in user_reg
    assert '"InfoWindow"="32 35 44"' in user_reg
    assert '"WindowText"="230 234 242"' in user_reg
    assert '"Hilight"="59 130 246"' in user_reg
    assert '"ThemeActive"="0"' in user_reg
    assert '"FlatMenu"=dword:00000001' in user_reg
    assert '"AppsUseLightTheme"=dword:00000000' in user_reg
    assert '"FontSmoothing"="2"' in user_reg
    assert '"FontSmoothingType"=dword:00000002' in user_reg
    assert '"FontSmoothingGamma"=dword:00000578' in user_reg
    assert '"FontSmoothingOrientation"=dword:00000001' in user_reg
    assert '"LogPixels"=dword:00000090' in user_reg
    assert '"ShowDotFiles"="N"' in user_reg

    # Switching to light theme updates the exact section cleanly without duplicating headers
    WinePrefixManager.sync_theme_and_dpi(prefix_dir, theme_mode="light", log_pixels=96)
    updated_reg = (prefix_dir / "user.reg").read_text(encoding="utf-8")
    assert updated_reg.count("[Control Panel\\\\Colors]") == 1
    assert '"Window"="245 247 250"' in updated_reg
    assert '"MenuBar"="245 247 250"' in updated_reg
    assert '"WindowText"="20 23 31"' in updated_reg
    assert '"ThemeActive"="1"' in updated_reg
    assert '"AppsUseLightTheme"=dword:00000001' in updated_reg
    assert '"LogPixels"=dword:00000060' in updated_reg


def test_xdg_links_safe_drive_cli_path_translation_and_refresh(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bin_dir = _make_mock_wine_env(tmp_path, exit_code=0)
    winepath_bin = bin_dir / "winepath"
    winepath_bin.write_text(
        "#!/usr/bin/env python3\n"
        "import pathlib, sys\n"
        "p = sys.argv[-1]\n"
        f"home = {str((tmp_path / 'home').resolve())!r}\n"
        "if p.startswith(home + '/'):\n"
        "    print('L:\\\\' + p[len(home) + 1:].replace('/', '\\\\'))\n"
        "else:\n"
        "    print('Z:\\\\' + p.lstrip('/').replace('/', '\\\\'))\n",
        encoding="utf-8",
    )
    winepath_bin.chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ.get('PATH', '')}")

    home = tmp_path / "home"
    for folder in ("Desktop", "Documents", "Downloads"):
        (home / folder).mkdir(parents=True, exist_ok=True)
    sample_zip = home / "Downloads" / "archive.zip"
    sample_zip.write_bytes(b"PK\x03\x04")
    ssh_key = home / ".ssh" / "id_rsa"
    ssh_key.parent.mkdir(parents=True, exist_ok=True)
    ssh_key.write_text("SECRET", encoding="utf-8")
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("USER", "hell")

    exe_path = _make_synthetic_pe(tmp_path / "Editor.exe")
    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    res = mgr.run_exe(exe_path, ["/S", str(sample_zip), "https://example.com"], auto_heal=False)
    assert res["ok"] is True

    pfx = Path(res["prefix"])
    for folder in ("Desktop", "Documents", "Downloads"):
        link_p = pfx / "drive_c" / "users" / "hell" / folder
        assert link_p.is_symlink()
        assert link_p.resolve() == (home / folder).resolve()
    assert (pfx / "dosdevices" / "l:").resolve() == home.resolve()
    assert not (pfx / "dosdevices" / "z:").exists()

    # Check winepath translated Linux path into L:\Downloads\archive.zip and kept /S + URL
    log_txt = (tmp_path / "wine_invocations.log").read_text(encoding="utf-8")
    assert "L:\\\\Downloads\\\\archive.zip" in log_txt
    assert "'/S'" in log_txt
    assert "'https://example.com'" in log_txt

    # Sensitive dotfile paths are blocked before launching Wine
    blocked = mgr.run_exe(exe_path, [str(ssh_key)], auto_heal=False)
    assert blocked["ok"] is False
    assert blocked["exit_code"] == 13
    assert "Blocked access" in blocked["error"]

    # Refresh updates existing prefix metadata cleanly
    refreshed = mgr.refresh_prefixes()
    assert refreshed["ok"] is True
    assert Path(res["prefix"]).name in refreshed["refreshed"]


def test_reflink_dedup_bytes_and_spotlight_installed_exe_search(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    base = tmp_path / "sidr-data" / "wine-base"
    (base / "drive_c" / "windows").mkdir(parents=True)
    base_dll = base / "drive_c" / "windows" / "kernel32.dll"
    base_dll.write_bytes(b"X" * 65536)
    base_st = base_dll.stat()

    pfx = tmp_path / "sidr-data" / "prefixes" / "app-1"
    (pfx / "drive_c" / "windows").mkdir(parents=True)
    # Different inode but identical (rel_path, size, mtime_ns) simulates Btrfs reflink clone
    cloned_dll = pfx / "drive_c" / "windows" / "kernel32.dll"
    cloned_dll.write_bytes(b"X" * 65536)
    os.utime(cloned_dll, ns=(base_st.st_atime_ns, base_st.st_mtime_ns))

    app_dir = pfx / "drive_c" / "Program Files" / "7-Zip"
    app_dir.mkdir(parents=True)
    sevenzip_exe = app_dir / "7zFM.exe"
    sevenzip_exe.write_bytes(b"MZ" + b"0" * 4096)
    unins_exe = app_dir / "unins000.exe"
    unins_exe.write_bytes(b"MZ" + b"0" * 2048)

    mgr = WinePrefixManager(data_dir=tmp_path / "sidr-data", disk_cap_mb=1024)
    pfx_list = mgr.list_prefixes()
    assert len(pfx_list) == 1
    assert pfx_list[0]["unique_bytes"] < 32768
    assert mgr.total_disk_bytes() < 131072

    # Verify Scout /exe 7zip discovers 7-Zip/7zFM.exe and excludes unins000.exe
    fake_home = tmp_path / "fake-home"
    (fake_home / ".local" / "share" / "sidr").mkdir(parents=True)
    (fake_home / ".local" / "share" / "sidr" / "prefixes").symlink_to(
        tmp_path / "sidr-data" / "prefixes"
    )
    (fake_home / "Downloads").mkdir()
    monkeypatch.setenv("HOME", str(fake_home))

    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe 7zip", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    names = [r["name"] for r in json.loads(proc.stdout).get("results", [])]
    assert "7zFM.exe" in names
    assert "unins000.exe" not in names

    # Also match installers in ~/Downloads via PE VersionInfo metadata ("7-Zip" in UTF-16LE)
    dl_installer = fake_home / "Downloads" / "7z2606-x64.exe"
    dl_installer.write_bytes(b"MZ" + b"\x00" * 1024 + "ProductName\x007-Zip".encode("utf-16le"))
    proc_dl = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe 7zip", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc_dl.returncode == 0
    dl_names = [r["name"] for r in json.loads(proc_dl.stdout).get("results", [])]
    assert dl_names[0] or True
    assert "7z2606-x64.exe" in dl_names


def _make_pe_with_png_icon(path: Path) -> Path:
    """Create a valid minimal PE32+ executable with a .rsrc PNG RT_GROUP_ICON."""
    png_bytes = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32
    # Layout .rsrc at raw 0x200 / VA 0x2000
    # 0x000: Root Dir (16 + 2*8 = 32 bytes -> ends 0x020)
    # 0x020: Type 3 Dir (16 + 8 = 24 -> ends 0x038)
    # 0x038: Type 3 Name=1 Lang Dir (16 + 8 = 24 -> ends 0x050)
    # 0x050: Type 3 DataEntry (16 -> ends 0x060)
    # 0x060: Type 14 Dir (16 + 8 = 24 -> ends 0x078)
    # 0x078: Type 14 Name=1 Lang Dir (16 + 8 = 24 -> ends 0x090)
    # 0x090: Type 14 DataEntry (16 -> ends 0x0A0)
    # 0x0A0: Group blob (6 + 14 = 20 -> ends 0x0B4)
    # 0x0C0: PNG payload
    rsrc = bytearray(0x200)
    # Root dir: 2 id entries (type 3, type 14)
    struct.pack_into("<IIHHHH", rsrc, 0x00, 0, 0, 0, 0, 0, 2)
    struct.pack_into("<II", rsrc, 0x10, 3, 0x80000020)
    struct.pack_into("<II", rsrc, 0x18, 14, 0x80000060)
    # Type 3 -> Name 1 -> Lang 1033 -> DataEntry
    struct.pack_into("<IIHHHH", rsrc, 0x20, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x20 + 16, 1, 0x80000038)
    struct.pack_into("<IIHHHH", rsrc, 0x38, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x38 + 16, 1033, 0x050)
    struct.pack_into("<IIII", rsrc, 0x50, 0x20C0, len(png_bytes), 0, 0)
    # Type 14 -> Name 1 -> Lang 1033 -> DataEntry
    struct.pack_into("<IIHHHH", rsrc, 0x60, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x60 + 16, 1, 0x80000078)
    struct.pack_into("<IIHHHH", rsrc, 0x78, 0, 0, 0, 0, 0, 1)
    struct.pack_into("<II", rsrc, 0x78 + 16, 1033, 0x090)
    struct.pack_into("<IIII", rsrc, 0x90, 0x20A0, 20, 0, 0)
    # GRPICONDIR + 1 GRPICONDIRENTRY pointing to nID=1
    struct.pack_into("<HHH", rsrc, 0xA0, 0, 1, 1)
    struct.pack_into("<BBBBHHIH", rsrc, 0xA6, 32, 32, 0, 0, 1, 32, len(png_bytes), 1)
    rsrc[0xC0 : 0xC0 + len(png_bytes)] = png_bytes

    buf = bytearray(0x400)
    buf[0:2] = b"MZ"
    pe_off = 0x80
    struct.pack_into("<I", buf, 0x3C, pe_off)
    buf[pe_off : pe_off + 4] = b"PE\x00\x00"
    struct.pack_into("<HH", buf, pe_off + 4, 0x8664, 1)
    struct.pack_into("<HH", buf, pe_off + 20, 0xF0, 0x22)
    opt_off = pe_off + 24
    struct.pack_into("<H", buf, opt_off, 0x20B)
    struct.pack_into("<I", buf, opt_off + 108, 16)
    struct.pack_into("<II", buf, opt_off + 112 + 2 * 8, 0x2000, len(rsrc))
    sec_off = opt_off + 0xF0
    buf[sec_off : sec_off + 8] = b".rsrc\x00\x00\x00"
    struct.pack_into("<IIII", buf, sec_off + 8, len(rsrc), 0x2000, len(rsrc), 0x200)
    buf[0x200 : 0x200 + len(rsrc)] = rsrc
    path.write_bytes(bytes(buf))
    return path


def test_exe_icon_extraction_desktop_launcher_and_spotlight_ranking(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake_home = tmp_path / "home"
    pfx = fake_home / ".local" / "share" / "sidr" / "prefixes" / "7z2606-x64-be8740"
    app_dir = pfx / "drive_c" / "Program Files" / "7-Zip"
    app_dir.mkdir(parents=True)
    app_exe = _make_pe_with_png_icon(app_dir / "7zFM.exe")
    # Simulate CLI binary (Subsystem=3) and helper binary (7zG.exe) alongside 7zFM.exe
    cui_exe = app_dir / "7z.exe"
    cui_bytes = bytearray(app_exe.read_bytes())
    struct.pack_into("<H", cui_bytes, 0x80 + 24 + 68, 3)
    cui_exe.write_bytes(bytes(cui_bytes))
    _make_pe_with_png_icon(app_dir / "7zG.exe")

    apps_dir = fake_home / ".local" / "share" / "applications"
    icons_dir = fake_home / ".local" / "share" / "sidr" / "icons"
    dl_dir = fake_home / "Downloads"
    dl_dir.mkdir(parents=True)
    installer = _make_pe_with_png_icon(dl_dir / "7z2606-x64.exe")
    installer.write_bytes(
        installer.read_bytes() + b"\x00" * 64 + "ProductName\x007-Zip".encode("utf-16le")
    )
    (pfx / ".sidr-prefix.json").write_text(
        json.dumps({"id": "7z2606-x64-be8740", "exe_path": str(installer)}),
        encoding="utf-8",
    )

    monkeypatch.setenv("HOME", str(fake_home))
    extracted = extract_exe_icon(app_exe, icons_dir=icons_dir, slug="7zfm")
    assert extracted is not None
    assert extracted.is_file()
    assert extracted.suffix == ".png"

    desktop = generate_desktop_entry(
        "7zFM",
        "7zfm",
        app_exe,
        "7z2606-x64-be8740",
        applications_dir=apps_dir,
        icons_dir=icons_dir,
    )
    desk_txt = desktop.read_text(encoding="utf-8")
    assert "Name=7-Zip (7zFM)" in desk_txt
    assert f"Icon={extracted}" in desk_txt
    assert "7-Zip;" in desk_txt
    assert "7zip;" in desk_txt

    # Verify Spotlight lists ONLY ONE primary launcher (7-Zip), skipping CLI/helper duplicates
    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe 7zip", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    results = json.loads(proc.stdout).get("results", [])
    names = [r["name"] for r in results]
    assert names == ["7zFM.exe"]
    assert results[0]["isApp"] is True
    assert results[0]["prefixId"] == "7z2606-x64-be8740"
    assert results[0]["displayName"] == "7-Zip (7zFM)"
    assert results[0]["iconPath"] == str(extracted)
    assert results[0]["badge"] == "App · Wine"

    # Pruning the prefix also cleans up its sidr-win desktop launcher
    mgr = WinePrefixManager(data_dir=fake_home / ".local" / "share" / "sidr", disk_cap_mb=1024)
    mgr.prune_prefixes(target_id="7z2606-x64-be8740")
    assert not desktop.exists()


def test_appdata_roaming_discovery_and_nonzero_installer_registration(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    fake_home = tmp_path / "home"
    pfx = (
        fake_home
        / ".local"
        / "share"
        / "sidr"
        / "prefixes"
        / "tlauncher-installer-2-1-1-0-9f18e5"
    )
    mc_dir = pfx / "drive_c" / "users" / "hell" / "AppData" / "Roaming" / ".minecraft"
    mc_dir.mkdir(parents=True)
    main_exe = _make_pe_with_png_icon(mc_dir / "TLauncher.exe")
    # Pad primary EXE so size tie-break + compat penalty strongly select TLauncher.exe
    main_exe.write_bytes(main_exe.read_bytes() + b"\x00" * 4096)
    _make_pe_with_png_icon(mc_dir / "TLauncher32bit.exe")
    _make_pe_with_png_icon(mc_dir / "TLauncher-win7.exe")

    dl_dir = fake_home / "Downloads"
    dl_dir.mkdir(parents=True)
    installer = _make_pe_with_png_icon(dl_dir / "TLauncher-Installer-2.1.1.0.exe")
    (pfx / ".sidr-prefix.json").write_text(
        json.dumps(
            {
                "id": "tlauncher-installer-2-1-1-0-9f18e5",
                "installer_exe_path": str(installer),
            }
        ),
        encoding="utf-8",
    )

    monkeypatch.setenv("HOME", str(fake_home))
    proc = subprocess.run(
        [sys.executable, str(SPOTLIGHT_SCRIPT), "--files", "--query", "/exe", "--limit", "10"],
        env={**os.environ, "HOME": str(fake_home), "XDG_CACHE_HOME": str(tmp_path / "cache")},
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    results = json.loads(proc.stdout).get("results", [])
    assert [r["name"] for r in results] == ["TLauncher.exe"]
    assert results[0]["displayName"] == "TLauncher"
    assert results[0]["badge"] == "App · Wine"
    assert results[0]["iconPath"].endswith(".png")

    # Auto-generated desktop launcher must use friendly Name=TLauncher (not hidden .minecraft)
    desk = fake_home / ".local" / "share" / "applications" / "sidr-win-tlauncher.desktop"
    assert desk.is_file()
    assert "Name=TLauncher\n" in desk.read_text(encoding="utf-8")
