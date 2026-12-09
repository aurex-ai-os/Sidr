import QtQuick
import QtQuick.Layouts
import "../../../themes"
import "../../../components"

Item {
    id: rowRoot

    property string label: ""
    property string description: ""
    property string iconName: ""
    property bool checked: false

    signal toggled(bool nextValue)

    Layout.fillWidth: true
    implicitHeight: Math.max(38, textCol.implicitHeight + 6)

    RowLayout {
        anchors.fill: parent
        spacing: Tokens.spaceSm

        MonoIcon {
            visible: rowRoot.iconName !== ""
            name: rowRoot.iconName
            size: 16
            color: rowRoot.checked ? Tokens.accentMauve : Tokens.iconSecondary
        }

        ColumnLayout {
            id: textCol
            Layout.fillWidth: true
            spacing: 1

            Text {
                text: rowRoot.label
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.Medium
                color: Tokens.text
                Layout.fillWidth: true
                elide: Text.ElideRight
            }

            Text {
                visible: rowRoot.description !== ""
                text: rowRoot.description
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: Tokens.subtext0
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }

        Rectangle {
            id: switchTrack
            implicitWidth: 42
            implicitHeight: 24
            radius: 12
            color: rowRoot.checked ? Tokens.accentMauve : Tokens.surface1

            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                anchors.verticalCenter: parent.verticalCenter
                x: rowRoot.checked ? (parent.width - width - 3) : 3
                color: rowRoot.checked ? Tokens.accentText : Tokens.text

                Behavior on x {
                    NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: rowRoot.toggled(!rowRoot.checked)
            }
        }
    }
}
