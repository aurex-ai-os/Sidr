# Appearance smoke test

Run these checks in a logged-in Sidr session after applying the appearance changes.

## Live theme changes

1. Open **Settings → Appearance**.
2. Select each preset, then select at least one custom accent swatch and enter a custom
   value such as `#3478F6`. Confirm the dock, Dynamic Notch, launcher, Settings, Control
   Centre, notifications, widgets, and Mission Control update without reloading Quickshell.
3. Switch between Light and Dark. In Automatic mode, change the desktop's system colour
   scheme and confirm Sidr follows it.
4. Check the active text and accent foregrounds on cards, buttons, selections, and status
   indicators for readable contrast.

## Persistence and integrations

1. Save a named preset, change the current theme, and apply the saved preset again.
2. Export the preset, reset the appearance, then import the exported file.
3. Enable wallpaper accent sync and choose a different wallpaper. Confirm the accent
   follows it; disable the option and confirm the accent remains user controlled.
4. Enable Hyprland border sync and inspect active/inactive window borders. Disable it and
   confirm future theme changes stop updating the borders.
5. Enable GTK and Qt scheme sync on a desktop with the GNOME color-scheme schema and an
   existing `~/.config/qt6ct/qt6ct.conf`. Verify the GTK preference changes and the
   qt6ct config points to Sidr's generated palette. Start a Qt application to verify its
   palette, then disable sync and confirm the previous GTK and qt6ct settings are
   restored. If either setting is changed manually while sync is active, Sidr should
   leave that new value untouched when sync is disabled.

## Reboot and monitors

1. Save a non-default preset, custom accent, appearance mode, and wallpaper sync setting.
2. Log out and back in, then reboot once. Confirm the selected values and palette return.
3. With two monitors enabled, move a window and open Sidr surfaces on both displays. Check
   that the same palette is applied and there is no stale theme after switching displays.

Automated palette/config checks:

```sh
QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input services/tests/qml
PYTHONPATH=services:services/src services/.venv/bin/pytest services/tests/test_config.py -q
```
