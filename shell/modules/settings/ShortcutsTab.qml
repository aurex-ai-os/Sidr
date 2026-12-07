pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../themes"
import "../../components"
import "./components"

ColumnLayout {
    id: root

    property string externalSearchQuery: ""
    property bool busy: false
    property string statusMessage: ""
    property bool statusIsError: false

    property var shortcuts: []
    property var categories: [{ id: "All", label: "All", count: 0 }]
    property string selectedCategory: "All"
    property string filterQuery: ""
    property string keybindsPath: ""
    property bool hasBackup: false
    property bool hasOriginal: false
    property string pendingDeleteId: ""
    property bool resetConfirmPending: false

    signal addRequested()
    signal editRequested(var shortcut)
    signal mutationCompleted(bool ok, string errorMessage)

    readonly property string scriptPath: Tokens.repoRoot + "/scripts/sidr-shortcuts.py"

    readonly property string effectiveQuery: (root.filterQuery.trim() !== "" ? root.filterQuery : root.externalSearchQuery).trim().toLowerCase()

    readonly property var filteredShortcuts: {
        const list = [];
        const q = root.effectiveQuery;
        const cat = root.selectedCategory;
        for (let i = 0; i < root.shortcuts.length; i++) {
            const s = root.shortcuts[i];
            if (cat !== "All" && s.category !== cat) continue;
            if (q !== "") {
                const blob = String(s.searchText || (s.displayCombo + " " + s.description + " " + s.category)).toLowerCase();
                if (blob.indexOf(q) < 0) continue;
            }
            list.push(s);
        }
        return list;
    }

    function showStatus(msg, isErr) {
        root.statusMessage = msg;
        root.statusIsError = !!isErr;
        statusTimer.restart();
    }

    function loadShortcuts() {
        root.pendingDeleteId = "";
        root.resetConfirmPending = false;
        listProc.running = false;
        listProc.running = true;
    }

    function runMutation(args, successFallback) {
        if (root.busy) return;
        root.busy = true;
        root.pendingDeleteId = "";
        root.resetConfirmPending = false;
        mutateProc.command = ["python3", root.scriptPath].concat(args);
        mutateProc._fallbackMsg = successFallback || "Updated shortcuts";
        mutateProc.running = false;
        mutateProc.running = true;
    }

    function saveFromModal(payload) {
        if (!payload) return;
        if (payload.mode === "add") {
            const args = ["add", "--mods", payload.mods || "", "--key", payload.key || "", "--desc", payload.desc || "", "--cmd", payload.cmd || ""];
            root.runMutation(args, "Added new shortcut & reloaded Hyprland");
        } else {
            const args = [
                "edit",
                "--line-start", String(payload.lineStart),
                "--line-end", String(payload.lineEnd),
                "--mods", payload.mods || "",
                "--key", payload.key || ""
            ];
            if (payload.desc !== undefined && payload.desc !== null) {
                args.push("--desc");
                args.push(String(payload.desc));
            }
            if (payload.cmd !== undefined && payload.cmd !== null) {
                args.push("--cmd");
                args.push(String(payload.cmd));
            }
            root.runMutation(args, "Shortcut updated & Hyprland reloaded");
        }
    }

    function deleteShortcut(shortcut) {
        if (!shortcut) return;
        root.runMutation(
            ["delete", "--line-start", String(shortcut.lineStart), "--line-end", String(shortcut.lineEnd)],
            "Shortcut deleted & Hyprland reloaded"
        );
    }

    function undoLast() {
        root.runMutation(["undo"], "Reverted last shortcut change");
    }

    function restoreDefaults() {
        root.runMutation(["restore-defaults"], "Restored default shortcuts");
    }

    spacing: Tokens.spaceMd

    Timer {
        id: statusTimer
        interval: 4000
        repeat: false
        onTriggered: root.statusMessage = ""
    }

    Process {
        id: listProc
        property string _rawOut: ""
        command: ["python3", root.scriptPath, "list"]
        running: false
        onRunningChanged: {
            if (listProc.running) listProc._rawOut = "";
        }

        stdout: StdioCollector {
            onStreamFinished: listProc._rawOut = (text || "").trim()
        }

        onExited: function(code) {
            const raw = listProc._rawOut;
            listProc._rawOut = "";
            if (raw === "") {
                if (code !== 0) root.showStatus("Failed to load shortcuts (exit " + code + ")", true);
                return;
            }
            try {
                const obj = JSON.parse(raw);
                if (obj && obj.ok) {
                    root.shortcuts = Array.isArray(obj.shortcuts) ? obj.shortcuts : [];
                    root.categories = Array.isArray(obj.categories) ? obj.categories : [{ id: "All", label: "All", count: root.shortcuts.length }];
                    root.keybindsPath = obj.path || "";
                    root.hasBackup = !!obj.hasBackup;
                    root.hasOriginal = !!obj.hasOriginal;
                } else if (obj && obj.error) {
                    root.showStatus(obj.error, true);
                }
            } catch (e) {
                root.showStatus("Failed to load shortcuts list", true);
            }
        }
    }

    Process {
        id: mutateProc
        property string _fallbackMsg: ""
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                root.busy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && obj.ok) {
                        const msg = obj.message || mutateProc._fallbackMsg;
                        const suffix = obj.reloaded ? " · Hyprland reloaded" : "";
                        root.showStatus("✓ " + msg + suffix, false);
                        root.mutationCompleted(true, "");
                        root.loadShortcuts();
                        return;
                    }
                    const errMsg = (obj && obj.error) ? obj.error : "Could not update shortcuts";
                    root.showStatus(errMsg, true);
                    root.mutationCompleted(false, errMsg);
                } catch (e) {
                    const parseErr = "Unexpected error updating shortcuts";
                    root.showStatus(parseErr, true);
                    root.mutationCompleted(false, parseErr);
                }
            }
        }

        onExited: function(code) {
            if (code !== 0 && root.busy) {
                root.busy = false;
            }
        }
    }

    // Card 1: Header, Beginner Tip, Search, Category Filter & Actions
    SettingsCard {
        title: "Keyboard Shortcuts"
        subtitle: "View every desktop shortcut, press keys to rebind them, add your own, or remove ones you don't need"

        // Beginner-friendly guide banner
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: tipRow.implicitHeight + 14
            radius: 10
            color: Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.10)
            border.color: Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.25)
            border.width: 1

            RowLayout {
                id: tipRow
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8

                MonoIcon {
                    name: "info"
                    size: 14
                    color: Tokens.accentBlue
                }

                Text {
                    Layout.fillWidth: true
                    text: "Beginner tip: \"Super\" is the Windows / Command key on your keyboard. Click Edit on any row to change its keys, or Delete to remove it — changes apply immediately."
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.subtext1
                    wrapMode: Text.WordWrap
                }
            }
        }

        // Top Action Buttons Row
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                implicitHeight: 34
                implicitWidth: addBtnRow.implicitWidth + 22
                radius: 10
                color: addBtnMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve
                opacity: root.busy ? 0.5 : 1.0

                RowLayout {
                    id: addBtnRow
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        text: "+"
                        font.family: Tokens.fontSans
                        font.pixelSize: 15
                        font.weight: Font.Bold
                        color: Tokens.accentText
                    }

                    Text {
                        text: "Add Shortcut"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        color: Tokens.accentText
                    }
                }

                MouseArea {
                    id: addBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.addRequested()
                }
            }

            Rectangle {
                visible: root.hasBackup
                implicitHeight: 34
                implicitWidth: undoLbl.implicitWidth + 20
                radius: 10
                color: undoMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                border.color: Tokens.borderSubtle
                border.width: 1
                opacity: root.busy ? 0.5 : 1.0

                Text {
                    id: undoLbl
                    anchors.centerIn: parent
                    text: "Undo Last"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.text
                }

                MouseArea {
                    id: undoMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.undoLast()
                }
            }

            Rectangle {
                visible: root.hasOriginal
                implicitHeight: 34
                implicitWidth: rstLbl.implicitWidth + 20
                radius: 10
                color: root.resetConfirmPending
                       ? Qt.rgba(0.957, 0.314, 0.369, 0.28)
                       : (rstMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.18) : Tokens.glassRecessed)
                border.color: root.resetConfirmPending ? Qt.rgba(0.957, 0.314, 0.369, 0.45) : Tokens.borderSubtle
                border.width: 1
                opacity: root.busy ? 0.5 : 1.0

                Text {
                    id: rstLbl
                    anchors.centerIn: parent
                    text: root.resetConfirmPending ? "Confirm Reset?" : "Restore Defaults"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: root.resetConfirmPending ? Font.DemiBold : Font.Medium
                    color: root.resetConfirmPending ? Tokens.danger : Tokens.subtext1
                }

                MouseArea {
                    id: rstMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!root.resetConfirmPending) {
                            root.resetConfirmPending = true;
                            return;
                        }
                        root.restoreDefaults();
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitHeight: 34
                implicitWidth: 34
                radius: 10
                color: refMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                border.color: Tokens.borderSubtle
                border.width: 1

                MonoIcon {
                    anchors.centerIn: parent
                    name: "refresh"
                    size: 14
                    color: Tokens.text
                }

                MouseArea {
                    id: refMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.loadShortcuts()
                }
            }
        }

        // Status Toast Banner
        Rectangle {
            visible: root.statusMessage !== ""
            Layout.fillWidth: true
            implicitHeight: statusLbl.implicitHeight + 12
            radius: 10
            color: root.statusIsError
                   ? Qt.rgba(0.957, 0.314, 0.369, 0.16)
                   : Qt.rgba(0.651, 0.890, 0.631, 0.14)
            border.color: root.statusIsError
                          ? Qt.rgba(0.957, 0.314, 0.369, 0.35)
                          : Qt.rgba(0.651, 0.890, 0.631, 0.35)
            border.width: 1

            Text {
                id: statusLbl
                anchors.fill: parent
                anchors.margins: 8
                text: root.statusMessage
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.Medium
                color: root.statusIsError ? Tokens.danger : Tokens.green
                wrapMode: Text.WordWrap
            }
        }

        // Search Box inside Shortcuts Tab
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 34
            radius: 10
            color: Tokens.base
            border.color: shortcutFilterInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 8

                MonoIcon {
                    name: "search"
                    size: 13
                    color: Tokens.textSecondary
                }

                TextInput {
                    id: shortcutFilterInput
                    Layout.fillWidth: true
                    verticalAlignment: Text.AlignVCenter
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    color: Tokens.text
                    text: root.filterQuery
                    onTextChanged: root.filterQuery = text
                    clip: true
                    selectByMouse: true

                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: shortcutFilterInput.text === ""
                        text: "Filter shortcuts by action or key (e.g. screenshot, terminal, Super + Q)…"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.overlay0
                    }
                }

                Rectangle {
                    visible: root.filterQuery !== ""
                    Layout.preferredWidth: 20
                    Layout.preferredHeight: 20
                    radius: 10
                    color: clrFilterMouse.containsMouse ? Tokens.hover : "transparent"

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "close"
                        size: 11
                        color: Tokens.textPrimary
                    }

                    MouseArea {
                        id: clrFilterMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.filterQuery = ""
                    }
                }
            }
        }

        // Category Pills
        Flow {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: root.categories

                delegate: Rectangle {
                    id: catPill
                    required property var modelData
                    readonly property bool selected: root.selectedCategory === catPill.modelData.id
                    implicitHeight: 26
                    implicitWidth: catTxt.implicitWidth + 16
                    radius: 8
                    color: catPill.selected
                           ? Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.22)
                           : (catMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed)
                    border.color: catPill.selected ? Tokens.accentMauve : Tokens.borderSubtle
                    border.width: 1

                    Text {
                        id: catTxt
                        anchors.centerIn: parent
                        text: catPill.modelData.label + " (" + catPill.modelData.count + ")"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: catPill.selected ? Font.DemiBold : Font.Medium
                        color: catPill.selected ? Tokens.accentMauve : Tokens.subtext1
                    }

                    MouseArea {
                        id: catMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectedCategory = catPill.modelData.id
                    }
                }
            }
        }
    }

    // Card 2: All Shortcuts List
    SettingsCard {
        title: "All Shortcuts (" + root.filteredShortcuts.length + ")"
        subtitle: root.keybindsPath !== "" ? ("Source: " + root.keybindsPath) : "Loaded from ~/.config/hypr/lua/keybinds.lua"

        Text {
            visible: root.filteredShortcuts.length === 0
            Layout.fillWidth: true
            text: root.shortcuts.length === 0
                  ? "No shortcuts found in ~/.config/hypr/lua/keybinds.lua."
                  : "No shortcuts match your current filter. Try clearing the search or picking \"All\"."
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeSm
            color: Tokens.subtext0
            wrapMode: Text.WordWrap
        }

        Repeater {
            model: root.filteredShortcuts

            delegate: Rectangle {
                id: rowCard
                required property var modelData
                readonly property bool confirmDel: root.pendingDeleteId === rowCard.modelData.id
                Layout.fillWidth: true
                implicitHeight: Math.max(54, rowLayout.implicitHeight + 16)
                radius: 12
                color: rowHover.containsMouse ? Tokens.hover : Tokens.surface
                border.color: rowCard.confirmDel
                              ? Qt.rgba(0.957, 0.314, 0.369, 0.45)
                              : (rowHover.containsMouse ? Tokens.hover : Tokens.hover)
                border.width: 1

                MouseArea {
                    id: rowHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton
                }

                RowLayout {
                    id: rowLayout
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    anchors.topMargin: 8
                    anchors.bottomMargin: 8
                    spacing: 10

                    // Left: Action Description + Category/Command
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                text: String(rowCard.modelData.description || "Shortcut")
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.DemiBold
                                color: Tokens.textPrimary
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                visible: !!rowCard.modelData.isCustom
                                implicitHeight: 18
                                implicitWidth: custBadge.implicitWidth + 10
                                radius: 5
                                color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.18)

                                Text {
                                    id: custBadge
                                    anchors.centerIn: parent
                                    text: "Custom"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 9
                                    font.weight: Font.DemiBold
                                    color: Tokens.accentMauve
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                implicitHeight: 17
                                implicitWidth: rowCatLbl.implicitWidth + 10
                                radius: 5
                                color: Tokens.glassRecessed

                                Text {
                                    id: rowCatLbl
                                    anchors.centerIn: parent
                                    text: String(rowCard.modelData.category || "General")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 9
                                    color: Tokens.subtext0
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: rowCard.modelData.commandEditable && String(rowCard.modelData.command || "") !== ""
                                text: "Runs: " + String(rowCard.modelData.command || "")
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext0
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: !!rowCard.modelData.isGroup
                                text: "Applies to number keys 1 through 0"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.subtext0
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // Middle: Visual Keycap Badges
                    Row {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 4

                        Repeater {
                            model: Array.isArray(rowCard.modelData.keyTokens) ? rowCard.modelData.keyTokens : []

                            delegate: Row {
                                id: tokRow
                                required property string modelData
                                required property int index
                                spacing: 4

                                Text {
                                    visible: tokRow.index > 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "+"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: Tokens.overlay0
                                }

                                Rectangle {
                                    height: 24
                                    width: Math.max(24, tokLbl.implicitWidth + 12)
                                    radius: 6
                                    color: Tokens.surfaceElevated
                                    border.color: Tokens.border
                                    border.width: 1

                                    Text {
                                        id: tokLbl
                                        anchors.centerIn: parent
                                        text: tokRow.modelData
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        color: Tokens.textPrimary
                                    }
                                }
                            }
                        }
                    }

                    // Right: Edit + Delete (with safe inline confirmation)
                    Row {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 6

                        Rectangle {
                            visible: !rowCard.confirmDel && !rowCard.modelData.isGroup
                            implicitHeight: 28
                            implicitWidth: editLbl.implicitWidth + 16
                            radius: 8
                            color: editBtnMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                            border.color: Tokens.borderSubtle
                            border.width: 1

                            Text {
                                id: editLbl
                                anchors.centerIn: parent
                                text: "Edit"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                color: Tokens.text
                            }

                            MouseArea {
                                id: editBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !root.busy
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.editRequested(rowCard.modelData)
                            }
                        }

                        Rectangle {
                            visible: !rowCard.confirmDel
                            implicitHeight: 28
                            implicitWidth: delLbl.implicitWidth + 16
                            radius: 8
                            color: delBtnMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.24) : Qt.rgba(0.957, 0.314, 0.369, 0.12)
                            border.color: Qt.rgba(0.957, 0.314, 0.369, 0.28)
                            border.width: 1

                            Text {
                                id: delLbl
                                anchors.centerIn: parent
                                text: "Delete"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                color: Tokens.danger
                            }

                            MouseArea {
                                id: delBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !root.busy
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.pendingDeleteId = rowCard.modelData.id
                            }
                        }

                        // Inline Confirm / Cancel Delete
                        Rectangle {
                            visible: rowCard.confirmDel
                            implicitHeight: 28
                            implicitWidth: confDelLbl.implicitWidth + 14
                            radius: 8
                            color: confDelMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.42) : Qt.rgba(0.957, 0.314, 0.369, 0.28)
                            border.color: Qt.rgba(0.957, 0.314, 0.369, 0.60)
                            border.width: 1

                            Text {
                                id: confDelLbl
                                anchors.centerIn: parent
                                text: "Confirm"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                color: Tokens.danger
                            }

                            MouseArea {
                                id: confDelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !root.busy
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.deleteShortcut(rowCard.modelData)
                            }
                        }

                        Rectangle {
                            visible: rowCard.confirmDel
                            implicitHeight: 28
                            implicitWidth: cancelDelLbl.implicitWidth + 14
                            radius: 8
                            color: cancelDelMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                            border.color: Tokens.borderSubtle
                            border.width: 1

                            Text {
                                id: cancelDelLbl
                                anchors.centerIn: parent
                                text: "Cancel"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                color: Tokens.subtext1
                            }

                            MouseArea {
                                id: cancelDelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.pendingDeleteId = ""
                            }
                        }
                    }
                }
            }
        }
    }
}
