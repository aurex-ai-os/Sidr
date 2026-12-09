pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../../components"

PanelWindow {
    id: win

    required property BluetoothService service
    property bool open: false
    property bool _shown: false

    function show() {
        btCloseTimer.stop();
        win.open = true;
        win._shown = true;
        if (win.service) win.service.refresh();
        Qt.callLater(function() { rootItem.forceActiveFocus(); });
    }

    function hide() {
        win._shown = false;
        if (win.service && win.service.discovering) {
            win.service.setDiscovering(false);
        }
        if (Tokens.reducedMotion) {
            win.open = false;
        } else {
            btCloseTimer.restart();
        }
    }

    function toggle() {
        if (win.open && win._shown) win.hide();
        else win.show();
    }

    Timer {
        id: btCloseTimer
        interval: Tokens.animFast
        repeat: false
        onTriggered: {
            if (!win._shown) win.open = false;
        }
    }

    function deviceGlyph(iconName) {
        const s = String(iconName || "").toLowerCase();
        if (s.includes("headset") || s.includes("headphone")) return "󰋋";
        if (s.includes("audio") || s.includes("speaker")) return "󰓃";
        if (s.includes("keyboard")) return "󰌌";
        if (s.includes("mouse")) return "󰍽";
        if (s.includes("phone")) return "󰄜";
        if (s.includes("gaming") || s.includes("joypad")) return "󰊗";
        return "󰂯";
    }

    visible: win.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-bluetooth"
    WlrLayershell.keyboardFocus: win.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: rootItem
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            win.hide();
        }

        MouseArea {
            anchors.fill: parent
            onClicked: win.hide()
        }

        StyledRect {
            id: card
            width: Math.min(340, parent.width - Tokens.spaceLg * 2)
            implicitHeight: Math.min(480, bodyCol.implicitHeight + Tokens.spaceMd * 2)
            anchors {
                top: parent.top
                right: parent.right
                topMargin: Tokens.panelHeight + Tokens.panelMarginTop + Tokens.spaceSm
                rightMargin: Tokens.panelMarginSide
            }
            variant: "popup"
            radius: 18
            opacity: win._shown ? 1.0 : 0.0
            scale: win._shown ? 1.0 : 0.95
            transformOrigin: Item.TopRight

            transform: Translate {
                y: win._shown ? 0 : -10
                Behavior on y {
                    enabled: !Tokens.reducedMotion
                    NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                }
            }

            Behavior on implicitHeight {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                id: bodyCol
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    margins: Tokens.spaceMd
                }
                spacing: Tokens.spaceSm

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    MonoIcon {
                        name: "bluetooth"
                        size: 16
                        color: win.service.enabled ? Tokens.blue : Tokens.overlay0
                    }

                    Text {
                        text: "Bluetooth"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeLg
                        font.weight: Font.Bold
                        color: Tokens.text
                    }

                    Item { Layout.fillWidth: true }

                    // Scan toggle
                    Rectangle {
                        visible: win.service.adapterAvailable && win.service.enabled
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Tokens.radiusSm
                        color: win.service.discovering
                               ? Tokens.accent
                               : (scanMouse.containsMouse ? Tokens.surface1 : Tokens.surface0)

                        MonoIcon {
                            id: scanIcon
                            anchors.centerIn: parent
                            name: "refresh"
                            size: 14
                            color: win.service.discovering ? Tokens.accentText : Tokens.text

                            RotationAnimator on rotation {
                                running: win.service.discovering && !Tokens.reducedMotion
                                loops: Animation.Infinite
                                from: 0
                                to: 360
                                duration: 900
                            }
                        }

                        MouseArea {
                            id: scanMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.service.toggleScan()
                        }
                    }

                    // External manager
                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Tokens.radiusSm
                        color: mgrMouse.containsMouse ? Tokens.surface1 : Tokens.surface0

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "settings"
                            size: 14
                            color: Tokens.text
                        }

                        MouseArea {
                            id: mgrMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                win.hide();
                                win.service.openExternalManager();
                            }
                        }
                    }

                    // Power toggle switch
                    Rectangle {
                        visible: win.service.adapterAvailable
                        implicitWidth: 42
                        implicitHeight: 22
                        radius: 11
                        color: win.service.enabled ? Tokens.accent : Tokens.surface2

                        Rectangle {
                            width: 16
                            height: 16
                            radius: 8
                            anchors.verticalCenter: parent.verticalCenter
                            x: win.service.enabled ? (parent.width - width - 3) : 3
                            color: Tokens.crust

                            Behavior on x {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: Tokens.animFast }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.service.togglePower()
                        }
                    }
                }

                // No adapter / Off states
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: emptyTxt.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"
                    visible: !win.service.adapterAvailable || !win.service.enabled || win.service.devices.length === 0

                    Text {
                        id: emptyTxt
                        anchors.centerIn: parent
                        width: parent.width - Tokens.spaceMd * 2
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: !win.service.adapterAvailable
                              ? "No Bluetooth adapter detected on this PC."
                              : (!win.service.enabled
                                 ? "Bluetooth is turned off."
                                 : (win.service.discovering ? "Scanning for nearby devices…" : "No paired devices found. Click refresh to scan."))
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        color: Tokens.subtext0
                    }
                }

                // Device list
                Flickable {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(340, devListCol.implicitHeight)
                    visible: win.service.adapterAvailable && win.service.enabled && win.service.devices.length > 0
                    contentWidth: width
                    contentHeight: devListCol.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: devListCol
                        width: parent.width
                        spacing: 4

                        Repeater {
                            model: win.service.devices

                            delegate: Item {
                                id: devRow
                                required property var modelData
                                readonly property bool isConnected: !!devRow.modelData.connected
                                readonly property bool isBusy: win.service.busy && win.service.busyAddress === devRow.modelData.address
                                property bool forgetArmed: false

                                Layout.fillWidth: true
                                implicitHeight: 42

                                HoverHandler {
                                    id: rowHover
                                    onHoveredChanged: {
                                        if (!hovered) devRow.forgetArmed = false;
                                    }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 10
                                    color: devRow.isConnected
                                           ? Tokens.accent
                                           : (rowHover.hovered ? Tokens.pillHover : Tokens.glassRecessed)

                                    Behavior on color {
                                        enabled: !Tokens.reducedMotion
                                        ColorAnimation { duration: Tokens.animFast }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        if (mouse.button === Qt.RightButton) {
                                            if (devRow.modelData.paired) devRow.forgetArmed = !devRow.forgetArmed;
                                            return;
                                        }
                                        if (devRow.isBusy) return;
                                        if (devRow.isConnected) win.service.disconnectDevice(devRow.modelData.address);
                                        else win.service.connectDevice(devRow.modelData.address);
                                    }
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 8

                                    Text {
                                        text: win.deviceGlyph(devRow.modelData.icon)
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 16
                                        color: devRow.isConnected ? Tokens.accentText : Tokens.text
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: devRow.modelData.name
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeSm
                                            font.weight: Font.Bold
                                            color: devRow.isConnected ? Tokens.accentText : Tokens.text
                                        }

                                        Text {
                                            text: devRow.isBusy
                                                  ? "Working…"
                                                  : (devRow.isConnected
                                                     ? "Connected"
                                                     : (devRow.modelData.paired ? "Paired · Click to connect" : "Available · Click to pair"))
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            color: devRow.isConnected ? Tokens.accentText : Tokens.subtext0
                                            opacity: devRow.isConnected ? 0.85 : 1.0
                                        }
                                    }

                                    Rectangle {
                                        visible: devRow.isConnected && devRow.modelData.battery >= 0 && !devRow.forgetArmed
                                        implicitHeight: 20
                                        implicitWidth: btBatTxt.implicitWidth + 10
                                        radius: 10
                                        color: Qt.rgba(0, 0, 0, 0.22)

                                        Text {
                                            id: btBatTxt
                                            anchors.centerIn: parent
                                            text: devRow.modelData.battery + "%"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            font.weight: Font.Bold
                                            color: devRow.modelData.battery <= 20 ? Tokens.red : Tokens.accentText
                                        }
                                    }

                                    Rectangle {
                                        visible: devRow.forgetArmed
                                        implicitHeight: 24
                                        implicitWidth: forgetTxt.implicitWidth + 12
                                        radius: 6
                                        color: Tokens.red

                                        Text {
                                            id: forgetTxt
                                            anchors.centerIn: parent
                                            text: "Forget"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            font.weight: Font.Bold
                                            color: Tokens.crust
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.service.forgetDevice(devRow.modelData.address)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
