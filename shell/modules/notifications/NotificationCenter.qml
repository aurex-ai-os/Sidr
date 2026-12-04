pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../themes"
import "../../components"

PanelWindow {
    id: drawer

    required property NotificationService service
    property bool open: false
    property int timestampTick: 0
    property var cascadeItems: []
    property int cascadeIndex: -1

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

    function discardAllWithAnimation() {
        if (!drawer.service || drawer.service.appNameList.length === 0) {
            if (drawer.service) drawer.service.clearAll();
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
            drawer.service.clearAll();
            return;
        }
        drawer.cascadeItems = items;
        drawer.cascadeIndex = items.length - 1;
        cascadeTimer.restart();
    }

    Timer {
        id: timestampUpdateTimer
        interval: 60000
        repeat: true
        running: drawer.open && drawer.service && drawer.service.appNameList.length > 0
        onTriggered: drawer.timestampTick++
    }

    Timer {
        id: cascadeTimer
        interval: 90
        repeat: true
        onTriggered: {
            if (drawer.cascadeIndex >= 0) {
                const item = drawer.cascadeItems[drawer.cascadeIndex];
                if (item && typeof item.destroyWithAnimation === "function") {
                    item.destroyWithAnimation(true);
                }
                drawer.cascadeIndex--;
            } else {
                stop();
                drawer.cascadeItems = [];
                discardAllTimer.restart();
            }
        }
    }

    Timer {
        id: discardAllTimer
        interval: Tokens.animNormal + 60
        repeat: false
        onTriggered: {
            if (drawer.service) drawer.service.clearAll();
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

        Shortcut {
            sequence: "Ctrl+L"
            enabled: drawer.open
            onActivated: drawer.discardAllWithAnimation()
        }

        MouseArea {
            anchors.fill: parent
            onClicked: drawer.hide()
        }

        StyledRect {
            id: panelCard
            width: Math.min(410, parent.width - Tokens.spaceLg * 2)
            anchors {
                top: parent.top
                bottom: parent.bottom
                right: parent.right
                topMargin: Tokens.panelHeight + Tokens.panelMarginTop + Tokens.spaceSm
                bottomMargin: Tokens.spaceMd
                rightMargin: Tokens.panelMarginSide
            }
            variant: "popup"
            radius: 18
            clip: true
            opacity: drawer.open ? 1.0 : 0.0

            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animFast }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 6

                // Ambxst-style segmented top control bar
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    Layout.maximumHeight: 32
                    spacing: 4

                    StyledRect {
                        id: titleRect
                        variant: "internal"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 10

                        Text {
                            anchors.centerIn: parent
                            text: "Notifications"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            font.weight: Font.Bold
                            color: Tokens.text
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }

                    StyledRect {
                        id: dndToggle
                        readonly property bool dnd: drawer.service ? drawer.service.dndEnabled : false
                        variant: dndToggle.dnd ? "focus" : "internal"
                        active: dndToggle.dnd
                        hovered: dndHover.containsMouse
                        Layout.preferredWidth: 32
                        Layout.fillHeight: true
                        radius: dndToggle.dnd ? 8 : 10

                        MonoIcon {
                            anchors.centerIn: parent
                            name: dndToggle.dnd ? "bell-off" : "bell"
                            size: 16
                            color: dndToggle.dnd ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: dndHover
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: {
                                if (drawer.service) drawer.service.toggleDnd();
                            }
                        }
                    }

                    StyledRect {
                        id: clearButton
                        variant: "internal"
                        hovered: broomHover.containsMouse
                        Layout.preferredWidth: 32
                        Layout.fillHeight: true
                        radius: 10
                        color: broomHover.pressed
                               ? Tokens.red
                               : (broomHover.containsMouse ? Tokens.pillHover : Tokens.glassRecessed)

                        Text {
                            anchors.centerIn: parent
                            text: "󰃢"
                            font.family: Tokens.fontMono
                            font.pixelSize: 16
                            color: broomHover.pressed ? Tokens.crust : (broomHover.containsMouse ? Tokens.red : Tokens.subtext1)
                        }

                        MouseArea {
                            id: broomHover
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: drawer.discardAllWithAnimation()
                        }
                    }

                    StyledRect {
                        id: closeButton
                        variant: "internal"
                        hovered: closeMouse.containsMouse
                        Layout.preferredWidth: 32
                        Layout.fillHeight: true
                        radius: 10

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 13
                            color: closeMouse.containsMouse ? Tokens.text : Tokens.subtext1
                        }

                        MouseArea {
                            id: closeMouse
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: drawer.hide()
                        }
                    }
                }

                // Grouped Notification History List
                ClippingRectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: "transparent"
                    radius: 10

                    Flickable {
                        anchors.fill: parent
                        contentWidth: width
                        contentHeight: notificationList.contentHeight
                        clip: true

                        ListView {
                            id: notificationList
                            width: parent.width
                            height: contentHeight
                            spacing: 6
                            model: drawer.service ? drawer.service.appNameList : []
                            interactive: false

                            delegate: NotificationGroup {
                                required property int index
                                required property string modelData
                                width: notificationList.width
                                service: drawer.service
                                notificationGroup: drawer.service && drawer.service.groupsByAppName
                                                   ? drawer.service.groupsByAppName[modelData]
                                                   : null
                                popup: false
                                timestampTick: drawer.timestampTick
                            }
                        }
                    }

                    // Empty state
                    Column {
                        anchors.centerIn: parent
                        spacing: 12
                        visible: !drawer.service || drawer.service.appNameList.length === 0

                        MonoIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            name: "bell"
                            size: 48
                            color: Tokens.text
                            opacity: 0.22
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "No notifications"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.subtext0
                            opacity: 0.65
                        }
                    }
                }
            }
        }
    }
}
