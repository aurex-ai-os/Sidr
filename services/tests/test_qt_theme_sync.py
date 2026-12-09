"""Tests for the opt-in, non-destructive qt6ct integration."""

from __future__ import annotations

from pathlib import Path
from types import SimpleNamespace

from ai_shell import qt_theme_sync
from ai_shell.qt_theme_sync import sync_gtk_scheme, sync_qt6ct


def _palette() -> dict[str, str]:
    return {
        "background": "#101214",
        "surface": "#191D21",
        "surfaceElevated": "#252B31",
        "textPrimary": "#F2F4F6",
        "textSecondary": "#B4BBC3",
        "accent": "#64748B",
        "accentHover": "#7C8BA0",
        "accentForeground": "#FFFFFF",
        "border": "#3A424A",
        "success": "#43C982",
        "warning": "#F5B942",
        "danger": "#FF667A",
        "selection": "#33648B",
        "hover": "#20252A",
    }


def test_qt6ct_sync_preserves_settings_and_restores_previous_palette(tmp_path: Path) -> None:
    config = tmp_path / "qt6ct.conf"
    data = tmp_path / "sidr-data"
    config.write_text(
        "[Appearance]\ncolor_scheme_path=/home/test/Original.conf\n"
        "custom_palette=false\nstyle=kvantum\n\n[Fonts]\ngeneral=Inter\n",
        encoding="utf-8",
    )

    message = sync_qt6ct(True, _palette(), config_path=config, data_dir=data)
    enabled = config.read_text(encoding="utf-8")
    assert "Qt6ct palette synced" in message
    assert f"color_scheme_path={data / 'sidr.conf'}" in enabled
    assert "custom_palette=true" in enabled
    assert "style=kvantum" in enabled
    assert "general=Inter" in enabled
    assert "active_colors=" in (data / "sidr.conf").read_text(encoding="utf-8")
    assert "disabled_colors=" in (data / "sidr.conf").read_text(encoding="utf-8")

    message = sync_qt6ct(False, config_path=config, data_dir=data)
    restored = config.read_text(encoding="utf-8")
    assert "Restored the previous" in message
    assert "color_scheme_path=/home/test/Original.conf" in restored
    assert "custom_palette=false" in restored
    assert "style=kvantum" in restored
    assert "general=Inter" in restored
    assert not (data / "sidr.conf").exists()


def test_qt6ct_does_not_create_or_overwrite_missing_user_config(tmp_path: Path) -> None:
    config = tmp_path / "missing" / "qt6ct.conf"
    data = tmp_path / "sidr-data"
    message = sync_qt6ct(True, _palette(), config_path=config, data_dir=data)
    assert "config not found" in message
    assert not config.exists()
    assert not data.exists()


def test_qt6ct_leaves_a_user_changed_scheme_untouched(tmp_path: Path) -> None:
    config = tmp_path / "qt6ct.conf"
    data = tmp_path / "sidr-data"
    config.write_text(
        "[Appearance]\ncolor_scheme_path=/home/test/Original.conf\ncustom_palette=false\n",
        encoding="utf-8",
    )
    sync_qt6ct(True, _palette(), config_path=config, data_dir=data)
    config.write_text(
        "[Appearance]\ncolor_scheme_path=/home/test/Manual.conf\ncustom_palette=true\n",
        encoding="utf-8",
    )

    message = sync_qt6ct(False, config_path=config, data_dir=data)
    assert "changed separately" in message
    assert "color_scheme_path=/home/test/Manual.conf" in config.read_text(encoding="utf-8")


def test_gtk_scheme_sync_restores_the_previous_user_preference(
    tmp_path: Path, monkeypatch
) -> None:
    state = tmp_path / "gtk-theme" / "original.json"
    current = ["'default'"]
    written: list[str] = []

    def fake_run(args, **kwargs):
        if args[1:] == ["list-schemas"]:
            return SimpleNamespace(stdout="org.gnome.desktop.interface\n")
        if args[1:3] == ["get", "org.gnome.desktop.interface"]:
            return SimpleNamespace(stdout=current[0])
        if args[1:3] == ["set", "org.gnome.desktop.interface"]:
            current[0] = f"'{args[4]}'"
            written.append(args[4])
            return SimpleNamespace(stdout="")
        raise AssertionError(args)

    monkeypatch.setattr(qt_theme_sync.subprocess, "run", fake_run)
    assert sync_gtk_scheme("dark", state_path=state) == "GTK color scheme synced"
    assert current[0] == "'prefer-dark'"
    assert sync_gtk_scheme("light", state_path=state) == "GTK color scheme synced"
    assert current[0] == "'prefer-light'"
    assert sync_gtk_scheme("disable", state_path=state) == "Restored the previous GTK color scheme"
    assert current[0] == "'default'"
    assert written == ["prefer-dark", "prefer-light", "default"]
    assert not state.exists()


def test_gtk_scheme_sync_respects_a_manual_change(tmp_path: Path, monkeypatch) -> None:
    state = tmp_path / "gtk-theme" / "original.json"
    current = ["'default'"]

    def fake_run(args, **kwargs):
        if args[1:] == ["list-schemas"]:
            return SimpleNamespace(stdout="org.gnome.desktop.interface\n")
        if args[1:3] == ["get", "org.gnome.desktop.interface"]:
            return SimpleNamespace(stdout=current[0])
        if args[1:3] == ["set", "org.gnome.desktop.interface"]:
            current[0] = f"'{args[4]}'"
            return SimpleNamespace(stdout="")
        raise AssertionError(args)

    monkeypatch.setattr(qt_theme_sync.subprocess, "run", fake_run)
    sync_gtk_scheme("dark", state_path=state)
    current[0] = "'prefer-light'"
    message = sync_gtk_scheme("disable", state_path=state)
    assert "changed separately" in message
    assert current[0] == "'prefer-light'"


def test_sync_icon_theme_updates_gtk_qt_and_gsettings(tmp_path: Path, monkeypatch) -> None:
    gtk3 = tmp_path / "gtk-3.0" / "settings.ini"
    gtk4 = tmp_path / "gtk-4.0" / "settings.ini"
    qt6ct = tmp_path / "qt6ct" / "qt6ct.conf"
    qt6ct.parent.mkdir(parents=True)
    qt6ct.write_text("[Appearance]\nicon_theme=Adwaita\nstyle=kvantum\n", encoding="utf-8")

    gsettings_calls: list[list[str]] = []

    def fake_run(args, **kwargs):
        gsettings_calls.append(list(args))
        if args[1:] == ["list-schemas"]:
            return SimpleNamespace(stdout="org.gnome.desktop.interface\n")
        return SimpleNamespace(stdout="")

    monkeypatch.setattr(qt_theme_sync.subprocess, "run", fake_run)
    msg = qt_theme_sync.sync_icon_theme(
        "Tela-circle-dracula",
        gtk3_ini=gtk3,
        gtk4_ini=gtk4,
        qt6ct_conf=qt6ct,
    )
    assert "Tela-circle-dracula" in msg
    assert "gtk-icon-theme-name=Tela-circle-dracula" in gtk3.read_text(encoding="utf-8")
    assert "gtk-icon-theme-name=Tela-circle-dracula" in gtk4.read_text(encoding="utf-8")
    qt_txt = qt6ct.read_text(encoding="utf-8")
    assert "icon_theme=Tela-circle-dracula" in qt_txt
    assert "style=kvantum" in qt_txt
    assert [
        "gsettings",
        "set",
        "org.gnome.desktop.interface",
        "icon-theme",
        "Tela-circle-dracula",
    ] in gsettings_calls
