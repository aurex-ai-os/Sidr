pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Widgets
import "../../themes"
import "../../components"

Rectangle {
    id: root

    property var service: null
    property bool active: false
    property int timestampTick: 0
    property var cascadeItems: []
    property int cascadeIndex: -1

    signal closeRequested()

    readonly property int totalCount: root.service && root.service.historyItems ? root.service.historyItems.length : 0
    readonly property bool dnd: root.service ? root.service.dndEnabled : false

    color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.96)
    radius: 22
    border.color: Tokens.border
    border.width: 1
    clip: true

    function discardAllWithAnimation() {
        if (!root.service || root.service.appNameList.length === 0) {
            if (root.service) root.service.clearAll();
            return;
        }
        const children = notificationList.contentItem.children;
        const items = [];
        for (let i = 0; i < children.length; i++) {
            if (children[i] && typeof children[i].destroyWithAnimation === "function") {
                items.push(children[i]);
            }
        }
        if (items.length === 0 || Tokens.reducedMotion) {
            root.service.clearAll();
            return;
        }
        root.cascadeItems = items;
        root.cascadeIndex = items.length - 1;
        cascadeTimer.restart();
    }

    HoverHandler {
        id: panelHoverHandler
        onHoveredChanged: {
            if (hovered && root.service) {
                root.service.markAllRead();
            }
        }
    }

    Timer {
        id: timestampUpdateTimer
        interval: 60000
        repeat: true
        running: root.active && root.service && root.service.appNameList.length > 0
        onTriggered: root.timestampTick++
    }

    Timer {
        id: cascadeTimer
        interval: 80
        repeat: true
        onTriggered: {
            if (root.cascadeIndex >= 0) {
                const item = root.cascadeItems[root.cascadeIndex];
                if (item && typeof item.destroyWithAnimation === "function") {
                    item.destroyWithAnimation(true);
                }
                root.cascadeIndex--;
            } else {
                stop();
                root.cascadeItems = [];
                discardAllTimer.restart();
            }
        }
    }

    Timer {
        id: discardAllTimer
        interval: Tokens.animNormal + 60
        repeat: false
        onTriggered: {
            if (root.service) root.service.clearAll();
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 10

        // Obsidian Top Header Bar matching Dashboard
        RowLayout {
            Layout.fillWidth: true
            spacing: 7

            Text {
                text: "Notifications"
                font.family: Tokens.fontSans
                font.pixelSize: 15
                font.weight: Font.Bold
                color: Tokens.textPrimary
            }

            Rectangle {
                visible: root.totalCount > 0
                implicitWidth: Math.max(20, countLbl.implicitWidth + 10)
                implicitHeight: 18
                radius: 9
                color: Tokens.hover

                Text {
                    id: countLbl
                    anchors.centerIn: parent
                    text: String(root.totalCount)
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    font.features: ({ "tnum": 1 })
                    color: Tokens.textPrimary
                }
            }

            Item { Layout.fillWidth: true }

            // DND Toggle
            Rectangle {
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: root.dnd
                       ? Tokens.accent
                       : (dndMouse.containsMouse ? Tokens.hover : Tokens.hover)

                Behavior on color {
                    enabled: !Tokens.reducedMotion
                    ColorAnimation { duration: Tokens.animFast }
                }

                MonoIcon {
                    anchors.centerIn: parent
                    name: root.dnd ? "bell-off" : "bell"
                    size: 12
                    color: root.dnd ? Tokens.accentForeground : (dndMouse.containsMouse ? Tokens.textPrimary : Tokens.textSecondary)
                }

                MouseArea {
                    id: dndMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.service) root.service.toggleDnd();
                    }
                }
            }

            // Clear All Button
            Rectangle {
                enabled: root.totalCount > 0
                opacity: root.totalCount > 0 ? 1.0 : 0.42
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: broomMouse.pressed
                       ? Tokens.red
                       : (broomMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.20) : Tokens.hover)

                Behavior on color {
                    enabled: !Tokens.reducedMotion
                    ColorAnimation { duration: Tokens.animFast }
                }

                Text {
                    anchors.centerIn: parent
                    text: "󰃢"
                    font.family: Tokens.fontMono
                    font.pixelSize: 13
                    color: broomMouse.pressed ? Tokens.crust : (broomMouse.containsMouse ? Tokens.danger : Tokens.textSecondary)
                }

                MouseArea {
                    id: broomMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.discardAllWithAnimation()
                }
            }

            // Close Button
            Rectangle {
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: closeMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.20) : Tokens.hover

                Behavior on color {
                    enabled: !Tokens.reducedMotion
                    ColorAnimation { duration: Tokens.animFast }
                }

                MonoIcon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 11
                    color: closeMouse.containsMouse ? Tokens.danger : Tokens.textSecondary
                }

                MouseArea {
                    id: closeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeRequested()
                }
            }
        }

        // Scrollable Grouped Notification Stack List (matches Dashboard height)
        ClippingRectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: "transparent"
            radius: 14

            Flickable {
                id: notifFlickable
                anchors.fill: parent
                contentWidth: width
                contentHeight: notificationList.contentHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                ScrollBar.vertical: ScrollBar {
                    policy: notifFlickable.contentHeight > notifFlickable.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                    width: 4
                    contentItem: Rectangle {
                        implicitWidth: 4
                        radius: 2
                        color: Tokens.hover
                    }
                    background: Item {}
                }

                ListView {
                    id: notificationList
                    width: notifFlickable.width
                    height: contentHeight
                    spacing: 8
                    model: root.service ? root.service.appNameList : []
                    interactive: false

                    delegate: NotificationGroup {
                        required property int index
                        required property string modelData
                        width: notificationList.width
                        service: root.service
                        notificationGroup: root.service && root.service.groupsByAppName
                                           ? root.service.groupsByAppName[modelData]
                                           : null
                        popup: false
                        timestampTick: root.timestampTick
                    }
                }
            }

            // Empty State
            Column {
                anchors.centerIn: parent
                spacing: 8
                visible: !root.service || root.service.appNameList.length === 0

                MonoIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: root.dnd ? "bell-off" : "bell"
                    size: 36
                    color: Tokens.textPrimary
                    opacity: 0.20
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.dnd ? "Do Not Disturb is on" : "No notifications"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.Medium
                    color: Tokens.textSecondary
                    opacity: 0.80
                }
            }
        }
    }
}
