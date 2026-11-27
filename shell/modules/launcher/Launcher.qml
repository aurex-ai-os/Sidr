import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../themes"

PanelWindow {
    id: launcher

    property bool open: false
    property int selectedIndex: 0
    property string query: ""

    readonly property bool isAiPrefix: {
        const q = launcher.query.trim().toLowerCase();
        return q.startsWith("ai:") || q.startsWith("/ai");
    }

    readonly property var filteredApps: {
        if (launcher.isAiPrefix) {
            return [];
        }
        const raw = DesktopEntries.applications ? DesktopEntries.applications.values : [];
        const q = launcher.query.trim().toLowerCase();
        const matches = [];

        for (let i = 0; i < raw.length; i++) {
            const entry = raw[i];
            if (!entry || entry.noDisplay) continue;

            const name = (entry.name || "").toLowerCase();
            const generic = (entry.genericName || "").toLowerCase();
            const comment = (entry.comment || "").toLowerCase();

            if (q === "" || name.includes(q) || generic.includes(q) || comment.includes(q)) {
                matches.push(entry);
            }
        }

        matches.sort(function(a, b) {
            const an = (a.name || "").toLowerCase();
            const bn = (b.name || "").toLowerCase();
            if (q !== "") {
                const aStarts = an.startsWith(q);
                const bStarts = bn.startsWith(q);
                if (aStarts !== bStarts) return aStarts ? -1 : 1;
            }
            return an.localeCompare(bn);
        });

        return matches;
    }

    function showWithQuery(initialQuery) {
        const textVal = initialQuery || "";
        launcher.query = textVal;
        searchField.text = textVal;
        launcher.selectedIndex = 0;
        launcher.open = true;
        Qt.callLater(function() {
            searchField.forceActiveFocus();
            searchField.cursorPosition = searchField.text.length;
        });
    }

    function show() {
        launcher.showWithQuery("");
    }

    function hide() {
        launcher.open = false;
    }

    function toggle() {
        if (launcher.open) {
            launcher.hide();
        } else {
            launcher.show();
        }
    }

    function activateSelected() {
        if (launcher.isAiPrefix) {
            console.log("[ai-native-shell] AI Command Center is planned for Phase 5.");
            return;
        }
        const apps = launcher.filteredApps;
        if (apps.length === 0) return;
        const idx = Math.max(0, Math.min(launcher.selectedIndex, apps.length - 1));
        const entry = apps[idx];
        if (entry) {
            entry.execute();
            launcher.hide();
        }
    }

    visible: launcher.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-launcher"
    WlrLayershell.keyboardFocus: launcher.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Backdrop dim + click-outside to dismiss
    Rectangle {
        anchors.fill: parent
        color: "#7311111b"
        opacity: launcher.open ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: Tokens.animFast }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: launcher.hide()
        }

        // Centered launcher dialog
        Rectangle {
            id: card
            width: Math.min(620, parent.width - Tokens.spaceXl * 2)
            height: 460
            anchors.centerIn: parent
            radius: Tokens.radiusLg
            color: "#f21e1e2e"
            border.width: 2
            border.color: Tokens.borderActive
            scale: launcher.open ? 1.0 : 0.97

            Behavior on scale {
                NumberAnimation { duration: Tokens.animFast }
            }

            // Swallow clicks inside the card so backdrop MouseArea doesn't fire
            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd

                // Search bar
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 44
                    radius: Tokens.radiusMd
                    color: Tokens.surface0
                    border.width: 1
                    border.color: searchField.activeFocus ? Tokens.accent : Tokens.surface1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceMd
                        anchors.rightMargin: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        Text {
                            text: launcher.isAiPrefix ? "󰚩" : "󰍉"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeLg
                            color: launcher.isAiPrefix ? Tokens.mauve : Tokens.subtext0
                        }

                        TextField {
                            id: searchField
                            Layout.fillWidth: true
                            color: Tokens.text
                            placeholderText: "Search applications or type ai: for AI commands..."
                            placeholderTextColor: Tokens.overlay0
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            selectedTextColor: Tokens.crust
                            selectionColor: Tokens.mauve
                            background: Item {}

                            onTextChanged: {
                                launcher.query = text;
                                launcher.selectedIndex = 0;
                            }

                            Keys.onUpPressed: function(event) {
                                event.accepted = true;
                                const count = launcher.filteredApps.length;
                                if (count > 0) {
                                    launcher.selectedIndex = (launcher.selectedIndex - 1 + count) % count;
                                    appList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                }
                            }

                            Keys.onDownPressed: function(event) {
                                event.accepted = true;
                                const count = launcher.filteredApps.length;
                                if (count > 0) {
                                    launcher.selectedIndex = (launcher.selectedIndex + 1) % count;
                                    appList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                }
                            }

                            Keys.onReturnPressed: function(event) {
                                event.accepted = true;
                                launcher.activateSelected();
                            }

                            Keys.onEnterPressed: function(event) {
                                event.accepted = true;
                                launcher.activateSelected();
                            }

                            Keys.onEscapePressed: function(event) {
                                event.accepted = true;
                                launcher.hide();
                            }
                        }

                        Text {
                            text: launcher.isAiPrefix
                                  ? "Phase 5"
                                  : (launcher.filteredApps.length + " apps")
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.subtext0
                        }
                    }
                }

                // Special prefix view: ai: or /ai
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: launcher.isAiPrefix
                    radius: Tokens.radiusMd
                    color: Tokens.surface0
                    border.width: 1
                    border.color: Tokens.mauve

                    ColumnLayout {
                        anchors.centerIn: parent
                        width: parent.width - Tokens.spaceXl * 2
                        spacing: Tokens.spaceSm

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "󰚩  AI Command Center (coming in Phase 5)"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeLg
                            font.weight: Font.Bold
                            color: Tokens.mauve
                        }

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: "Prefix commands like 'ai:' or '/ai' will route through the local-first, 4-tier permission policy engine once Phase 5 is active."
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.subtext1
                        }
                    }
                }

                // Empty search state
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: !launcher.isAiPrefix && launcher.filteredApps.length === 0
                    radius: Tokens.radiusMd
                    color: Tokens.mantle

                    Text {
                        anchors.centerIn: parent
                        text: "No matching applications"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeMd
                        color: Tokens.subtext0
                    }
                }

                // Applications list
                ListView {
                    id: appList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: !launcher.isAiPrefix && launcher.filteredApps.length > 0
                    clip: true
                    spacing: Tokens.spaceXs
                    model: launcher.filteredApps
                    currentIndex: launcher.selectedIndex

                    delegate: Rectangle {
                        id: rowItem
                        required property var modelData
                        required property int index

                        readonly property bool isSelected: index === launcher.selectedIndex

                        width: appList.width
                        height: 48
                        radius: Tokens.radiusMd
                        color: isSelected
                               ? Tokens.surface0
                               : (rowMouse.containsMouse ? "#66313244" : "transparent")
                        border.width: isSelected ? 1 : 0
                        border.color: Tokens.mauve

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceMd

                            // Non-color selection marker bar
                            Rectangle {
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: 24
                                radius: 2
                                visible: rowItem.isSelected
                                color: Tokens.mauve
                            }

                            Item {
                                implicitWidth: 28
                                implicitHeight: 28

                                IconImage {
                                    id: appIcon
                                    anchors.fill: parent
                                    implicitSize: 28
                                    asynchronous: false
                                    source: (rowItem.modelData && rowItem.modelData.icon)
                                            ? Quickshell.iconPath(rowItem.modelData.icon, "application-x-executable")
                                            : Quickshell.iconPath("application-x-executable", true)
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: appIcon.status !== Image.Ready
                                    text: "󰣆"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 20
                                    color: Tokens.subtext0
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: rowItem.modelData ? (rowItem.modelData.name || "") : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeMd
                                    font.weight: rowItem.isSelected ? Font.Bold : Font.Medium
                                    color: rowItem.isSelected ? Tokens.mauve : Tokens.text
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    visible: text !== ""
                                    text: {
                                        if (!rowItem.modelData) return "";
                                        return rowItem.modelData.genericName
                                               || rowItem.modelData.comment
                                               || "";
                                    }
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: launcher.selectedIndex = rowItem.index
                            onClicked: {
                                launcher.selectedIndex = rowItem.index;
                                launcher.activateSelected();
                            }
                        }
                    }
                }

                // Footer keyboard hints
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceMd

                    Text {
                        text: "↑↓ Navigate   ↵ Launch   Esc Close   ai: Command"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.overlay0
                    }

                    Item { Layout.fillWidth: true }
                }
            }
        }
    }
}
