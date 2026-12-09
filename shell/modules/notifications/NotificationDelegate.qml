pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Notifications
import "../../themes"
import "./notification_utils.js" as NotificationUtils

Item {
    id: root

    property var service: null
    property var notificationObject: null
    property var notifications: []
    property string summary: ""
    property bool expanded: false
    property real fontSize: Tokens.fontSizeSm
    property bool onlyNotification: false
    property bool appNameAlreadyShown: false
    property int timestampTick: 0

    readonly property var sortedNotifications: (root.notifications || []).slice().sort(function(a, b) {
        return (a.time || 0) - (b.time || 0);
    })
    readonly property var latestNotification: sortedNotifications.length > 0
                                              ? sortedNotifications[sortedNotifications.length - 1]
                                              : root.notificationObject
    readonly property bool isCritical: latestNotification && latestNotification.urgency === NotificationUrgency.Critical
    readonly property bool isValid: !!(latestNotification && (latestNotification.summary || latestNotification.body))

    signal destroyRequested()

    implicitHeight: mainNotificationColumn.implicitHeight

    function destroyWithAnimation() {
        notificationAnimation.startDestroy();
    }

    NotificationAnimation {
        id: notificationAnimation
        targetItem: background
        dismissOvershoot: 20
        parentWidth: root.width

        onDestroyFinished: {
            if (!root.service) return;
            if (root.notifications && root.notifications.length > 0) {
                const ids = root.notifications.map(function(n) { return n.notifId; });
                root.service.discardNotifications(ids);
            } else if (root.notificationObject) {
                root.service.discardNotification(root.notificationObject.notifId);
            }
        }
    }

    MouseArea {
        id: dragManager
        anchors.fill: root
        acceptedButtons: Qt.MiddleButton
        propagateComposedEvents: true

        onPressed: function(mouse) {
            if (mouse.button === Qt.MiddleButton) {
                root.destroyWithAnimation();
                mouse.accepted = true;
                return;
            }
            mouse.accepted = false;
        }
    }

    Column {
        id: mainNotificationColumn
        width: parent.width
        spacing: (root.onlyNotification || root.expanded) ? 8 : 0

        Item {
            id: background
            width: parent.width
            property int criticalMargins: (root.onlyNotification || root.expanded) && root.isCritical ? 12 : 0
            implicitHeight: contentColumn.implicitHeight + (criticalMargins * 2)
            height: implicitHeight
            visible: root.isValid

            Behavior on height {
                enabled: !Tokens.reducedMotion
                NumberAnimation {
                    duration: Tokens.animNormal
                    easing.type: Easing.OutCubic
                }
            }

            DiagonalStripePattern {
                id: stripeContainer
                anchors.fill: parent
                visible: root.isCritical
                radius: Tokens.radiusMd
                animationRunning: visible
            }

            ColumnLayout {
                id: contentColumn
                anchors.fill: parent
                anchors.topMargin: background.criticalMargins
                anchors.bottomMargin: background.criticalMargins
                anchors.leftMargin: background.criticalMargins > 0 ? 8 : 0
                anchors.rightMargin: background.criticalMargins > 0 ? 8 : 0
                spacing: (root.onlyNotification || root.expanded) ? 8 : 0

                // Individual notification layout (single notification or single-item subgroup)
                RowLayout {
                    id: mainContentRow
                    Layout.fillWidth: true
                    implicitHeight: Math.max(root.onlyNotification ? 48 : 32, textColumn.implicitHeight)
                    spacing: 8
                    visible: root.onlyNotification

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        NotificationAppIcon {
                            Layout.preferredWidth: root.onlyNotification ? 48 : 32
                            Layout.preferredHeight: root.onlyNotification ? 48 : 32
                            Layout.alignment: Qt.AlignTop
                            size: root.onlyNotification ? 48 : 32
                            radius: Tokens.radiusMd
                            appName: root.latestNotification ? root.latestNotification.appName : ""
                            appIcon: root.latestNotification ? root.latestNotification.appIcon : ""
                            image: root.latestNotification ? root.latestNotification.image : ""
                            summary: root.latestNotification ? root.latestNotification.summary : ""
                            urgency: root.latestNotification ? root.latestNotification.urgency : NotificationUrgency.Normal
                        }

                        Column {
                            id: textColumn
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: root.onlyNotification ? 4 : 0

                            RowLayout {
                                width: parent.width
                                spacing: 4

                                Row {
                                    id: leftTextsContainer
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 4

                                    Text {
                                        id: summaryText
                                        property real combinedImplicitWidth: implicitWidth + (appNameText.visible ? appNameText.implicitWidth + parent.spacing : 0)
                                        width: {
                                            if (combinedImplicitWidth <= leftTextsContainer.width)
                                                return implicitWidth;
                                            return Math.max(0, leftTextsContainer.width - (appNameText.visible ? appNameText.width + parent.spacing : 0));
                                        }
                                        text: root.latestNotification ? root.latestNotification.summary : ""
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeMd
                                        font.weight: Font.Bold
                                        font.underline: root.isCritical && root.onlyNotification
                                        color: root.isCritical ? Tokens.red : Tokens.text
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                        wrapMode: Text.NoWrap
                                        verticalAlignment: Text.AlignVCenter
                                    }

                                    Text {
                                        id: appNameText
                                        property real availableWidth: leftTextsContainer.width - summaryText.implicitWidth - (visible ? parent.spacing : 0)
                                        width: {
                                            if (summaryText.combinedImplicitWidth <= leftTextsContainer.width)
                                                return implicitWidth;
                                            return Math.min(implicitWidth, Math.max(60, availableWidth, leftTextsContainer.width * 0.3));
                                        }
                                        text: root.latestNotification ? ("• " + root.latestNotification.appName) : ""
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.Bold
                                        color: root.isCritical ? Tokens.red : Tokens.overlay0
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                        wrapMode: Text.NoWrap
                                        verticalAlignment: Text.AlignVCenter
                                        visible: text !== "" && !root.appNameAlreadyShown
                                    }
                                }

                                Text {
                                    id: timestampText
                                    text: root.latestNotification
                                          ? NotificationUtils.getFriendlyNotifTimeString(root.latestNotification.time, root.timestampTick)
                                          : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.Bold
                                    color: root.isCritical ? Tokens.red : Tokens.overlay0
                                    verticalAlignment: Text.AlignVCenter
                                    visible: text !== ""
                                    Layout.alignment: Qt.AlignVCenter
                                }
                            }

                            Text {
                                width: parent.width
                                text: root.latestNotification
                                      ? NotificationUtils.processNotificationBody(root.latestNotification.body, root.latestNotification.appName)
                                      : ""
                                font.family: Tokens.fontSans
                                font.pixelSize: root.fontSize
                                font.weight: root.isCritical ? Font.Bold : Font.Normal
                                color: root.isCritical ? Tokens.red : Tokens.subtext1
                                wrapMode: root.onlyNotification ? Text.Wrap : Text.NoWrap
                                maximumLineCount: root.onlyNotification ? 3 : 1
                                elide: Text.ElideRight
                                visible: root.onlyNotification || text !== ""
                            }
                        }
                    }

                    Item {
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignTop

                        NotificationDismissButton {
                            visibleWhen: root.onlyNotification
                            urgency: root.latestNotification ? root.latestNotification.urgency : NotificationUrgency.Normal
                            onClicked: root.destroyWithAnimation()
                        }
                    }
                }

                // Grouped notification layout (collapsed compact preview OR expanded summary stack)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: !root.onlyNotification

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        NotificationAppIcon {
                            Layout.preferredWidth: root.expanded ? 48 : 32
                            Layout.preferredHeight: root.expanded ? 48 : 32
                            Layout.alignment: Qt.AlignTop
                            size: root.expanded ? 48 : 32
                            radius: Tokens.radiusMd
                            appName: root.latestNotification ? root.latestNotification.appName : ""
                            appIcon: root.latestNotification ? root.latestNotification.appIcon : ""
                            image: root.latestNotification ? root.latestNotification.image : ""
                            summary: root.latestNotification ? root.latestNotification.summary : ""
                            urgency: root.latestNotification ? root.latestNotification.urgency : NotificationUrgency.Normal
                        }

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: root.expanded ? columnLayout.implicitHeight : rowLayout.implicitHeight

                            // Expanded summary subgroup (multiple notifications with same summary)
                            RowLayout {
                                id: columnLayout
                                width: parent.width
                                spacing: 8
                                visible: root.expanded

                                Column {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    RowLayout {
                                        width: parent.width
                                        spacing: 4

                                        Text {
                                            Layout.fillWidth: true
                                            text: root.summary || (root.latestNotification ? root.latestNotification.summary : "")
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeMd
                                            font.weight: Font.Bold
                                            font.underline: root.isCritical && root.expanded
                                            color: root.isCritical ? Tokens.red : Tokens.text
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            text: root.latestNotification
                                                  ? NotificationUtils.getFriendlyNotifTimeString(root.latestNotification.time, root.timestampTick)
                                                  : ""
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Bold
                                            color: root.isCritical ? Tokens.red : Tokens.overlay0
                                            visible: text !== ""
                                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                                        }
                                    }

                                    Column {
                                        id: expandedBodiesCol
                                        width: parent.width
                                        spacing: 4

                                        Repeater {
                                            model: root.sortedNotifications.length

                                            Text {
                                                id: expandedBodyText
                                                required property int index
                                                readonly property var notifItem: root.sortedNotifications[expandedBodyText.index] || null
                                                width: expandedBodiesCol.width
                                                text: expandedBodyText.notifItem
                                                      ? NotificationUtils.processNotificationBody(expandedBodyText.notifItem.body || "", expandedBodyText.notifItem.appName)
                                                      : ""
                                                font.family: Tokens.fontSans
                                                font.pixelSize: root.fontSize
                                                font.weight: (expandedBodyText.notifItem && expandedBodyText.notifItem.urgency === NotificationUrgency.Critical)
                                                             ? Font.Bold
                                                             : Font.Normal
                                                color: (expandedBodyText.notifItem && expandedBodyText.notifItem.urgency === NotificationUrgency.Critical)
                                                       ? Tokens.red
                                                       : Tokens.subtext1
                                                wrapMode: Text.Wrap
                                                maximumLineCount: 3
                                                elide: Text.ElideRight
                                                visible: text.length > 0
                                            }
                                        }
                                    }
                                }
                            }

                            // Collapsed compact single-line preview
                            RowLayout {
                                id: rowLayout
                                width: parent.width
                                spacing: 4
                                visible: !root.expanded

                                Text {
                                    Layout.maximumWidth: parent.width * 0.45
                                    text: root.summary || (root.latestNotification ? root.latestNotification.summary : "")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeMd
                                    font.weight: Font.Bold
                                    color: root.isCritical ? Tokens.red : Tokens.text
                                    elide: Text.ElideRight
                                }

                                Text {
                                    text: "•"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeMd
                                    font.weight: Font.Bold
                                    color: root.isCritical ? Tokens.red : Tokens.overlay0
                                    visible: root.latestNotification && root.latestNotification.body && root.latestNotification.body.length > 0
                                }

                                Text {
                                    text: root.latestNotification
                                          ? NotificationUtils.processNotificationBody(root.latestNotification.body || "", root.latestNotification.appName).replace(/\n/g, " ")
                                          : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: root.fontSize
                                    font.weight: root.isCritical ? Font.Bold : Font.Normal
                                    color: root.isCritical ? Tokens.red : Tokens.subtext1
                                    wrapMode: Text.NoWrap
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                    visible: text.length > 0
                                }
                            }
                        }
                    }

                    Item {
                        Layout.preferredWidth: root.expanded ? 24 : 0
                        Layout.minimumWidth: 0
                        Layout.preferredHeight: 24
                        Layout.alignment: Qt.AlignTop

                        NotificationDismissButton {
                            visibleWhen: root.expanded
                            urgency: root.latestNotification ? root.latestNotification.urgency : NotificationUrgency.Normal
                            onClicked: root.destroyWithAnimation()
                        }
                    }
                }
            }
        }

        NotificationActionButtons {
            width: parent.width
            actions: root.latestNotification && !root.latestNotification.isCached
                     ? (root.latestNotification.actions || [])
                     : []
            showWhen: root.onlyNotification || root.expanded
            notificationObject: root.latestNotification
            service: root.service
            urgency: root.latestNotification ? root.latestNotification.urgency : NotificationUrgency.Normal
        }
    }
}
