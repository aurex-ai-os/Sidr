import QtQuick
import QtQuick.Layouts
import "../../../themes"

Rectangle {
    id: card

    property string title: ""
    property string subtitle: ""
    default property alias content: innerCol.data

    Layout.fillWidth: true
    implicitHeight: innerCol.implicitHeight + (headerCol.visible ? headerCol.implicitHeight + Tokens.spaceSm : 0) + Tokens.spaceMd * 2
    radius: 16
    color: "#141518"
    border.color: Qt.rgba(1, 1, 1, 0.065)
    border.width: 1

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        spacing: Tokens.spaceSm

        ColumnLayout {
            id: headerCol
            Layout.fillWidth: true
            visible: card.title !== "" || card.subtitle !== ""
            spacing: 2

            Text {
                visible: card.title !== ""
                text: card.title
                font.family: Tokens.fontSans
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: "#F5F6F8"
            }

            Text {
                visible: card.subtitle !== ""
                text: card.subtitle
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: "#8E939C"
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }

        ColumnLayout {
            id: innerCol
            Layout.fillWidth: true
            spacing: Tokens.spaceSm
        }
    }
}
