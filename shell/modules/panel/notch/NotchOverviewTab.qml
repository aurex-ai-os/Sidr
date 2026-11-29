pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../../themes"
import "../../../components"

ColumnLayout {
    id: root

    signal askAiClicked()
    signal sendNoteToAiClicked(string noteText)

    readonly property string dataDir: (Quickshell.env("HOME") || "/home/hell") + "/.local/share/ai-native-shell"
    readonly property string scratchpadPath: root.dataDir + "/scratchpad.md"

    property bool _applyingDisk: false
    property bool dirty: false

    function saveNow() {
        padFile.setText(scratchArea.text);
        root.dirty = false;
    }

    function clearFocus() {
        if (scratchArea.activeFocus) {
            if (saveTimer.running) {
                saveTimer.stop();
                root.saveNow();
            }
            scratchArea.focus = false;
        }
    }

    Component.onCompleted: {
        ensureDirProc.running = true;
    }

    Process {
        id: ensureDirProc
        command: ["mkdir", "-p", root.dataDir]
        running: false
        onExited: padFile.reload()
    }

    FileView {
        id: padFile
        path: root.scratchpadPath
        watchChanges: true
        printErrors: false
        onFileChanged: padFile.reload()
        onLoaded: {
            const diskText = padFile.text();
            if (diskText !== scratchArea.text && !saveTimer.running) {
                root._applyingDisk = true;
                scratchArea.text = diskText;
                root._applyingDisk = false;
                root.dirty = false;
            }
        }
    }

    Timer {
        id: saveTimer
        interval: 400
        repeat: false
        onTriggered: root.saveNow()
    }

    spacing: Tokens.spaceSm

    StyledRect {
        Layout.fillWidth: true
        implicitHeight: 158
        variant: "internal"
        radius: 14

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                MonoIcon {
                    name: "sparkles"
                    size: 13
                    color: Tokens.accentMauve
                }

                Text {
                    text: "Quick Scratchpad"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: root.dirty ? "Saving…" : (scratchArea.text.length + " chars")
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.features: ({ "tnum": 1 })
                    color: root.dirty ? Tokens.yellow : Tokens.subtext0
                }

                StyledRect {
                    variant: "pill"
                    hovered: clearMouse.containsMouse
                    implicitHeight: 20
                    implicitWidth: clearLabel.implicitWidth + 14
                    radius: 10
                    opacity: scratchArea.text.length > 0 ? 1.0 : 0.45

                    Text {
                        id: clearLabel
                        anchors.centerIn: parent
                        text: "Clear"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                    }

                    MouseArea {
                        id: clearMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (scratchArea.text.length === 0) return;
                            saveTimer.stop();
                            scratchArea.text = "";
                            root.saveNow();
                        }
                    }
                }
            }

            Flickable {
                id: padFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: width
                contentHeight: scratchArea.paintedHeight + 8
                clip: true

                TextArea.flickable: TextArea {
                    id: scratchArea
                    width: padFlick.width
                    wrapMode: TextEdit.Wrap
                    cursorVisible: scratchArea.activeFocus
                    placeholderText: "Capture quick ideas, snippets, or prompts…"
                    placeholderTextColor: Tokens.overlay0
                    color: Tokens.text
                    selectionColor: Tokens.accentMauve
                    selectedTextColor: Tokens.base
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    padding: 0
                    background: Item {}

                    Keys.onEscapePressed: function(event) {
                        event.accepted = true;
                        root.clearFocus();
                    }

                    onTextChanged: {
                        if (root._applyingDisk) return;
                        root.dirty = true;
                        saveTimer.restart();
                    }
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Tokens.spaceSm

        StyledRect {
            Layout.fillWidth: true
            variant: "pill"
            hovered: sendAiMouse.containsMouse
            implicitHeight: 34
            radius: 12
            opacity: scratchArea.text.trim().length > 0 ? 1.0 : 0.65

            Row {
                anchors.centerIn: parent
                spacing: 6

                MonoIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "sparkles"
                    size: 13
                    color: Tokens.accentBlue
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Send Note to AI"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }
            }

            MouseArea {
                id: sendAiMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (saveTimer.running) {
                        saveTimer.stop();
                        root.saveNow();
                    }
                    root.sendNoteToAiClicked(scratchArea.text.trim());
                }
            }
        }

        StyledRect {
            Layout.preferredWidth: askAiRow.implicitWidth + 24
            variant: "focus"
            hovered: askAiMouse.containsMouse
            implicitHeight: 34
            radius: 12

            Row {
                id: askAiRow
                anchors.centerIn: parent
                spacing: 6

                MonoIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "sparkles"
                    size: 13
                    color: Tokens.accentText
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Ask AI"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentText
                }
            }

            MouseArea {
                id: askAiMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.askAiClicked()
            }
        }
    }
}
