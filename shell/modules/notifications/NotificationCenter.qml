pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../../themes"

PanelWindow {
    id: drawer

    required property NotificationService service
    property bool open: false

    function show() {
        drawer.open = true;
        if (drawer.service) {
            drawer.service.markAllRead();
        }
        Qt.callLater(function() {
            drawerRoot.forceActiveFocus();
        });
    }

    function hide() {
        drawer.open = false;
    }

    function toggle() {
        if (drawer.open) {
            drawer.hide();
        } else {
            drawer.show();
        }
    }

    visible: drawer.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-notification-center"
    WlrLayershell.keyboardFocus: drawer.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: drawerRoot
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            drawer.hide();
        }

        // Click outside drawer to close
        MouseArea {
            anchors.fill: parent
            onClicked: drawer.hide()
        }

        Rectangle {
            id: panelCard
            width: Math.min(400, parent.width - Tokens.spaceLg * 2)
            anchors {
                top: parent.top
                bottom: parent.bottom
                right: parent.right
                topMargin: Tokens.panelHeight + Tokens.panelMarginTop + Tokens.spaceSm
                bottomMargin: Tokens.spaceMd
                rightMargin: Tokens.panelMarginSide
            }
            radius: Tokens.radiusLg
            color: "#f21e1e2e"
            border.width: 1.5
            border.color: Tokens.borderActive
            opacity: drawer.open ? 1.0 : 0.0

            Behavior on opacity {
                NumberAnimation { duration: Tokens.animFast }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceMd

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        text: "󰂚  Notifications"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeLg
                        font.weight: Font.Bold
                        color: Tokens.mauve
                    }

                    Item { Layout.fillWidth: true }

                    // Clear All button
                    Rectangle {
                        visible: drawer.service.historyItems.length > 0
                        implicitHeight: 28
                        implicitWidth: clearLabel.implicitWidth + Tokens.spaceMd
                        radius: Tokens.radiusSm
                        color: clearMouse.containsMouse ? Tokens.surface1 : Tokens.surface0

                        Text {
                            id: clearLabel
                            anchors.centerIn: parent
                            text: "Clear All"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }

                        MouseArea {
                            id: clearMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: drawer.service.clearAll()
                        }
                    }

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Tokens.radiusSm
                        color: closeMouse.containsMouse ? Tokens.surface1 : Tokens.surface0

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            id: closeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: drawer.hide()
                        }
                    }
                }

                // Do Not Disturb row
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 42
                    radius: Tokens.radiusMd
                    color: Tokens.surface0

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceMd
                        anchors.rightMargin: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        Text {
                            text: drawer.service.dndEnabled ? "󰂛  Do Not Disturb: ON" : "󰂜  Do Not Disturb: OFF"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.DemiBold
                            color: drawer.service.dndEnabled ? Tokens.yellow : Tokens.text
                        }

                        Item { Layout.fillWidth: true }

                        // Switch control
                        Rectangle {
                            implicitWidth: 42
                            implicitHeight: 22
                            radius: Tokens.radiusPill
                            color: drawer.service.dndEnabled ? Tokens.mauve : Tokens.surface2

                            Rectangle {
                                width: 16
                                height: 16
                                radius: 8
                                anchors.verticalCenter: parent.verticalCenter
                                x: drawer.service.dndEnabled ? (parent.width - width - 3) : 3
                                color: Tokens.crust

                                Behavior on x {
                                    NumberAnimation { duration: Tokens.animFast }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: drawer.service.toggleDnd()
                            }
                        }
                    }
                }

                // Empty state
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: drawer.service.historyItems.length === 0
                    radius: Tokens.radiusMd
                    color: Tokens.mantle

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "󰂜"
                            font.family: Tokens.fontMono
                            font.pixelSize: 28
                            color: Tokens.overlay0
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "No notifications"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            color: Tokens.subtext0
                        }
                    }
                }

                // Notification History List
                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: drawer.service.historyItems.length > 0
                    clip: true
                    spacing: Tokens.spaceSm
                    model: drawer.service.historyItems

                    delegate: Rectangle {
                        id: histItem
                        required property var modelData

                        readonly property bool isCritical: histItem.modelData.urgency === NotificationUrgency.Critical

                        width: ListView.view.width
                        implicitHeight: histBody.implicitHeight + Tokens.spaceMd * 2
                        radius: Tokens.radiusMd
                        color: Tokens.surface0
                        border.width: histItem.isCritical ? 1 : 0
                        border.color: Tokens.red

                        ColumnLayout {
                            id: histBody
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceMd
                            spacing: Tokens.spaceXs

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Tokens.spaceSm

                                Text {
                                    text: histItem.modelData.appName
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.Bold
                                    color: histItem.isCritical ? Tokens.red : Tokens.mauve
                                }

                                Text {
                                    text: histItem.modelData.timestamp
                                    font.family: Tokens.fontMono
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.overlay0
                                }

                                Item { Layout.fillWidth: true }

                                Rectangle {
                                    implicitWidth: 22
                                    implicitHeight: 22
                                    radius: Tokens.radiusSm
                                    color: itemDismissMouse.containsMouse ? Tokens.surface1 : "transparent"

                                    Text {
                                        anchors.centerIn: parent
                                        text: "✕"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: Tokens.subtext0
                                    }

                                    MouseArea {
                                        id: itemDismissMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: drawer.service.dismissHistory(histItem.modelData.notifId)
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                visible: text !== ""
                                text: histItem.modelData.summary
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeMd
                                font.weight: Font.Bold
                                color: Tokens.text
                            }

                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                visible: text !== ""
                                text: histItem.modelData.body
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.subtext1
                            }
                        }
                    }
                }
            }
        }
    }
}
