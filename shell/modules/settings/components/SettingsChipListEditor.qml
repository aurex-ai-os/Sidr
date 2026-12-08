pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../themes"

Item {
    id: chipEditor

    property string label: ""
    property string description: ""
    property var items: []
    property string placeholderText: "Add entry..."
    property string addButtonLabel: "Add"
    property string resetButtonLabel: ""
    property bool allowEmpty: true
    property bool lowercaseEntries: false
    property string emptyHintText: "No entries configured."

    signal itemsUpdated(var nextItems)
    signal resetRequested()

    function triggerAdd() {
        let v = addInput.text.trim();
        if (v === "") return;
        if (chipEditor.lowercaseEntries) v = v.toLowerCase();
        const cur = Array.isArray(chipEditor.items) ? chipEditor.items.slice() : [];
        if (cur.indexOf(v) < 0) {
            cur.push(v);
            chipEditor.itemsUpdated(cur);
        }
        addInput.text = "";
    }

    function removeAtIndex(idx) {
        const cur = Array.isArray(chipEditor.items) ? chipEditor.items.slice() : [];
        if (idx < 0 || idx >= cur.length) return;
        if (!chipEditor.allowEmpty && cur.length <= 1) return;
        cur.splice(idx, 1);
        chipEditor.itemsUpdated(cur);
    }

    Layout.fillWidth: true
    implicitHeight: mainCol.implicitHeight

    ColumnLayout {
        id: mainCol
        anchors.fill: parent
        spacing: Tokens.spaceXs + 2

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    visible: chipEditor.label !== ""
                    text: chipEditor.label
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.Medium
                    color: Tokens.text
                    wrapMode: Text.WordWrap
                }

                Text {
                    Layout.fillWidth: true
                    visible: chipEditor.description !== ""
                    text: chipEditor.description
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                }
            }

            Rectangle {
                visible: chipEditor.resetButtonLabel !== ""
                implicitHeight: 24
                implicitWidth: resetLbl.implicitWidth + 14
                radius: 8
                color: resetMouse.containsMouse ? Tokens.pillHover : Tokens.surface1

                Text {
                    id: resetLbl
                    anchors.centerIn: parent
                    text: chipEditor.resetButtonLabel
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    color: Tokens.subtext1
                }

                MouseArea {
                    id: resetMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: chipEditor.resetRequested()
                }
            }
        }

        Flow {
            Layout.fillWidth: true
            visible: Array.isArray(chipEditor.items) && chipEditor.items.length > 0
            spacing: 6

            Repeater {
                model: chipEditor.items || []

                delegate: Rectangle {
                    id: chipDelegate
                    required property string modelData
                    required property int index

                    readonly property bool canRemove: chipEditor.allowEmpty || ((chipEditor.items || []).length > 1)
                    implicitHeight: 24
                    implicitWidth: chipRow.implicitWidth + 14
                    radius: 8
                    color: Tokens.base
                    border.color: Tokens.borderSubtle
                    border.width: 1

                    Row {
                        id: chipRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: chipDelegate.modelData
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.text
                        }

                        Text {
                            visible: chipDelegate.canRemove
                            anchors.verticalCenter: parent.verticalCenter
                            text: "×"
                            font.family: Tokens.fontMono
                            font.pixelSize: 11
                            color: delChipMouse.containsMouse ? Tokens.red : Tokens.subtext0

                            MouseArea {
                                id: delChipMouse
                                anchors.fill: parent
                                anchors.margins: -3
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: chipEditor.removeAtIndex(chipDelegate.index)
                            }
                        }
                    }
                }
            }
        }

        Text {
            visible: !Array.isArray(chipEditor.items) || chipEditor.items.length === 0
            text: chipEditor.emptyHintText
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeXs
            color: Tokens.subtext0
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 28
                radius: 8
                color: Tokens.base
                border.color: addInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                border.width: 1

                TextInput {
                    id: addInput
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    font.family: Tokens.fontMono
                    font.pixelSize: 10
                    color: Tokens.text
                    selectionColor: Tokens.accentMauve
                    Keys.onReturnPressed: chipEditor.triggerAdd()
                    Keys.onEnterPressed: chipEditor.triggerAdd()

                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: addInput.text === ""
                        text: chipEditor.placeholderText
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.overlay0
                        elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                implicitHeight: 28
                implicitWidth: addLbl.implicitWidth + 16
                radius: 8
                color: addMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                Text {
                    id: addLbl
                    anchors.centerIn: parent
                    text: chipEditor.addButtonLabel
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentText
                }

                MouseArea {
                    id: addMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: chipEditor.triggerAdd()
                }
            }
        }
    }
}
