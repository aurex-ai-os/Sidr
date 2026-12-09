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

    readonly property var visibleActions: {
        const list = root.actions || [];
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const a = list[i];
            if (!a) continue;
            const lbl = String(a.text || "").trim();
            const ident = String(a.identifier || "").trim().toLowerCase();
            if (lbl !== "" || ident === "default") {
                out.push(a);
            }
        }
        return out;
    }

    Layout.fillWidth: true
    visible: showWhen && visibleActions.length > 0
    implicitHeight: visible ? 32 : 0
    height: implicitHeight
    clip: true

    RowLayout {
        anchors.fill: parent
        spacing: 4

        Repeater {
            model: root.visibleActions.length

            Button {
                id: actButton
                required property int index
                readonly property var actionData: root.visibleActions[actButton.index] || null
                readonly property bool isCritical: root.urgency === NotificationUrgency.Critical
                readonly property color labelColor: isCritical
                                                  ? Tokens.crust
                                                  : (actButton.pressed ? Tokens.accentText : Tokens.text)
                Layout.fillWidth: true
                Layout.preferredHeight: 32

                text: {
                    if (!actButton.actionData) return "";
                    const lbl = String(actButton.actionData.text || "").trim();
                    if (lbl !== "") return lbl;
                    const ident = String(actButton.actionData.identifier || "").trim().toLowerCase();
                    return ident === "default" ? "Open" : "";
                }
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
                    if (root.notificationObject && root.service && actButton.actionData) {
                        const nid = root.notificationObject.notifId !== undefined
                                    ? root.notificationObject.notifId
                                    : root.notificationObject.id;
                        root.service.attemptInvokeAction(nid, actButton.actionData, true);
                    }
                }
            }
        }
    }
}
