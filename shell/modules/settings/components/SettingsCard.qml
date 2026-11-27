import QtQuick
import QtQuick.Layouts
import "../../../themes"
import "../../../components"

StyledRect {
    id: card

    property string title: ""
    property string subtitle: ""
    default property alias content: innerCol.data

    Layout.fillWidth: true
    implicitHeight: innerCol.implicitHeight + (headerCol.visible ? headerCol.implicitHeight + Tokens.spaceSm : 0) + Tokens.spaceMd * 2
    variant: "internal"
    radius: 14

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
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.DemiBold
                color: Tokens.text
            }

            Text {
                visible: card.subtitle !== ""
                text: card.subtitle
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: Tokens.subtext0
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
