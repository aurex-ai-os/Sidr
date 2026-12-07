pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../themes"

Item {
    id: segRoot

    property string label: ""
    property string description: ""
    property string currentValue: ""
    property var options: [] // Array of { value: string, label: string }

    signal selected(string newValue)

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight

    ColumnLayout {
        id: col
        anchors.fill: parent
        spacing: 6

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1
            visible: segRoot.label !== "" || segRoot.description !== ""

            Text {
                Layout.fillWidth: true
                visible: segRoot.label !== ""
                text: segRoot.label
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.Medium
                color: Tokens.text
                wrapMode: Text.WordWrap
            }

            Text {
                Layout.fillWidth: true
                visible: segRoot.description !== ""
                text: segRoot.description
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: Tokens.subtext0
                wrapMode: Text.WordWrap
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: segRoot.options

                delegate: Rectangle {
                    id: optBtn
                    required property var modelData
                    readonly property bool active: segRoot.currentValue === optBtn.modelData.value

                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: 10
                    color: optBtn.active
                           ? "#F5F6F8"
                           : (optMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.06))
                    border.color: optBtn.active ? "transparent" : Qt.rgba(1, 1, 1, 0.06)
                    border.width: 1

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Text {
                        anchors.centerIn: parent
                        text: optBtn.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: optBtn.active ? Font.DemiBold : Font.Medium
                        color: optBtn.active ? "#0B0C0E" : "#D0D4DC"
                    }

                    MouseArea {
                        id: optMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: segRoot.selected(optBtn.modelData.value)
                    }
                }
            }
        }
    }
}
