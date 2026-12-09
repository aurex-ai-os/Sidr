pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../../components"

PanelWindow {
    id: win

    property var configStore: null
    property var powerService: null
    property var brightnessService: null
    property var bluetoothService: null
    property bool open: false
    property bool _shown: false

    readonly property bool isBottomBar: win.configStore && win.configStore.barPosition === "bottom"
    readonly property int panelHeight: (win.configStore && win.configStore.panelHeight) ? win.configStore.panelHeight : Tokens.panelHeight

    readonly property bool hasBattery: !!(win.powerService && win.powerService.hasBattery)
    readonly property int batteryPct: win.powerService ? win.powerService.batteryPercent : 100
    readonly property bool charging: !!(win.powerService && win.powerService.charging)
    readonly property string activeProfile: win.powerService ? win.powerService.powerProfile : "balanced"
    readonly property var availableProfiles: win.powerService ? win.powerService.availableProfiles : ["power-saver", "balanced"]

    readonly property var extraBatteries: {
        const out = [];
        const upowerList = win.powerService ? (win.powerService.peripheralBatteries || []) : [];
        for (let i = 0; i < upowerList.length; i++) {
            out.push({
                name: upowerList[i].name,
                percentage: upowerList[i].percentage,
                charging: !!upowerList[i].charging
            });
        }
        const btList = win.bluetoothService ? (win.bluetoothService.withBattery || []) : [];
        for (let j = 0; j < btList.length; j++) {
            out.push({
                name: btList[j].name || "Bluetooth Device",
                percentage: btList[j].battery,
                charging: false
            });
        }
        return out;
    }

    function profileColor(profileId) {
        if (profileId === "power-saver") return Tokens.green;
        if (profileId === "performance") return Tokens.red;
        return Tokens.accentBlue;
    }

    function profileTitle(profileId) {
        if (profileId === "power-saver") return "Power Saver";
        if (profileId === "performance") return "Performance";
        return "Balanced";
    }

    function profileDesc(profileId) {
        if (profileId === "power-saver") return "Extend battery & keep system cool";
        if (profileId === "performance") return "Max CPU boost & responsiveness";
        return "Adaptive speed & efficiency";
    }

    function profileIcon(profileId) {
        if (profileId === "power-saver") return "power-saver";
        if (profileId === "performance") return "power-performance";
        return "power-balanced";
    }

    function show() {
        closeTimer.stop();
        win.open = true;
        win._shown = true;
        if (win.powerService) win.powerService.refresh();
        if (win.brightnessService) win.brightnessService.refresh();
        Qt.callLater(function() { rootItem.forceActiveFocus(); });
    }

    function hide() {
        win._shown = false;
        if (Tokens.reducedMotion) {
            win.open = false;
        } else {
            closeTimer.restart();
        }
    }

    function toggle() {
        if (win.open && win._shown) win.hide();
        else win.show();
    }

    Timer {
        id: closeTimer
        interval: Tokens.animFast
        repeat: false
        onTriggered: {
            if (!win._shown) win.open = false;
        }
    }

    visible: win.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-power"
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
            width: Math.min(344, parent.width - Tokens.spaceLg * 2)
            implicitHeight: mainCol.implicitHeight + Tokens.spaceLg * 2
            variant: "popup"
            radius: 18
            anchors {
                top: win.isBottomBar ? undefined : parent.top
                bottom: win.isBottomBar ? parent.bottom : undefined
                right: parent.right
                topMargin: win.isBottomBar ? 0 : (Tokens.panelMarginTop + win.panelHeight + 8)
                bottomMargin: win.isBottomBar ? (Tokens.panelMarginTop + win.panelHeight + 8) : 0
                rightMargin: Tokens.panelMarginSide + 6
            }
            opacity: win._shown ? 1.0 : 0.0
            scale: win._shown ? 1.0 : 0.95
            transformOrigin: win.isBottomBar ? Item.BottomRight : Item.TopRight

            transform: Translate {
                y: win._shown ? 0 : (win.isBottomBar ? 10 : -10)
                Behavior on y {
                    enabled: !Tokens.reducedMotion
                    NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                }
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
                id: mainCol
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    margins: Tokens.spaceLg
                }
                spacing: Tokens.spaceMd

                // 1. Header & Battery / AC Status Card
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: batHeaderCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"
                    radius: 14

                    ColumnLayout {
                        id: batHeaderCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSm

                            // Animated Battery / AC Badge
                            Rectangle {
                                implicitWidth: 38
                                implicitHeight: 38
                                radius: 12
                                color: {
                                    const c = win.hasBattery
                                              ? (win.charging ? Tokens.green : (win.batteryPct <= 20 ? Tokens.red : Tokens.accentBlue))
                                              : Tokens.accent;
                                    return Qt.rgba(c.r, c.g, c.b, 0.16);
                                }
                                border.width: 1
                                border.color: {
                                    const c = win.hasBattery
                                              ? (win.charging ? Tokens.green : (win.batteryPct <= 20 ? Tokens.red : Tokens.accentBlue))
                                              : Tokens.accent;
                                    return Qt.rgba(c.r, c.g, c.b, 0.36);
                                }

                                MonoIcon {
                                    anchors.centerIn: parent
                                    visible: !win.hasBattery
                                    name: "battery-plug"
                                    size: 18
                                    color: Tokens.accent
                                }

                                // Animated mini battery glyph when system has a battery
                                Row {
                                    visible: win.hasBattery
                                    anchors.centerIn: parent
                                    spacing: 1.5

                                    Rectangle {
                                        width: 22
                                        height: 12
                                        radius: 3.5
                                        color: "transparent"
                                        border.width: 1.5
                                        border.color: win.charging
                                                      ? Tokens.green
                                                      : (win.batteryPct <= 20 ? Tokens.red : Tokens.text)

                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            anchors.margins: 2.5
                                            width: Math.max(2, Math.round((parent.width - 5) * (win.batteryPct / 100.0)))
                                            radius: 1.5
                                            color: win.charging
                                                   ? Tokens.green
                                                   : (win.batteryPct <= 20 ? Tokens.red : (win.batteryPct <= 45 ? Tokens.yellow : Tokens.green))

                                            Behavior on width {
                                                enabled: !Tokens.reducedMotion
                                                NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                                            }
                                            Behavior on color {
                                                enabled: !Tokens.reducedMotion
                                                ColorAnimation { duration: Tokens.animFast }
                                            }
                                        }
                                    }

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 2
                                        height: 5
                                        radius: 1
                                        color: win.charging
                                               ? Tokens.green
                                               : (win.batteryPct <= 20 ? Tokens.red : Tokens.text)
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: win.hasBattery ? (win.batteryPct + "%") : "Power & Energy"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeLg
                                        font.weight: Font.Bold
                                        font.features: ({ "tnum": 1 })
                                        color: Tokens.text
                                    }

                                    Rectangle {
                                        implicitHeight: 18
                                        implicitWidth: statusBadgeTxt.implicitWidth + 10
                                        radius: 9
                                        color: {
                                            const c = win.profileColor(win.activeProfile);
                                            return Qt.rgba(c.r, c.g, c.b, 0.16);
                                        }

                                        Text {
                                            id: statusBadgeTxt
                                            anchors.centerIn: parent
                                            text: win.powerService ? win.powerService.batteryStatusText : "AC Mains"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            font.weight: Font.Bold
                                            color: win.charging
                                                   ? Tokens.green
                                                   : (win.hasBattery && win.batteryPct <= 20 ? Tokens.red : win.profileColor(win.activeProfile))
                                        }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: {
                                        const base = win.powerService ? win.powerService.timeRemainingText : "Desktop AC Power";
                                        const rate = win.powerService ? win.powerService.powerRateText : "";
                                        const health = (win.powerService && win.powerService.healthPercent >= 0)
                                                       ? ("Health " + win.powerService.healthPercent + "%")
                                                       : "";
                                        return [base, rate, health].filter(Boolean).join(" · ");
                                    }
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.features: ({ "tnum": 1 })
                                    color: Tokens.subtext1
                                }
                            }
                        }

                        // Animated full-width energy bar when battery is present
                        Rectangle {
                            visible: win.hasBattery
                            Layout.fillWidth: true
                            implicitHeight: 6
                            radius: 3
                            color: Tokens.surface0

                            Rectangle {
                                height: parent.height
                                width: Math.max(4, (win.batteryPct / 100.0) * parent.width)
                                radius: 3
                                color: win.charging
                                       ? Tokens.green
                                       : (win.batteryPct <= 20 ? Tokens.red : (win.batteryPct <= 45 ? Tokens.yellow : Tokens.green))

                                Behavior on width {
                                    enabled: !Tokens.reducedMotion
                                    NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                                }
                                Behavior on color {
                                    enabled: !Tokens.reducedMotion
                                    ColorAnimation { duration: Tokens.animFast }
                                }
                            }
                        }
                    }
                }

                // 2. Power Mode Selector Cards
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "POWER MODE"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Tokens.subtext0
                    }

                    Repeater {
                        model: win.availableProfiles

                        delegate: Rectangle {
                            id: modeCard
                            required property string modelData
                            readonly property bool selected: win.activeProfile === modeCard.modelData
                            readonly property color modeTone: win.profileColor(modeCard.modelData)

                            Layout.fillWidth: true
                            implicitHeight: 46
                            radius: 13
                            color: modeCard.selected
                                   ? Qt.rgba(modeCard.modeTone.r, modeCard.modeTone.g, modeCard.modeTone.b, 0.16)
                                   : (modeMouse.containsMouse ? Tokens.hover : Tokens.glassRecessed)
                            border.width: 1
                            border.color: modeCard.selected
                                          ? Qt.rgba(modeCard.modeTone.r, modeCard.modeTone.g, modeCard.modeTone.b, 0.65)
                                          : Tokens.rimSubtle
                            scale: modeMouse.pressed ? 0.97 : (modeMouse.containsMouse ? 1.01 : 1.0)

                            Behavior on color {
                                enabled: !Tokens.reducedMotion
                                ColorAnimation { duration: Tokens.animFast }
                            }
                            Behavior on border.color {
                                enabled: !Tokens.reducedMotion
                                ColorAnimation { duration: Tokens.animFast }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                Rectangle {
                                    implicitWidth: 28
                                    implicitHeight: 28
                                    radius: 9
                                    color: modeCard.selected
                                           ? modeCard.modeTone
                                           : Qt.rgba(modeCard.modeTone.r, modeCard.modeTone.g, modeCard.modeTone.b, 0.14)

                                    Behavior on color {
                                        enabled: !Tokens.reducedMotion
                                        ColorAnimation { duration: Tokens.animFast }
                                    }

                                    MonoIcon {
                                        anchors.centerIn: parent
                                        name: win.profileIcon(modeCard.modelData)
                                        size: 14
                                        color: modeCard.selected ? Tokens.crust : modeCard.modeTone
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        text: win.profileTitle(modeCard.modelData)
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: modeCard.selected ? Font.Bold : Font.DemiBold
                                        color: Tokens.text
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: win.profileDesc(modeCard.modelData)
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        color: Tokens.subtext0
                                    }
                                }

                                Item {
                                    Layout.preferredWidth: 10
                                    Layout.preferredHeight: 10

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: modeCard.selected ? 8 : 6
                                        height: modeCard.selected ? 8 : 6
                                        radius: 4
                                        color: modeCard.selected ? modeCard.modeTone : "transparent"
                                        border.width: modeCard.selected ? 0 : 1
                                        border.color: Tokens.overlay0

                                        Behavior on width {
                                            enabled: !Tokens.reducedMotion
                                            NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutBack }
                                        }
                                        Behavior on height {
                                            enabled: !Tokens.reducedMotion
                                            NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutBack }
                                        }
                                        Behavior on color {
                                            enabled: !Tokens.reducedMotion
                                            ColorAnimation { duration: Tokens.animFast }
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: modeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (win.powerService) {
                                        win.powerService.setPowerProfile(modeCard.modelData);
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Connected Device Batteries (when any UPower/Bluetooth devices report battery)
                ColumnLayout {
                    visible: win.extraBatteries.length > 0
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "DEVICE BATTERIES"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Tokens.subtext0
                    }

                    Repeater {
                        model: win.extraBatteries

                        delegate: StyledRect {
                            id: devBatRow
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 34
                            variant: "internal"
                            radius: 10

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: devBatRow.modelData.name
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.Medium
                                    color: Tokens.text
                                }

                                Rectangle {
                                    Layout.preferredWidth: 58
                                    implicitHeight: 5
                                    radius: 2.5
                                    color: Tokens.surface0

                                    Rectangle {
                                        height: parent.height
                                        width: Math.max(3, (devBatRow.modelData.percentage / 100.0) * parent.width)
                                        radius: 2.5
                                        color: devBatRow.modelData.percentage <= 20 ? Tokens.red : Tokens.green

                                        Behavior on width {
                                            enabled: !Tokens.reducedMotion
                                            NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                                        }
                                    }
                                }

                                Text {
                                    text: (devBatRow.modelData.charging ? "⚡ " : "") + devBatRow.modelData.percentage + "%"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.features: ({ "tnum": 1 })
                                    color: devBatRow.modelData.percentage <= 20 ? Tokens.red : Tokens.subtext1
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
