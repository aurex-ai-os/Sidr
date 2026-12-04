pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../../components"
import "./notification_utils.js" as NotificationUtils

Item {
    id: root

    property var service: null
    property var notificationGroup: null
    property bool popup: false
    property real padding: 10
    property int timestampTick: 0

    readonly property var notifications: notificationGroup && notificationGroup.notifications ? notificationGroup.notifications : []
    readonly property int notificationCount: validNotifications.length
    readonly property bool multipleNotifications: notificationCount > 1
    readonly property var validNotifications: notifications.filter(function(n) {
        return n != null && (n.summary != null || n.body != null);
    })

    readonly property var sortedNotifications: root.validNotifications.slice().sort(function(a, b) {
        return (b.time || 0) - (a.time || 0);
    })
    readonly property string latestSummary: sortedNotifications.length > 0 ? (sortedNotifications[0].summary || "") : ""

    property bool hovered: false
    property bool pinnedExpanded: false
    readonly property bool expanded: !root.multipleNotifications || root.hovered || root.pinnedExpanded

    readonly property int stackExtraHeight: (root.multipleNotifications && !root.expanded)
                                            ? (root.notificationCount > 2 ? 10 : 5)
                                            : 0

    onNotificationCountChanged: {
        if (notificationCount <= 1) {
            root.pinnedExpanded = false;
        }
    }

    implicitHeight: background.implicitHeight + root.stackExtraHeight

    function destroyWithAnimation(isDiscardAll) {
        notificationAnimation.isDiscardAll = !!isDiscardAll;
        notificationAnimation.startDestroy();
    }

    function toggleExpanded() {
        if (root.multipleNotifications) {
            root.pinnedExpanded = !root.pinnedExpanded;
        }
    }

    Timer {
        id: collapseGraceTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (!hoverHandler.hovered) {
                root.hovered = false;
                if (root.service && root.notificationGroup && root.notificationGroup.appName) {
                    root.service.resumeGroupTimers(root.notificationGroup.appName);
                }
            }
        }
    }

    NotificationAnimation {
        id: notificationAnimation
        targetItem: cardShell
        dismissOvershoot: 20
        parentWidth: root.width

        onDestroyFinished: {
            if (!notificationAnimation.isDiscardAll && root.service) {
                const ids = root.notifications.map(function(n) { return n.notifId; });
                root.service.discardNotifications(ids);
            }
        }
    }

    HoverHandler {
        id: hoverHandler
        onHoveredChanged: {
            if (hoverHandler.hovered) {
                collapseGraceTimer.stop();
                root.hovered = true;
                if (root.service && root.notificationGroup && root.notificationGroup.appName) {
                    root.service.pauseGroupTimers(root.notificationGroup.appName);
                }
            } else {
                collapseGraceTimer.restart();
            }
        }
    }

    MouseArea {
        id: dragManager
        anchors.fill: parent
        acceptedButtons: Qt.RightButton | Qt.MiddleButton
        propagateComposedEvents: true

        onClicked: function(mouse) {
            if (mouse.button === Qt.RightButton) {
                root.toggleExpanded();
                mouse.accepted = true;
            } else if (mouse.button === Qt.MiddleButton) {
                root.destroyWithAnimation(false);
                mouse.accepted = true;
            } else {
                mouse.accepted = false;
            }
        }
    }

    Item {
        id: cardShell
        anchors.left: parent.left
        width: parent.width
        height: root.implicitHeight

        // Stacked Deck Layer 2 (3+ notifications)
        Rectangle {
            id: stackLayer2
            visible: opacity > 0.01
            x: 12
            y: (root.multipleNotifications && !root.expanded) ? 10 : 0
            width: Math.max(0, parent.width - 24)
            height: background.height
            radius: 13
            color: "#111317"
            border.color: Qt.rgba(1, 1, 1, 0.06)
            border.width: 1
            opacity: (root.multipleNotifications && root.notificationCount > 2 && !root.expanded) ? 0.65 : 0.0

            Behavior on y {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
        }

        // Stacked Deck Layer 1 (2+ notifications)
        Rectangle {
            id: stackLayer1
            visible: opacity > 0.01
            x: 6
            y: (root.multipleNotifications && !root.expanded) ? 5 : 0
            width: Math.max(0, parent.width - 12)
            height: background.height
            radius: 13
            color: "#15171C"
            border.color: Qt.rgba(1, 1, 1, 0.08)
            border.width: 1
            opacity: (root.multipleNotifications && !root.expanded) ? 0.88 : 0.0

            Behavior on y {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
        }

        // Foreground App Group Card
        Rectangle {
            id: background
            anchors.top: parent.top
            anchors.left: parent.left
            width: parent.width
            radius: 14
            clip: true
            color: root.hovered
                   ? Qt.rgba(0.11, 0.12, 0.145, 0.96)
                   : Qt.rgba(0.082, 0.088, 0.106, 0.94)
            border.color: root.hovered
                          ? Qt.rgba(1, 1, 1, 0.14)
                          : Qt.rgba(1, 1, 1, 0.08)
            border.width: 1
            implicitHeight: row.implicitHeight + root.padding * 2
            height: implicitHeight

            Behavior on color {
                enabled: !Tokens.reducedMotion
                ColorAnimation { duration: Tokens.animFast }
            }

            Behavior on border.color {
                enabled: !Tokens.reducedMotion
                ColorAnimation { duration: Tokens.animFast }
            }

            Behavior on implicitHeight {
                enabled: !Tokens.reducedMotion
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }

            RowLayout {
                id: row
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: root.padding
                spacing: 6

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.notificationCount <= 1 ? 0 : (root.expanded ? 8 : 5)

                    Behavior on spacing {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation {
                            duration: 200
                            easing.type: Easing.OutCubic
                        }
                    }

                    // Multi-notification App Group Header
                    Item {
                        id: topRow
                        Layout.fillWidth: true
                        implicitHeight: root.multipleNotifications ? Math.max(topTextRow.implicitHeight, headerControls.implicitHeight) : 0
                        visible: root.multipleNotifications

                        RowLayout {
                            id: topTextRow
                            anchors.left: parent.left
                            anchors.right: headerControls.left
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6
                            visible: root.multipleNotifications

                            Image {
                                id: groupSmallAppIcon
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                source: NotificationUtils.resolveIconSource(root.notificationGroup ? root.notificationGroup.appIcon : "")
                                sourceSize.width: 32
                                sourceSize.height: 32
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                mipmap: true
                                visible: source !== "" && status !== Image.Error
                            }

                            MonoIcon {
                                name: "bell"
                                size: 13
                                color: Tokens.subtext1
                                visible: !groupSmallAppIcon.visible
                            }

                            Text {
                                id: appName
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                text: root.notificationGroup ? (root.notificationGroup.appName || "") : ""
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Bold
                                color: Tokens.subtext1
                            }
                        }

                        RowLayout {
                            id: headerControls
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            visible: root.multipleNotifications

                            NotificationGroupExpandButton {
                                id: expandButton
                                count: root.notificationCount
                                expanded: root.expanded
                                fontSize: Tokens.fontSizeXs
                                onClicked: root.toggleExpanded()
                            }

                            Rectangle {
                                visible: root.expanded
                                implicitWidth: 22
                                implicitHeight: 22
                                radius: 7
                                color: clearGroupMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.22) : Qt.rgba(1, 1, 1, 0.06)

                                Behavior on color {
                                    enabled: !Tokens.reducedMotion
                                    ColorAnimation { duration: Tokens.animFast }
                                }

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 10
                                    color: clearGroupMouse.containsMouse ? "#F4505E" : Tokens.subtext1
                                }

                                MouseArea {
                                    id: clearGroupMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.destroyWithAnimation(false)
                                }
                            }
                        }
                    }

                    // Stacked (collapsed latest preview) OR Expanded (all individual cards for this app)
                    ListView {
                        id: notificationsColumn
                        implicitHeight: contentHeight
                        Layout.fillWidth: true
                        spacing: root.expanded ? 6 : 0
                        interactive: false

                        Behavior on spacing {
                            enabled: !Tokens.reducedMotion
                            NumberAnimation {
                                duration: 220
                                easing.type: Easing.OutCubic
                            }
                        }

                        model: root.expanded
                               ? root.sortedNotifications.length
                               : (root.sortedNotifications.length > 0 ? 1 : 0)

                        delegate: Item {
                            id: cardDelegateWrap
                            required property int index

                            readonly property bool compactMode: !root.expanded
                            readonly property var notifObj: cardDelegateWrap.compactMode
                                                            ? null
                                                            : (root.sortedNotifications[cardDelegateWrap.index] || null)
                            readonly property var itemNotifs: cardDelegateWrap.compactMode
                                                              ? root.sortedNotifications
                                                              : (cardDelegateWrap.notifObj ? [cardDelegateWrap.notifObj] : [])
                            readonly property bool showSubCardFrame: root.multipleNotifications && root.expanded && !cardDelegateWrap.compactMode

                            width: notificationsColumn.width
                            implicitHeight: cardFrame.implicitHeight
                            height: implicitHeight

                            property real revealProgress: Tokens.reducedMotion ? 1.0 : 0.0
                            Component.onCompleted: revealProgress = 1.0
                            opacity: revealProgress
                            scale: 0.96 + 0.04 * revealProgress
                            transformOrigin: Item.Top

                            Behavior on revealProgress {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation {
                                    duration: 210
                                    easing.type: Easing.OutCubic
                                }
                            }

                            Rectangle {
                                id: cardFrame
                                width: parent.width
                                implicitHeight: innerDelegate.implicitHeight + (cardDelegateWrap.showSubCardFrame ? 16 : 0)
                                height: implicitHeight
                                radius: cardDelegateWrap.showSubCardFrame ? 11 : 0
                                color: cardDelegateWrap.showSubCardFrame ? Qt.rgba(1, 1, 1, 0.045) : "transparent"
                                border.color: cardDelegateWrap.showSubCardFrame ? Qt.rgba(1, 1, 1, 0.07) : "transparent"
                                border.width: cardDelegateWrap.showSubCardFrame ? 1 : 0

                                NotificationDelegate {
                                    id: innerDelegate
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: cardDelegateWrap.showSubCardFrame ? 8 : 0
                                    service: root.service
                                    notifications: cardDelegateWrap.itemNotifs
                                    summary: (!cardDelegateWrap.compactMode && cardDelegateWrap.notifObj)
                                             ? (cardDelegateWrap.notifObj.summary || "")
                                             : root.latestSummary
                                    expanded: root.expanded
                                    onlyNotification: !cardDelegateWrap.compactMode
                                    appNameAlreadyShown: root.multipleNotifications
                                    timestampTick: root.timestampTick

                                    onDestroyRequested: root.destroyWithAnimation(false)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
