pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell.Io
import "../../themes"
import "../../themes/ThemePalette.js" as ThemePalette
import "../../components"
import "./components"

SettingsCard {
    id: iconCard

    required property var settingsWin

    property var systemIconThemes: []
    property string statusMsg: ""
    property bool statusIsError: false

    function scanSystemIconThemes() {
        if (iconScanProc.running) return;
        iconScanProc.running = true;
    }

    function selectIconPreset(presetId) {
        const store = iconCard.settingsWin ? iconCard.settingsWin.configStore : null;
        if (!store) return;
        const preset = ThemePalette.iconPresetById(presetId);
        store.themeIconPreset = preset.id;
        store.themeIconTintMode = preset.mode;
        if (preset.mode === "preset") {
            store.themeIconTintColor = Tokens.isDark ? preset.dark : preset.light;
        } else if (preset.mode === "accent") {
            store.themeIconTintColor = store.themeAccentColor;
        }
        store.saveConfig();
        iconCard.statusIsError = false;
        iconCard.statusMsg = "Applied icon theme: " + preset.name;
    }

    function setCustomIconColor(hexText) {
        const store = iconCard.settingsWin ? iconCard.settingsWin.configStore : null;
        const cleaned = String(hexText || "").trim().toUpperCase();
        if (!store || !ThemePalette.isValidHex(cleaned)) {
            iconCard.statusIsError = true;
            iconCard.statusMsg = "Enter a valid #RRGGBB or #RRGGBBAA color";
            return false;
        }
        store.themeIconTintMode = "custom";
        store.themeIconTintColor = cleaned;
        store.saveConfig();
        iconCard.statusIsError = false;
        iconCard.statusMsg = "Custom icon tint updated";
        return true;
    }

    Component.onCompleted: iconCard.scanSystemIconThemes()

    Connections {
        target: iconCard.settingsWin
        function onActiveTabChanged() {
            if (iconCard.settingsWin && iconCard.settingsWin.activeTab === "personalisation") {
                iconCard.scanSystemIconThemes();
            }
        }
    }

    Process {
        id: iconScanProc
        command: [
            "python3", "-c",
            "import json,os\nfrom pathlib import Path\n"
            + "roots=[Path('/usr/share/icons'),Path('/usr/local/share/icons'),Path.home()/'.local/share/icons',Path.home()/'.icons']\n"
            + "seen=set(); out=[]\n"
            + "for r in roots:\n"
            + "  if not r.is_dir(): continue\n"
            + "  for d in sorted(r.iterdir(), key=lambda p:p.name.lower()):\n"
            + "    if not d.is_dir() or d.name in seen: continue\n"
            + "    if d.name in ('default','hicolor','locolor') or 'cursor' in d.name.lower(): continue\n"
            + "    if (d/'index.theme').is_file() and ((d/'scalable').is_dir() or (d/'16x16').is_dir() or (d/'24x24').is_dir() or (d/'48x48').is_dir() or (d/'apps').is_dir()):\n"
            + "      seen.add(d.name); out.append(d.name)\n"
            + "print(json.dumps(out[:24]))"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse((text || "[]").trim());
                    if (Array.isArray(parsed)) iconCard.systemIconThemes = parsed;
                } catch (_e) {}
            }
        }
    }

    ColorDialog {
        id: iconColorDialog
        title: "Choose Shell Icon Tint"
        onAccepted: iconCard.setCustomIconColor(selectedColor.toString())
    }

    title: "Icon Themes & Tinting"
    subtitle: "Customize shell icon tint themes, contrast-safe custom palettes, and desktop GTK/Qt icon packs."

    SettingsSegmentedRow {
        label: "Shell Icon Tint Mode"
        description: "Controls how monochrome UI, panel, launcher, and Settings icons are tinted across light and dark modes."
        currentValue: iconCard.settingsWin && iconCard.settingsWin.configStore
                      ? iconCard.settingsWin.configStore.themeIconTintMode : "theme"
        options: [
            { value: "theme",  label: "Adaptive" },
            { value: "accent", label: "Accent" },
            { value: "preset", label: "Icon Theme" },
            { value: "custom", label: "Custom" }
        ]
        onSelected: function(val) {
            const store = iconCard.settingsWin ? iconCard.settingsWin.configStore : null;
            if (!store) return;
            store.themeIconTintMode = val;
            store.saveConfig();
            iconCard.statusIsError = false;
            iconCard.statusMsg = "Icon tint mode: " + val;
        }
    }

    Text {
        text: "ICON THEME PRESETS"
        font.family: Tokens.fontSans
        font.pixelSize: 10
        font.weight: Font.Bold
        font.letterSpacing: 1
        color: Tokens.textSecondary
    }

    GridLayout {
        Layout.fillWidth: true
        columns: Math.max(1, Math.floor(width / 190))
        columnSpacing: Tokens.spaceSm
        rowSpacing: Tokens.spaceSm

        Repeater {
            model: ThemePalette.iconPresets

            delegate: Rectangle {
                id: iconPresetCard
                required property var modelData
                readonly property var cfgStore: iconCard.settingsWin ? iconCard.settingsWin.configStore : null
                readonly property bool selected: cfgStore
                    && cfgStore.themeIconPreset === iconPresetCard.modelData.id
                    && cfgStore.themeIconTintMode === iconPresetCard.modelData.mode
                readonly property string previewTint: {
                    const p = iconPresetCard.modelData;
                    if (p.mode === "theme") return Tokens.textPrimary.toString();
                    if (p.mode === "accent") return Tokens.accent.toString();
                    return Tokens.isDark ? p.dark : p.light;
                }

                Layout.fillWidth: true
                implicitHeight: 58
                radius: Tokens.radiusLg
                color: iconPresetCard.selected ? Tokens.hover : Tokens.surface
                border.width: iconPresetCard.selected ? 2 : 1
                border.color: iconPresetCard.selected ? Tokens.accent : Tokens.border

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceSm
                    spacing: Tokens.spaceSm

                    Rectangle {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: 9
                        color: Tokens.surfaceElevated
                        border.width: 1
                        border.color: Tokens.border

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "sparkles"
                            size: 16
                            color: iconPresetCard.previewTint
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: iconPresetCard.modelData.name
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: iconPresetCard.selected ? Font.DemiBold : Font.Medium
                            color: Tokens.textPrimary
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: iconPresetCard.modelData.mode === "theme"
                                  ? "Auto light/dark contrast"
                                  : (iconPresetCard.modelData.mode === "accent"
                                     ? "Follows theme accent"
                                     : iconPresetCard.previewTint)
                            font.family: Tokens.fontMono
                            font.pixelSize: 9
                            color: Tokens.textSecondary
                            elide: Text.ElideRight
                        }
                    }

                    Column {
                        spacing: 4
                        Rectangle { width: 12; height: 12; radius: 6; color: iconPresetCard.modelData.light; border.width: 1; border.color: Tokens.border }
                        Rectangle { width: 12; height: 12; radius: 6; color: iconPresetCard.modelData.dark;  border.width: 1; border.color: Tokens.border }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: iconCard.selectIconPreset(iconPresetCard.modelData.id)
                }
            }
        }
    }

    Text {
        text: "CUSTOM ICON TINT"
        font.family: Tokens.fontSans
        font.pixelSize: 10
        font.weight: Font.Bold
        font.letterSpacing: 1
        color: Tokens.textSecondary
    }

    Flow {
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: Tokens.accentSwatches

            delegate: Rectangle {
                id: iconSwatchBtn
                required property var modelData
                readonly property var cfgStore: iconCard.settingsWin ? iconCard.settingsWin.configStore : null
                readonly property bool selected: cfgStore
                    && cfgStore.themeIconTintMode === "custom"
                    && cfgStore.themeIconTintColor.toUpperCase() === iconSwatchBtn.modelData.color

                width: 26
                height: 26
                radius: 13
                color: iconSwatchBtn.modelData.color
                border.width: iconSwatchBtn.selected ? 2 : 1
                border.color: iconSwatchBtn.selected ? Tokens.textPrimary : Tokens.border

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: iconCard.setCustomIconColor(iconSwatchBtn.modelData.color)
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Tokens.spaceSm

        TextField {
            id: iconHexInput
            Layout.preferredWidth: 150
            text: iconCard.settingsWin && iconCard.settingsWin.configStore
                  ? iconCard.settingsWin.configStore.themeIconTintColor : "#7C83FF"
            placeholderText: "#RRGGBB"
            color: Tokens.textPrimary
            placeholderTextColor: Tokens.textSecondary
            font.family: Tokens.fontMono
            font.pixelSize: Tokens.fontSizeSm
            selectByMouse: true
            background: Rectangle {
                radius: Tokens.radiusMd
                color: Tokens.surface
                border.width: 1
                border.color: iconHexInput.activeFocus ? Tokens.accent : Tokens.border
            }
            onAccepted: iconCard.setCustomIconColor(text)

            Connections {
                target: iconCard.settingsWin ? iconCard.settingsWin.configStore : null
                function onThemeIconTintColorChanged() {
                    if (!iconHexInput.activeFocus && iconCard.settingsWin && iconCard.settingsWin.configStore) {
                        iconHexInput.text = iconCard.settingsWin.configStore.themeIconTintColor;
                    }
                }
            }
        }

        Button {
            text: "Apply HEX"
            onClicked: iconCard.setCustomIconColor(iconHexInput.text)
        }

        Button {
            text: "Pick Color…"
            onClicked: {
                const cur = iconCard.settingsWin && iconCard.settingsWin.configStore
                            ? iconCard.settingsWin.configStore.themeIconTintColor
                            : Tokens.iconPrimary.toString();
                iconColorDialog.selectedColor = Qt.color(cur);
                iconColorDialog.open();
            }
        }

        Text {
            Layout.fillWidth: true
            text: iconCard.statusMsg
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeXs
            color: iconCard.statusIsError ? Tokens.danger : Tokens.textSecondary
            elide: Text.ElideRight
        }
    }

    Text {
        text: "LIVE ICON PREVIEW"
        font.family: Tokens.fontSans
        font.pixelSize: 10
        font.weight: Font.Bold
        font.letterSpacing: 1
        color: Tokens.textSecondary
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 52
        radius: Tokens.radiusLg
        color: Tokens.surfaceElevated
        border.width: 1
        border.color: Tokens.border

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Tokens.spaceMd
            anchors.rightMargin: Tokens.spaceMd
            spacing: Tokens.spaceMd

            Repeater {
                model: ["fingerprint", "touchpad", "home", "user", "sparkles", "search", "bell", "settings"]

                delegate: Rectangle {
                    id: previewPill
                    required property string modelData
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    radius: 9
                    color: Tokens.surface
                    border.width: 1
                    border.color: Tokens.border

                    MonoIcon {
                        anchors.centerIn: parent
                        name: previewPill.modelData
                        size: 16
                        color: Tokens.iconPrimary
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: Tokens.iconTintMode + " · " + Tokens.iconPrimary.toString()
                font.family: Tokens.fontMono
                font.pixelSize: 10
                color: Tokens.iconSecondary
            }
        }
    }

    Text {
        visible: iconCard.systemIconThemes.length > 0
        text: "DESKTOP APP ICON PACK (GTK / QT)"
        font.family: Tokens.fontSans
        font.pixelSize: 10
        font.weight: Font.Bold
        font.letterSpacing: 1
        color: Tokens.textSecondary
    }

    Flow {
        visible: iconCard.systemIconThemes.length > 0
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: iconCard.systemIconThemes

            delegate: Rectangle {
                id: sysIconChip
                required property string modelData
                readonly property bool selected: iconCard.settingsWin
                    && iconCard.settingsWin.configStore
                    && iconCard.settingsWin.configStore.themeSystemIconTheme === sysIconChip.modelData

                implicitHeight: 28
                implicitWidth: sysIconLbl.implicitWidth + 18
                radius: 9
                color: sysIconChip.selected ? Tokens.accent : (sysIconMouse.containsMouse ? Tokens.hover : Tokens.surface)
                border.width: 1
                border.color: sysIconChip.selected ? Tokens.accent : Tokens.border

                Text {
                    id: sysIconLbl
                    anchors.centerIn: parent
                    text: sysIconChip.modelData
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: sysIconChip.selected ? Font.DemiBold : Font.Normal
                    color: sysIconChip.selected ? Tokens.accentForeground : Tokens.textPrimary
                }

                MouseArea {
                    id: sysIconMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const store = iconCard.settingsWin ? iconCard.settingsWin.configStore : null;
                        if (!store) return;
                        store.applySystemIconTheme(sysIconChip.modelData);
                        iconCard.statusIsError = false;
                        iconCard.statusMsg = "Applied desktop icon pack: " + sysIconChip.modelData;
                    }
                }
            }
        }
    }
}
