import QtQuick
import QtQuick.Controls
import Quickshell.Services.Notifications
import "../../themes"
import "../../components"

Button {
    id: root
    property bool visibleWhen: true
    property int urgency: NotificationUrgency.Normal

    readonly property bool isCritical: root.urgency === NotificationUrgency.Critical
    readonly property color iconColor: isCritical
                                     ? Tokens.crust
                                     : (root.pressed ? Tokens.crust : Tokens.red)

    anchors.fill: parent
    hoverEnabled: true
    visible: visibleWhen

    background: Item {
        id: buttonBg

        Rectangle {
            anchors.fill: parent
            visible: root.isCritical
            color: root.hovered ? Qt.lighter(Tokens.red, 1.2) : Tokens.red
            radius: Tokens.radiusSm

            Behavior on color {
                enabled: !Tokens.reducedMotion
                ColorAnimation { duration: Tokens.animFast }
            }
        }

        Rectangle {
            anchors.fill: parent
            visible: !root.isCritical
            radius: Tokens.radiusSm
            color: root.pressed
                   ? Tokens.red
                   : (root.hovered ? Tokens.surface1 : Tokens.surface0)

            Behavior on color {
                enabled: !Tokens.reducedMotion
                ColorAnimation { duration: Tokens.animFast }
            }
        }
    }

    contentItem: Item {
        MonoIcon {
            anchors.centerIn: parent
            name: "close"
            size: 11
            color: root.iconColor
        }
    }
}
