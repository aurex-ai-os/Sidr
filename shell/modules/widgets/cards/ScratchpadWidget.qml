pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../../themes"
import "../../../components"

StyledRect {
    id: card

    variant: "popup"
    radius: 22
    implicitWidth: 316
    implicitHeight: 132

    readonly property string dataDir: (Quickshell.env("HOME") || "/home/hell") + "/.local/share/ai-native-shell"
    readonly property string filePath: card.dataDir + "/scratchpad.md"
    readonly property bool editorActiveFocus: editor.activeFocus

    property bool _loadingExternal: false
    property bool dirty: false

    function clearFocus() {
        if (editor.activeFocus) {
            if (saveTimer.running) {
                saveTimer.stop();
                padFile.setText(editor.text);
                card.dirty = false;
            }
            editor.focus = false;
        }
    }

    Component.onCompleted: {
        ensureDirProc.running = true;
    }

    Process {
        id: ensureDirProc
        command: ["sh", "-c", "mkdir -p \"$1\" && touch \"$2\"", "sh", card.dataDir, card.filePath]
        running: false
        onExited: padFile.reload()
    }

    FileView {
        id: padFile
        path: card.filePath
        watchChanges: true
        onFileChanged: padFile.reload()
        onLoaded: {
            const diskText = padFile.text();
            if (diskText !== editor.text && !saveTimer.running) {
                card._loadingExternal = true;
                editor.text = diskText;
                card._loadingExternal = false;
                card.dirty = false;
            }
        }
    }

    Timer {
        id: saveTimer
        interval: 450
        repeat: false
        onTriggered: {
            padFile.setText(editor.text);
            card.dirty = false;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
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
                color: Tokens.text
                font.family: Tokens.fontSans
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitHeight: 18
                implicitWidth: statusTxt.implicitWidth + 12
                radius: 9
                color: editor.activeFocus ? Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.22) : "transparent"

                Text {
                    id: statusTxt
                    anchors.centerIn: parent
                    text: editor.activeFocus ? (card.dirty ? "Done · Save" : "Done") : (card.dirty ? "Saving…" : "Synced")
                    color: editor.activeFocus ? Tokens.accentMauve : (card.dirty ? Tokens.yellow : Tokens.subtext0)
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: editor.activeFocus ? Font.DemiBold : Font.Normal
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: editor.activeFocus
                    cursorShape: editor.activeFocus ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: card.clearFocus()
                }
            }
        }

        StyledRect {
            Layout.fillWidth: true
            Layout.fillHeight: true
            variant: "internal"
            radius: 12

            Flickable {
                id: padFlick
                anchors.fill: parent
                anchors.margins: 8
                contentWidth: width
                contentHeight: editor.paintedHeight + 6
                clip: true

                TextArea.flickable: TextArea {
                    id: editor
                    width: padFlick.width
                    wrapMode: TextEdit.Wrap
                    cursorVisible: editor.activeFocus
                    placeholderText: "Jot daily focus or quick notes…"
                    placeholderTextColor: Tokens.overlay0
                    color: Tokens.text
                    selectionColor: Tokens.accentMauve
                    selectedTextColor: Tokens.base
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    padding: 0
                    background: Item {}

                    Keys.onEscapePressed: function(event) {
                        event.accepted = true;
                        card.clearFocus();
                    }

                    onTextChanged: {
                        if (card._loadingExternal) return;
                        card.dirty = true;
                        saveTimer.restart();
                    }
                }
            }
        }
    }
}
