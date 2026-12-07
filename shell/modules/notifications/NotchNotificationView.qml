pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications
import "../../themes"
import "./notification_utils.js" as NotificationUtils

Item {
    id: root

    required property var service

    property bool notchHovered: false
    property bool isNavigating: false
    readonly property bool hovered: notchHovered || isNavigating

    property int currentIndex: 0
    property int lastNotificationCount: 0
    property int timestampUpdateCounter: 0

    readonly property var popupList: root.service ? root.service.activePopups : []
    readonly property var currentNotification: {
        if (popupList.length > currentIndex && currentIndex >= 0)
            return popupList[currentIndex];
        return popupList.length > 0 ? popupList[0] : null;
    }

    implicitWidth: hovered ? 420 : 320
    implicitHeight: mainColumn.implicitHeight

    Behavior on implicitWidth {
        enabled: !Tokens.reducedMotion
        NumberAnimation {
            duration: Tokens.animNormal
            easing.type: Easing.OutBack
            easing.overshoot: 1.2
        }
    }

    Timer {
        id: timestampUpdateTimer
        interval: 60000
        repeat: true
        running: root.visible && root.currentNotification !== null
        triggeredOnStart: false
        onTriggered: root.timestampUpdateCounter++
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: false
        acceptedButtons: Qt.MiddleButton
        propagateComposedEvents: true
        z: 50

        onWheel: function(wheel) {
            if (root.popupList.length > 1) {
                if (wheel.angleDelta.y > 0) {
                    root.navigateToPrevious();
                } else {
                    root.navigateToNext();
                }
                wheel.accepted = true;
            }
        }

        onPressed: function(mouse) {
            if (mouse.button === Qt.MiddleButton && root.currentNotification && root.service) {
                if (root.popupList.length > 1) {
                    root.isNavigating = true;
                    navigationHoverTimer.restart();
                }
                root.service.dismissPopup(root.currentNotification.notifId);
                mouse.accepted = true;
                return;
            }
            mouse.accepted = false;
        }
    }

    Timer {
        id: navigationHoverTimer
        interval: Tokens.animNormal + 50
        repeat: false
        onTriggered: {
            root.isNavigating = false;
        }
    }

    function navigateToNext() {
        if (root.popupList.length > 1) {
            root.isNavigating = true;
            navigationHoverTimer.restart();
            const nextIndex = (root.currentIndex + 1) % root.popupList.length;
            notificationStack.navigateToNotification(nextIndex);
        }
    }

    function navigateToPrevious() {
        if (root.popupList.length > 1) {
            root.isNavigating = true;
            navigationHoverTimer.restart();
            const prevIndex = root.currentIndex > 0 ? root.currentIndex - 1 : root.popupList.length - 1;
            notificationStack.navigateToNotification(prevIndex);
        }
    }

    onHoveredChanged: {
        if (!root.service) return;
        if (root.hovered) {
            root.service.pauseAllTimers();
        } else {
            root.service.resumeAllTimers();
        }
    }

    onVisibleChanged: {
        if (root.visible && root.popupList.length > 0) {
            if (root.currentIndex >= root.popupList.length) {
                root.currentIndex = Math.max(0, root.popupList.length - 1);
            }
            root.lastNotificationCount = root.popupList.length;
            if (notificationStack.depth === 0) {
                notificationStack.push(notificationComponent, {
                    "notification": root.popupList[root.currentIndex]
                }, StackView.Immediate);
            }
        } else if (!root.visible) {
            if (notificationStack.depth > 0) {
                notificationStack.clear(StackView.Immediate);
            }
            root.timestampUpdateCounter = 0;
        }
    }

    Column {
        id: mainColumn
        anchors.fill: parent
        spacing: 0

        RowLayout {
            id: contentWithScrollArea
            width: parent.width
            implicitHeight: notificationStack.implicitHeight
            height: implicitHeight
            spacing: 8

            Item {
                id: notificationArea
                Layout.fillWidth: true
                Layout.preferredHeight: notificationStack.implicitHeight

                StackView {
                    id: notificationStack
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    implicitHeight: currentItem ? currentItem.implicitHeight : 0
                    height: implicitHeight
                    clip: true

                    Component.onCompleted: {
                        if (root.popupList.length > 0) {
                            push(notificationComponent, {
                                "notification": root.popupList[0]
                            }, StackView.Immediate);
                        }
                    }

                    function navigateToNotification(index, forceDirection) {
                        if (index >= 0 && index < root.popupList.length) {
                            const newNotification = root.popupList[index];
                            const cur = notificationStack.currentItem;

                            if (!cur || !cur.notification || cur.notification.notifId !== newNotification.notifId) {
                                let direction;
                                if (forceDirection !== undefined && forceDirection !== null) {
                                    direction = forceDirection;
                                } else {
                                    direction = index > root.currentIndex ? StackView.PushTransition : StackView.PopTransition;
                                }

                                replace(notificationComponent, {
                                    "notification": newNotification
                                }, Tokens.reducedMotion ? StackView.Immediate : direction);

                                root.currentIndex = index;
                            }
                        }
                    }

                    Connections {
                        target: root.visible && root.service ? root.service : null
                        function onActivePopupsChanged() {
                            const popups = root.popupList;
                            if (popups.length === 0) {
                                notificationStack.clear(StackView.Immediate);
                                root.currentIndex = 0;
                                root.lastNotificationCount = 0;
                                return;
                            }

                            if (notificationStack.depth === 0) {
                                notificationStack.push(notificationComponent, {
                                    "notification": popups[0]
                                }, StackView.Immediate);
                                root.currentIndex = 0;
                                root.lastNotificationCount = popups.length;
                                return;
                            }

                            if (popups.length > root.lastNotificationCount && !root.hovered) {
                                const newIndex = popups.length - 1;
                                root.currentIndex = newIndex;
                                notificationStack.navigateToNotification(newIndex, StackView.PushTransition);
                                root.lastNotificationCount = popups.length;
                                return;
                            }

                            root.lastNotificationCount = popups.length;

                            const currentId = notificationStack.currentItem && notificationStack.currentItem.notification
                                              ? notificationStack.currentItem.notification.notifId
                                              : -1;
                            const oldIndex = root.currentIndex;

                            if (root.currentIndex >= popups.length) {
                                root.currentIndex = Math.max(0, popups.length - 1);
                            }

                            const nextNotif = popups[root.currentIndex];
                            let forceDirection = null;

                            if (currentId !== -1 && nextNotif && currentId !== nextNotif.notifId) {
                                if (oldIndex > 0 && root.currentIndex < oldIndex) {
                                    forceDirection = StackView.PopTransition;
                                } else if (root.currentIndex === oldIndex) {
                                    forceDirection = StackView.PushTransition;
                                }
                            }

                            notificationStack.navigateToNotification(root.currentIndex, forceDirection);
                        }
                    }

                    pushEnter: Transition {
                        PropertyAnimation {
                            property: "y"
                            from: notificationStack.height
                            to: 0
                            duration: Tokens.animNormal
                            easing.type: Easing.OutCubic
                        }
                        PropertyAnimation {
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: Tokens.animNormal
                            easing.type: Easing.OutQuart
                        }
                    }

                    pushExit: Transition {
                        PropertyAnimation {
                            property: "y"
                            from: 0
                            to: -notificationStack.height
                            duration: Tokens.animNormal
                            easing.type: Easing.OutCubic
                        }
                        PropertyAnimation {
                            property: "opacity"
                            from: 1
                            to: 0
                            duration: Tokens.animNormal
                            easing.type: Easing.OutQuart
                        }
                    }

                    popEnter: Transition {
                        PropertyAnimation {
                            property: "y"
                            from: -notificationStack.height
                            to: 0
                            duration: Tokens.animNormal
                            easing.type: Easing.OutCubic
                        }
                        PropertyAnimation {
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: Tokens.animNormal
                            easing.type: Easing.OutQuart
                        }
                    }

                    popExit: Transition {
                        PropertyAnimation {
                            property: "y"
                            from: 0
                            to: notificationStack.height
                            duration: Tokens.animNormal
                            easing.type: Easing.OutCubic
                        }
                        PropertyAnimation {
                            property: "opacity"
                            from: 1
                            to: 0
                            duration: Tokens.animNormal
                            easing.type: Easing.OutQuart
                        }
                    }
                }

                Component {
                    id: notificationComponent

                    Item {
                        id: itemDelegate
                        width: notificationStack.width
                        implicitHeight: notificationContent.implicitHeight

                        property var notification: null
                        readonly property bool isCritical: itemDelegate.notification && itemDelegate.notification.urgency === NotificationUrgency.Critical

                        Column {
                            id: notificationContent
                            width: parent.width
                            spacing: root.hovered ? 8 : 0

                            Behavior on spacing {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation {
                                    duration: Tokens.animNormal
                                    easing.type: Easing.OutBack
                                    easing.overshoot: 1.2
                                }
                            }

                            Item {
                                width: parent.width
                                property int criticalMargins: root.hovered && itemDelegate.isCritical ? 16 : 0
                                implicitHeight: mainContentRow.implicitHeight + (criticalMargins * 2)

                                Behavior on criticalMargins {
                                    enabled: !Tokens.reducedMotion
                                    NumberAnimation {
                                        duration: Tokens.animNormal
                                        easing.type: Easing.OutQuart
                                    }
                                }

                                DiagonalStripePattern {
                                    anchors.fill: parent
                                    visible: itemDelegate.isCritical
                                    radius: Tokens.radiusMd
                                    animationRunning: visible
                                }

                                RowLayout {
                                    id: mainContentRow
                                    anchors.fill: parent
                                    anchors.topMargin: parent.criticalMargins
                                    anchors.bottomMargin: parent.criticalMargins
                                    anchors.leftMargin: parent.criticalMargins > 0 ? 8 : 0
                                    anchors.rightMargin: parent.criticalMargins > 0 ? 8 : 0
                                    implicitHeight: Math.max(root.hovered ? 48 : 40, textContainer.implicitHeight)
                                    spacing: 8

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        NotificationAppIcon {
                                            id: appIcon
                                            property int iconSize: root.hovered ? 48 : 36
                                            Layout.preferredWidth: iconSize
                                            Layout.preferredHeight: iconSize
                                            Layout.alignment: Qt.AlignTop
                                            size: iconSize
                                            radius: Tokens.radiusMd
                                            appName: itemDelegate.notification ? itemDelegate.notification.appName : ""
                                            appIcon: itemDelegate.notification ? itemDelegate.notification.appIcon : ""
                                            image: itemDelegate.notification ? itemDelegate.notification.image : ""
                                            summary: itemDelegate.notification ? itemDelegate.notification.summary : ""
                                            urgency: itemDelegate.notification ? itemDelegate.notification.urgency : NotificationUrgency.Normal

                                            Behavior on iconSize {
                                                enabled: !Tokens.reducedMotion
                                                NumberAnimation {
                                                    duration: Tokens.animNormal
                                                    easing.type: Easing.OutQuart
                                                }
                                            }
                                        }

                                        Item {
                                            id: textContainer
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            implicitHeight: root.hovered ? textColumnExpanded.implicitHeight : textRowCollapsed.implicitHeight

                                            Column {
                                                id: textColumnExpanded
                                                width: parent.width
                                                spacing: 4
                                                visible: root.hovered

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
                                                            text: itemDelegate.notification ? itemDelegate.notification.summary : ""
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: Tokens.fontSizeMd
                                                            font.weight: Font.Bold
                                                            font.underline: itemDelegate.isCritical && root.hovered
                                                            color: itemDelegate.isCritical ? Tokens.red : Tokens.text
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
                                                            text: itemDelegate.notification ? ("• " + itemDelegate.notification.appName) : ""
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: Tokens.fontSizeSm
                                                            font.weight: Font.Bold
                                                            color: itemDelegate.isCritical ? Tokens.red : Tokens.overlay0
                                                            elide: Text.ElideRight
                                                            maximumLineCount: 1
                                                            wrapMode: Text.NoWrap
                                                            verticalAlignment: Text.AlignVCenter
                                                            visible: text !== ""
                                                        }
                                                    }

                                                    Text {
                                                        id: timestampText
                                                        text: itemDelegate.notification
                                                              ? NotificationUtils.getFriendlyNotifTimeString(itemDelegate.notification.time, root.timestampUpdateCounter)
                                                              : ""
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: Tokens.fontSizeSm
                                                        font.weight: Font.Bold
                                                        color: itemDelegate.isCritical ? Tokens.red : Tokens.overlay0
                                                        verticalAlignment: Text.AlignVCenter
                                                        visible: text !== ""
                                                    }
                                                }

                                                Text {
                                                    width: parent.width
                                                    text: itemDelegate.notification
                                                          ? NotificationUtils.processNotificationBody(itemDelegate.notification.body, itemDelegate.notification.appName)
                                                          : ""
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeSm
                                                    font.weight: itemDelegate.isCritical ? Font.Bold : Font.Normal
                                                    color: itemDelegate.isCritical ? Tokens.red : Tokens.subtext1
                                                    wrapMode: Text.Wrap
                                                    maximumLineCount: 3
                                                    elide: Text.ElideRight
                                                    visible: text !== ""
                                                }
                                            }

                                            Row {
                                                id: textRowCollapsed
                                                width: parent.width
                                                height: parent.height
                                                spacing: 4
                                                visible: !root.hovered

                                                Text {
                                                    id: summaryCollapsed
                                                    property real combinedImplicitWidth: implicitWidth + (bodyCollapsed.visible ? bodyCollapsed.implicitWidth + bulletCollapsed.implicitWidth + parent.spacing * 2 : 0)
                                                    width: {
                                                        if (combinedImplicitWidth <= parent.width)
                                                            return implicitWidth;
                                                        return Math.max(0, parent.width - (bodyCollapsed.visible ? bodyCollapsed.width + bulletCollapsed.width + parent.spacing * 2 : 0));
                                                    }
                                                    text: itemDelegate.notification ? itemDelegate.notification.summary : ""
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeMd
                                                    font.weight: Font.Bold
                                                    color: itemDelegate.isCritical ? Tokens.red : Tokens.text
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    wrapMode: Text.NoWrap
                                                    verticalAlignment: Text.AlignVCenter
                                                }

                                                Text {
                                                    id: bulletCollapsed
                                                    text: "•"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeMd
                                                    font.weight: Font.Bold
                                                    color: itemDelegate.isCritical ? Tokens.red : Tokens.overlay0
                                                    verticalAlignment: Text.AlignVCenter
                                                    visible: itemDelegate.notification && itemDelegate.notification.body && itemDelegate.notification.body.length > 0
                                                }

                                                Text {
                                                    id: bodyCollapsed
                                                    property real availableWidth: parent.width - summaryCollapsed.implicitWidth - (visible ? bulletCollapsed.implicitWidth + parent.spacing * 2 : 0)
                                                    width: {
                                                        if (summaryCollapsed.combinedImplicitWidth <= parent.width)
                                                            return implicitWidth;
                                                        return Math.min(implicitWidth, Math.max(60, availableWidth, parent.width * 0.3));
                                                    }
                                                    text: itemDelegate.notification
                                                          ? NotificationUtils.processNotificationBody(itemDelegate.notification.body || "", itemDelegate.notification.appName).replace(/\n/g, " ")
                                                          : ""
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeSm
                                                    font.weight: itemDelegate.isCritical ? Font.Bold : Font.Normal
                                                    color: itemDelegate.isCritical ? Tokens.red : Tokens.subtext1
                                                    wrapMode: Text.NoWrap
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                    verticalAlignment: Text.AlignVCenter
                                                    visible: text.length > 0
                                                }
                                            }
                                        }
                                    }

                                    Item {
                                        property int buttonSize: root.hovered ? 24 : 0
                                        Layout.preferredWidth: buttonSize
                                        Layout.preferredHeight: buttonSize
                                        Layout.alignment: Qt.AlignTop
                                        z: 200

                                        Behavior on buttonSize {
                                            enabled: !Tokens.reducedMotion
                                            NumberAnimation {
                                                duration: Tokens.animNormal
                                                easing.type: Easing.OutQuart
                                            }
                                        }

                                        Loader {
                                            anchors.fill: parent
                                            active: root.hovered

                                            sourceComponent: NotificationDismissButton {
                                                urgency: itemDelegate.notification ? itemDelegate.notification.urgency : NotificationUrgency.Normal
                                                onClicked: {
                                                    if (itemDelegate.notification && root.service) {
                                                        root.service.dismissPopup(itemDelegate.notification.notifId);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            NotificationActionButtons {
                                width: parent.width
                                actions: itemDelegate.notification && !itemDelegate.notification.isCached
                                         ? (itemDelegate.notification.actions || [])
                                         : []
                                showWhen: root.hovered
                                notificationObject: itemDelegate.notification
                                service: root.service
                                urgency: itemDelegate.notification ? itemDelegate.notification.urgency : NotificationUrgency.Normal
                                z: 200
                            }
                        }
                    }
                }
            }

            // Vertical dot page indicators when multiple active popups exist
            Item {
                id: pageIndicators
                Layout.preferredWidth: (root.popupList.length > 1) ? 8 : 0
                Layout.preferredHeight: 32
                Layout.alignment: Qt.AlignVCenter
                visible: root.popupList.length > 1
                clip: true

                Behavior on Layout.preferredWidth {
                    enabled: !Tokens.reducedMotion
                    NumberAnimation {
                        duration: Tokens.animNormal
                        easing.type: Easing.OutQuart
                    }
                }

                Column {
                    id: dotsColumn
                    width: parent.width
                    spacing: 4

                    y: {
                        if (root.popupList.length <= 3)
                            return 0;

                        const totalNotifications = root.popupList.length;
                        const dotHeight = 8 + 4;
                        const maxY = -(totalNotifications - 3) * dotHeight;
                        const cur = root.currentIndex;

                        let targetY = 0;
                        if (cur >= 1 && cur < totalNotifications - 1) {
                            targetY = -(cur - 1) * dotHeight;
                        } else if (cur >= totalNotifications - 1) {
                            targetY = maxY;
                        }
                        return Math.max(maxY, Math.min(0, targetY));
                    }

                    Behavior on y {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation {
                            duration: Tokens.animNormal
                            easing.type: Easing.OutCubic
                        }
                    }

                    Repeater {
                        model: root.popupList.length

                        Rectangle {
                            required property int index
                            width: 8
                            height: 8
                            radius: 4
                            readonly property bool isCriticalDot: root.popupList[index] && root.popupList[index].urgency === NotificationUrgency.Critical
                            color: isCriticalDot
                                   ? Tokens.red
                                   : (index === root.currentIndex ? Tokens.text : Tokens.surface2)
                            scale: index === root.currentIndex ? 1.0 : 0.5

                            Behavior on color {
                                enabled: !Tokens.reducedMotion
                                ColorAnimation {
                                    duration: Tokens.animNormal
                                    easing.type: Easing.OutCubic
                                }
                            }

                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation {
                                    duration: Tokens.animNormal
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
