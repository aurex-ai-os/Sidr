import QtQuick
import QtQuick.Controls
import "../../themes"

Button {
    id: root
    property int count: 1
    property bool expanded: false
    property real fontSize: Tokens.fontSizeSm

    visible: count > 1
    implicitWidth: contentRow.implicitWidth + 12
    implicitHeight: 24
    hoverEnabled: true

    background: Rectangle {
        id: buttonBackground
        radius: Tokens.radiusSm
        color: root.expanded
               ? (root.hovered ? Qt.lighter(Tokens.accent, 1.1) : Tokens.accent)
               : (root.hovered ? Tokens.surface1 : Tokens.surface0)

        Behavior on color {
            enabled: !Tokens.reducedMotion
            ColorAnimation { duration: Tokens.animFast }
        }
    }

    contentItem: Row {
        id: contentRow
        spacing: 2
        anchors.centerIn: parent

        Text {
            text: root.count.toString()
            font.family: Tokens.fontSans
            font.pixelSize: root.fontSize
            font.weight: Font.Bold
            color: root.expanded ? Tokens.accentText : Tokens.text
            anchors.verticalCenter: parent.verticalCenter
            leftPadding: 4
            rightPadding: 4
        }

        Text {
            text: root.expanded ? "▴" : "▾"
            font.family: Tokens.fontSans
            font.pixelSize: root.fontSize
            color: root.expanded ? Tokens.accentText : Tokens.text
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
