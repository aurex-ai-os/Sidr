import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import "../../themes"
import "../../components"

PanelWindow {
    id: panel

    property var configStore: null
    property var notificationService: null
    signal launcherRequested()
    signal notificationsRequested()
    signal quickSettingsRequested()
    signal wifiRequested()
    signal askAiRequested()

    readonly property bool isLiquid: panel.configStore && panel.configStore.barStyle === "liquid"

    anchors {
        top: true
        left: true
        right: true
    }

    margins {
        top: Tokens.panelMarginTop
        left: Tokens.panelMarginSide
        right: Tokens.panelMarginSide
    }

    implicitHeight: (panel.configStore && panel.configStore.panelHeight)
                    ? panel.configStore.panelHeight
                    : Tokens.panelHeight
    color: "transparent"
    WlrLayershell.namespace: "ai-native-shell-panel"

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : []
    }

    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: audioSink !== null && audioSink.ready && audioSink.audio !== null
    readonly property bool audioMuted: audioReady ? audioSink.audio.muted : false
    readonly property int audioPercent: audioReady ? Math.round((audioSink.audio.volume || 0) * 100) : 0

    property string networkLabel: "..."
    property string networkIcon: "󰖪"
    property bool networkOnline: false

    // Compact workspace list: active + occupied workspaces (never 10 dead empty boxes)
    readonly property var visibleWorkspaces: {
        const maxWs = (panel.configStore && panel.configStore.workspaceCount)
                      ? panel.configStore.workspaceCount
                      : 10;
        const activeId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const list = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        const seen = {};
        const result = [];

        seen[activeId] = true;
        for (let i = 0; i < list.length; i++) {
            const ws = list[i];
            if (ws && ws.id >= 1 && ws.id <= maxWs) {
                seen[ws.id] = true;
            }
        }
        for (let id = 1; id <= maxWs; id++) {
            if (seen[id]) result.push(id);
        }
        return result.length > 0 ? result : [1];
    }

    function isWorkspaceOccupied(wsId) {
        const list = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === wsId) return true;
        }
        return false;
    }

    Process {
        id: nmProcess
        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "device", "status"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                let activeLabel = "Offline";
                let activeIcon = "󰖪";
                let online = false;

                for (let i = 0; i < lines.length; i++) {
                    const parts = lines[i].split(":");
                    if (parts.length < 3) continue;
                    const devType = parts[0];
                    const devState = parts[1];
                    const connName = parts.slice(2).join(":");

                    if (devState === "connected") {
                        online = true;
                        if (devType === "ethernet") {
                            activeIcon = "󰈀";
                            activeLabel = connName !== "" ? connName : "Eth";
                            break;
                        } else if (devType === "wifi") {
                            activeIcon = "󰖩";
                            activeLabel = connName !== "" ? connName : "Wi-Fi";
                        }
                    }
                }

                panel.networkOnline = online;
                panel.networkIcon = activeIcon;
                panel.networkLabel = activeLabel;
            }
        }
    }

    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!nmProcess.running) {
                nmProcess.running = true;
            }
        }
    }

    // Optional full-width Liquid Bar backdrop when barStyle === "liquid"
    StyledRect {
        anchors.fill: parent
        visible: panel.isLiquid
        variant: "bar"
    }

    // Ambxst-style tight floating pills (center locked strictly to horizontal center)
    Item {
        id: barContent
        anchors.fill: parent
        anchors.leftMargin: panel.isLiquid ? Tokens.spaceXs : 0
        anchors.rightMargin: panel.isLiquid ? Tokens.spaceXs : 0

        // LEFT CAPSULE: Garuda Icon + Active/Occupied Workspaces + Active App Title
        StyledRect {
            id: leftPill
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: leftRow.implicitWidth + Tokens.spaceMd * 2
            implicitHeight: 32
            radius: 16
            variant: panel.isLiquid ? "pill" : "bar"
            shadowEnabled: !panel.isLiquid
            color: panel.isLiquid ? "transparent" : Tokens.glassBase
            border.width: panel.isLiquid ? 0 : 1

            RowLayout {
                id: leftRow
                anchors.centerIn: parent
                spacing: Tokens.spaceXs

                // Garuda Launcher Glyph
                Rectangle {
                    id: launcherPill
                    implicitHeight: 24
                    implicitWidth: 28
                    radius: 12
                    color: launcherMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰣇"
                        font.family: Tokens.fontMono
                        font.pixelSize: 15
                        color: Tokens.accentMauve
                    }

                    MouseArea {
                        id: launcherMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.launcherRequested()
                    }
                }

                // Active + Occupied Workspaces (cleanly embedded without nested box)
                Row {
                    id: wsPill
                    spacing: 2

                    Repeater {
                        model: panel.visibleWorkspaces

                        delegate: Rectangle {
                            id: wsBtn
                            required property int modelData
                            readonly property int wsId: wsBtn.modelData
                            readonly property bool isActive: Hyprland.focusedWorkspace !== null
                                                             && Hyprland.focusedWorkspace.id === wsId
                            readonly property bool isOccupied: panel.isWorkspaceOccupied(wsId)

                            implicitWidth: wsBtn.isActive ? 28 : 22
                            implicitHeight: 24
                            radius: 12
                            color: wsBtn.isActive
                                   ? Tokens.accentMauve
                                   : (wsMouse.containsMouse ? Tokens.pillHover : "transparent")

                            Behavior on implicitWidth {
                                NumberAnimation { duration: Tokens.animFast }
                            }

                            Behavior on color {
                                ColorAnimation { duration: Tokens.animFast }
                            }

                            Text {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: wsBtn.isActive ? -1 : 0
                                text: wsBtn.wsId
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: wsBtn.isActive ? Font.Bold : Font.DemiBold
                                color: wsBtn.isActive ? Tokens.accentText : (wsBtn.isOccupied ? Tokens.text : Tokens.subtext0)
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                width: wsBtn.isActive ? 12 : 4
                                height: 2
                                radius: 1
                                color: wsBtn.isActive ? Tokens.accentText : Tokens.subtext0
                            }

                            MouseArea {
                                id: wsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (Hyprland.usingLua) {
                                        Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsBtn.wsId + " })");
                                    } else {
                                        Hyprland.dispatch("workspace " + wsBtn.wsId);
                                    }
                                }
                            }
                        }
                    }
                }

                // Subtle divider before active window title
                Rectangle {
                    visible: appBadge.visible
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 14
                    Layout.leftMargin: 2
                    Layout.rightMargin: 2
                    color: Tokens.rimHighlight
                }

                // Active App Title (clean text on glass, auto-clamped before centered notch)
                Item {
                    id: appBadge
                    readonly property real availableSpace: (barContent.width / 2)
                                                           - (centerPill.width / 2)
                                                           - Tokens.spaceMd * 3
                                                           - launcherPill.width
                                                           - wsPill.width
                    readonly property real maxBadgeWidth: Math.max(0, Math.min(320, appBadge.availableSpace))
                    visible: Hyprland.activeToplevel !== null
                             && Hyprland.activeToplevel.title !== ""
                             && appBadge.maxBadgeWidth >= 48
                    implicitHeight: 24
                    implicitWidth: Math.min(appBadge.maxBadgeWidth, appBadgeText.implicitWidth + Tokens.spaceSm)

                    Text {
                        id: appBadgeText
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceXs
                        anchors.rightMargin: Tokens.spaceXs
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        text: (Hyprland.activeToplevel && Hyprland.activeToplevel.title !== "")
                              ? Hyprland.activeToplevel.title
                              : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.Medium
                        color: Tokens.text
                    }
                }
            }
        }

        // CENTER CAPSULE: Dynamic Notch (locked to horizontal center)
        StyledRect {
            id: centerPill
            anchors.centerIn: parent
            z: 2
            implicitHeight: 32
            implicitWidth: dynamicNotch.implicitWidth + Tokens.spaceSm
            radius: 16
            variant: panel.isLiquid ? "pill" : "bar"
            shadowEnabled: !panel.isLiquid
            color: panel.isLiquid ? "transparent" : Tokens.glassBase
            border.width: panel.isLiquid ? 0 : 1

            DynamicNotch {
                id: dynamicNotch
                anchors.centerIn: parent
                clockFormat: (panel.configStore && panel.configStore.clockFormat)
                             ? panel.configStore.clockFormat
                             : "HH:mm"
                onAskAiRequested: panel.askAiRequested()
            }
        }

        // RIGHT CAPSULE: Volume, Wi-Fi, Notifications, Settings, AI (borderless unified segments)
        StyledRect {
            id: rightPill
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: rightRow.implicitWidth + Tokens.spaceMd * 2
            implicitHeight: 32
            radius: 16
            variant: panel.isLiquid ? "pill" : "bar"
            shadowEnabled: !panel.isLiquid
            color: panel.isLiquid ? "transparent" : Tokens.glassBase
            border.width: panel.isLiquid ? 0 : 1

            RowLayout {
                id: rightRow
                anchors.centerIn: parent
                spacing: 2

                // Volume Segment
                Rectangle {
                    implicitHeight: 24
                    implicitWidth: audioRow.implicitWidth + Tokens.spaceSm * 2
                    radius: 12
                    color: audioMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: audioRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: {
                                if (panel.audioMuted) return "󰖁";
                                if (panel.audioPercent >= 60) return "󰕾";
                                if (panel.audioPercent >= 25) return "󰖀";
                                return "󰕿";
                            }
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: panel.audioMuted ? Tokens.subtext0 : Tokens.accentBlue
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: panel.audioReady
                                  ? (panel.audioMuted ? "Muted" : (panel.audioPercent + "%"))
                                  : "--"
                            font.family: panel.audioMuted ? Tokens.fontSans : Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: panel.audioMuted ? Tokens.subtext0 : Tokens.text
                        }
                    }

                    MouseArea {
                        id: audioMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.RightButton) {
                                panel.quickSettingsRequested();
                            } else if (panel.audioReady) {
                                panel.audioSink.audio.muted = !panel.audioSink.audio.muted;
                            }
                        }
                        onWheel: function(wheel) {
                            if (!panel.audioReady) return;
                            const step = wheel.angleDelta.y > 0 ? 0.05 : (wheel.angleDelta.y < 0 ? -0.05 : 0);
                            if (step === 0) return;
                            const cur = panel.audioSink.audio.volume || 0;
                            panel.audioSink.audio.volume = Math.max(0.0, Math.min(1.0, cur + step));
                            wheel.accepted = true;
                        }
                    }
                }

                // Wi-Fi Segment (opens QuickSettings directly on Wi-Fi drawer)
                Rectangle {
                    implicitHeight: 24
                    implicitWidth: netRow.implicitWidth + Tokens.spaceSm * 2
                    radius: 12
                    color: netMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: netRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: panel.networkIcon
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: panel.networkOnline ? Tokens.green : Tokens.red
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: panel.networkLabel
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: panel.networkOnline ? Tokens.text : Tokens.red
                        }
                    }

                    MouseArea {
                        id: netMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.wifiRequested()
                    }
                }

                // Notification Bell & Unread Indicator
                Rectangle {
                    id: notifPill
                    readonly property bool dnd: panel.notificationService ? panel.notificationService.dndEnabled : false
                    readonly property int unread: panel.notificationService ? panel.notificationService.unreadCount : 0

                    implicitHeight: 24
                    implicitWidth: notifRow.implicitWidth + Tokens.spaceSm * 2
                    radius: 12
                    color: notifMouse.containsMouse
                           ? Tokens.pillHover
                           : (notifPill.unread > 0 ? "#24f9e2af" : "transparent")

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: notifRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: notifPill.dnd ? "󰂛" : (notifPill.unread > 0 ? "󰂚" : "󰂜")
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: notifPill.dnd
                                   ? Tokens.subtext0
                                   : (notifPill.unread > 0 ? Tokens.yellow : Tokens.text)
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: notifPill.dnd || notifPill.unread > 0
                            text: notifPill.dnd ? "DND" : String(notifPill.unread)
                            font.family: notifPill.dnd ? Tokens.fontSans : Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: notifPill.dnd ? Tokens.subtext0 : Tokens.yellow
                        }
                    }

                    MouseArea {
                        id: notifMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.RightButton) {
                                if (panel.notificationService) {
                                    panel.notificationService.toggleDnd();
                                }
                            } else {
                                panel.notificationsRequested();
                            }
                        }
                    }
                }

                // Settings Gear Icon
                Rectangle {
                    implicitHeight: 24
                    implicitWidth: 26
                    radius: 12
                    color: qsMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰒓"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeMd
                        color: Tokens.accentLavender
                    }

                    MouseArea {
                        id: qsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.quickSettingsRequested()
                    }
                }

                // Compact AI Status Segment
                Rectangle {
                    visible: panel.configStore ? panel.configStore.showAiPlaceholder : true
                    implicitHeight: 24
                    implicitWidth: aiRow.implicitWidth + Tokens.spaceSm * 2
                    radius: 12
                    color: aiMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: aiRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰚩"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: (panel.configStore && panel.configStore.aiEnabled) ? Tokens.green : Tokens.accentMauve
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            readonly property bool aiOn: panel.configStore ? panel.configStore.aiEnabled : false
                            text: aiOn ? "AI" : "AI: Off"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: aiOn ? Tokens.green : Tokens.accentLavender
                        }
                    }

                    MouseArea {
                        id: aiMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.askAiRequested()
                    }
                }
            }
        }
    }
}
