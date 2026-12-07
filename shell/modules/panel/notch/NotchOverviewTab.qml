pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../../../themes"
import "../../../components"

ColumnLayout {
    id: root

    property string scratchpadText: ""
    property bool scratchpadDirty: false

    signal updateScratchpadDraft(string nextText)
    signal clearScratchpadRequested()
    signal askAiClicked()
    signal sendNoteToAiClicked(string noteText)

    property bool _syncingFromParent: false
    readonly property bool editorActiveFocus: scratchArea.activeFocus

    function clearFocus() {
        if (scratchArea.activeFocus) {
            scratchArea.focus = false;
        }
    }

    onScratchpadTextChanged: {
        if (scratchArea.text !== root.scratchpadText) {
            root._syncingFromParent = true;
            scratchArea.text = root.scratchpadText;
            root._syncingFromParent = false;
        }
    }

    spacing: Tokens.spaceSm

    StyledRect {
        Layout.fillWidth: true
        Layout.fillHeight: true
        implicitHeight: 248
        variant: "internal"
        radius: 16

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                MonoIcon {
                    name: "sparkles"
                    size: 14
                    color: Tokens.accentMauve
                }

                Text {
                    text: "Scratchpad & AI Handoff"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: root.scratchpadDirty ? "Saving…" : (scratchArea.text.length + " chars")
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.features: ({ "tnum": 1 })
                    color: root.scratchpadDirty ? Tokens.yellow : Tokens.subtext0
                }

                StyledRect {
                    variant: "pill"
                    hovered: clearMouse.containsMouse
                    implicitHeight: 22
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
                            if (scratchArea.text.length > 0) {
                                root.clearScratchpadRequested();
                            }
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
                        if (root._syncingFromParent) return;
                        root.updateScratchpadDraft(scratchArea.text);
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
                onClicked: root.sendNoteToAiClicked(scratchArea.text.trim())
            }
        }

        Rectangle {
            Layout.preferredWidth: askAiRow.implicitWidth + 24
            color: askAiMouse.containsMouse ? Tokens.accentHover : Tokens.accent
            implicitHeight: 34
            radius: 17

            Row {
                id: askAiRow
                anchors.centerIn: parent
                spacing: 6

                MonoIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "sparkles"
                    size: 13
                    color: Tokens.accentForeground
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Ask AI"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentForeground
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
