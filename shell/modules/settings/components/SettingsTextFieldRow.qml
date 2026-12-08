pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../themes"

Item {
    id: fieldRow

    property string label: ""
    property string description: ""
    property string value: ""
    property string placeholderText: ""
    property string buttonLabel: "Save"
    property string secondaryButtonLabel: ""
    property string statusText: ""
    property bool mono: true

    signal submitted(string text)
    signal secondaryClicked()

    function syncText() {
        if (!inputField.activeFocus && inputField.text !== fieldRow.value) {
            inputField.text = fieldRow.value;
        }
    }

    onValueChanged: syncText()

    Layout.fillWidth: true
    implicitHeight: rootCol.implicitHeight

    ColumnLayout {
        id: rootCol
        anchors.fill: parent
        spacing: 5

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1
            visible: fieldRow.label !== "" || fieldRow.description !== ""

            Text {
                Layout.fillWidth: true
                visible: fieldRow.label !== ""
                text: fieldRow.label
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.Medium
                color: Tokens.text
                wrapMode: Text.WordWrap
            }

            Text {
                Layout.fillWidth: true
                visible: fieldRow.description !== ""
                text: fieldRow.description
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: Tokens.subtext0
                wrapMode: Text.WordWrap
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                color: Tokens.base
                border.color: inputField.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                border.width: 1

                TextInput {
                    id: inputField
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    font.family: fieldRow.mono ? Tokens.fontMono : Tokens.fontSans
                    font.pixelSize: fieldRow.mono ? 11 : Tokens.fontSizeXs
                    color: Tokens.text
                    selectionColor: Tokens.accentMauve
                    text: fieldRow.value
                    Component.onCompleted: fieldRow.syncText()
                    Keys.onReturnPressed: fieldRow.submitted(inputField.text)
                    Keys.onEnterPressed: fieldRow.submitted(inputField.text)

                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: inputField.text === ""
                        text: fieldRow.placeholderText
                        font.family: fieldRow.mono ? Tokens.fontMono : Tokens.fontSans
                        font.pixelSize: fieldRow.mono ? 11 : Tokens.fontSizeXs
                        color: Tokens.overlay0
                        elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                visible: fieldRow.buttonLabel !== ""
                implicitHeight: 30
                implicitWidth: submitLbl.implicitWidth + 18
                radius: 8
                color: submitMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                Text {
                    id: submitLbl
                    anchors.centerIn: parent
                    text: fieldRow.buttonLabel
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentText
                }

                MouseArea {
                    id: submitMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: fieldRow.submitted(inputField.text)
                }
            }

            Rectangle {
                visible: fieldRow.secondaryButtonLabel !== ""
                implicitHeight: 30
                implicitWidth: secLbl.implicitWidth + 14
                radius: 8
                color: secMouse.containsMouse ? Tokens.pillHover : Tokens.surface1

                Text {
                    id: secLbl
                    anchors.centerIn: parent
                    text: fieldRow.secondaryButtonLabel
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext1
                }

                MouseArea {
                    id: secMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: fieldRow.secondaryClicked()
                }
            }
        }

        Text {
            visible: fieldRow.statusText !== ""
            text: fieldRow.statusText
            font.family: Tokens.fontMono
            font.pixelSize: 10
            color: Tokens.subtext1
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
        }
    }
}
