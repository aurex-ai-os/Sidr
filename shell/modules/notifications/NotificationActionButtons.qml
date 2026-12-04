pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Services.Notifications
import "../../themes"

Item {
    id: root
    property var actions: []
    property bool showWhen: true
    property var notificationObject: null
    property var service: null
    property int urgency: NotificationUrgency.Normal

    Layout.fillWidth: true
    implicitHeight: showWhen && actions && actions.length > 0 ? 32 : 0
    height: implicitHeight
    clip: true

    RowLayout {
        anchors.fill: parent
        spacing: 4

        Repeater {
            model: root.actions || []

            Button {
                id: actButton
                required property var modelData
                readonly property bool isCritical: root.urgency === NotificationUrgency.Critical
                readonly property color labelColor: isCritical
                                                  ? Tokens.crust
                                                  : (actButton.pressed ? Tokens.accentText : Tokens.text)
                Layout.fillWidth: true
                Layout.preferredHeight: 32

                text: actButton.modelData ? (actButton.modelData.text || "") : ""
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.Bold
                hoverEnabled: true

                background: Item {
                    Rectangle {
                        anchors.fill: parent
                        visible: actButton.isCritical
                        color: actButton.hovered ? Qt.lighter(Tokens.red, 1.2) : Tokens.red
                        radius: Tokens.radiusSm

                        Behavior on color {
                            enabled: !Tokens.reducedMotion
                            ColorAnimation { duration: Tokens.animFast }
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        visible: !actButton.isCritical
                        radius: Tokens.radiusSm
                        color: actButton.pressed
                               ? Tokens.accent
                               : (actButton.hovered ? Tokens.surface1 : Tokens.surface0)

                        Behavior on color {
                            enabled: !Tokens.reducedMotion
                            ColorAnimation { duration: Tokens.animFast }
                        }
                    }
                }

                contentItem: Text {
                    text: actButton.text
                    font: actButton.font
                    color: actButton.labelColor
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight

                    Behavior on color {
                        enabled: !Tokens.reducedMotion
                        ColorAnimation { duration: Tokens.animFast }
                    }
                }

                onClicked: {
                    if (root.notificationObject && root.service) {
                        const nid = root.notificationObject.notifId !== undefined
                                    ? root.notificationObject.notifId
                                    : root.notificationObject.id;
                        root.service.attemptInvokeAction(nid, actButton.modelData, true);
                    }
                }
            }
        }
    }
}
