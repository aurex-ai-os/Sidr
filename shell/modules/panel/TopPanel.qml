import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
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
    signal askAiRequested()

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

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : []
    }

    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: audioSink !== null && audioSink.ready && audioSink.audio !== null
    readonly property bool audioMuted: audioReady ? audioSink.audio.muted : false
    readonly property int audioPercent: audioReady ? Math.round((audioSink.audio.volume || 0) * 100) : 0

    property string networkLabel: "Checking..."
    property string networkIcon: "󰖪"
    property bool networkOnline: false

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
                            activeLabel = connName !== "" ? connName : "Ethernet";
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

    function isWorkspaceOccupied(wsId) {
        const list = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === wsId) return true;
        }
        return false;
    }

    // Three floating glassmorphic islands inside transparent PanelWindow
    RowLayout {
        anchors.fill: parent
        spacing: Tokens.spaceSm

        // LEFT ISLAND: Launcher + Workspaces + Active Window
        StyledRect {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.fillHeight: true
            variant: "bar"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Tokens.spaceXs
                anchors.rightMargin: Tokens.spaceMd
                spacing: Tokens.spaceSm

                StyledRect {
                    variant: "pill"
                    hovered: launcherMouse.containsMouse
                    implicitHeight: 28
                    implicitWidth: launcherBtnLabel.implicitWidth + Tokens.spaceMd

                    Text {
                        id: launcherBtnLabel
                        anchors.centerIn: parent
                        text: "󰣇  Apps"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.Bold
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

                StyledRect {
                    variant: "pill"
                    implicitHeight: 28
                    implicitWidth: wsRow.implicitWidth + Tokens.spaceSm

                    Row {
                        id: wsRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXxs

                        Repeater {
                            model: (panel.configStore && panel.configStore.workspaceCount)
                                   ? panel.configStore.workspaceCount
                                   : 10

                            delegate: Rectangle {
                                id: wsBtn
                                required property int index
                                readonly property int wsId: index + 1
                                readonly property bool isActive: Hyprland.focusedWorkspace !== null
                                                                 && Hyprland.focusedWorkspace.id === wsId
                                readonly property bool isOccupied: panel.isWorkspaceOccupied(wsId)

                                implicitWidth: wsBtn.isActive ? 32 : 24
                                implicitHeight: 22
                                radius: Tokens.radiusSm
                                color: wsBtn.isActive
                                       ? Tokens.accentMauve
                                       : (wsMouse.containsMouse ? Tokens.pillHover : "transparent")
                                border.width: (!wsBtn.isActive && wsBtn.isOccupied) ? 1 : 0
                                border.color: Tokens.surface2

                                Behavior on implicitWidth {
                                    NumberAnimation { duration: Tokens.animFast }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: wsBtn.isActive ? -1 : 0
                                    text: wsBtn.wsId
                                    font.family: Tokens.fontMono
                                    font.pixelSize: Tokens.fontSizeSm
                                    font.weight: wsBtn.isActive ? Font.Bold : (wsBtn.isOccupied ? Font.DemiBold : Font.Normal)
                                    color: wsBtn.isActive
                                           ? Tokens.accentText
                                           : (wsBtn.isOccupied ? Tokens.text : Tokens.overlay0)
                                }

                                // Non-color state cue: underline bar (active) or dot (occupied)
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 2
                                    width: wsBtn.isActive ? 14 : 4
                                    height: wsBtn.isActive ? 2 : 3
                                    radius: 1
                                    visible: wsBtn.isActive || wsBtn.isOccupied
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
                }

                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    text: (Hyprland.activeToplevel && Hyprland.activeToplevel.title !== "")
                          ? Hyprland.activeToplevel.title
                          : "Desktop"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeMd
                    font.weight: Font.Medium
                    color: Tokens.subtext1
                }
            }
        }

        // CENTER ISLAND: Dynamic Notch
        StyledRect {
            Layout.fillHeight: true
            implicitWidth: dynamicNotch.implicitWidth + Tokens.spaceSm
            variant: "bar"

            DynamicNotch {
                id: dynamicNotch
                anchors.centerIn: parent
                clockFormat: (panel.configStore && panel.configStore.clockFormat)
                             ? panel.configStore.clockFormat
                             : "ddd dd MMM  HH:mm"
                onAskAiRequested: panel.askAiRequested()
            }
        }

        // RIGHT ISLAND: Audio, Network, Notifications, QuickSettings, AI Pill
        StyledRect {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.fillHeight: true
            variant: "bar"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Tokens.spaceSm
                anchors.rightMargin: Tokens.spaceXs
                spacing: Tokens.spaceXs

                Item { Layout.fillWidth: true }

                // PipeWire Volume / Mute
                StyledRect {
                    variant: "pill"
                    hovered: audioMouse.containsMouse
                    implicitHeight: 28
                    implicitWidth: audioLabel.implicitWidth + Tokens.spaceMd

                    Text {
                        id: audioLabel
                        anchors.centerIn: parent
                        readonly property string icon: {
                            if (panel.audioMuted) return "󰖁";
                            if (panel.audioPercent >= 60) return "󰕾";
                            if (panel.audioPercent >= 25) return "󰖀";
                            return "󰕿";
                        }
                        text: panel.audioReady
                              ? (panel.audioMuted
                                 ? (icon + "  Muted")
                                 : (icon + "  " + panel.audioPercent + "%"))
                              : "󰕿  --"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: panel.audioMuted ? Tokens.subtext0 : Tokens.accentBlue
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
                    }
                }

                // NetworkManager Status (clicking opens QuickSettings)
                StyledRect {
                    variant: "pill"
                    hovered: netMouse.containsMouse
                    implicitHeight: 28
                    implicitWidth: netLabel.implicitWidth + Tokens.spaceMd

                    Text {
                        id: netLabel
                        anchors.centerIn: parent
                        text: panel.networkIcon + "  " + panel.networkLabel
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: panel.networkOnline ? Tokens.green : Tokens.red
                    }

                    MouseArea {
                        id: netMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.quickSettingsRequested()
                    }
                }

                // Notification Bell & Unread Badge
                StyledRect {
                    id: notifPill
                    readonly property bool dnd: panel.notificationService ? panel.notificationService.dndEnabled : false
                    readonly property int unread: panel.notificationService ? panel.notificationService.unreadCount : 0

                    variant: "pill"
                    hovered: notifMouse.containsMouse
                    border.color: notifPill.unread > 0 ? Tokens.yellow : Tokens.rimSubtle
                    implicitHeight: 28
                    implicitWidth: notifRow.implicitWidth + Tokens.spaceMd

                    Row {
                        id: notifRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: {
                                if (notifPill.dnd) return "󰂛";
                                return notifPill.unread > 0 ? "󰂚" : "󰂜";
                            }
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeMd
                            color: notifPill.dnd
                                   ? Tokens.subtext0
                                   : (notifPill.unread > 0 ? Tokens.yellow : Tokens.text)
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: notifPill.dnd || notifPill.unread > 0
                            text: notifPill.dnd ? "DND" : String(notifPill.unread)
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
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

                // Quick Settings Toggle Pill
                StyledRect {
                    variant: "pill"
                    hovered: qsMouse.containsMouse
                    implicitHeight: 28
                    implicitWidth: qsLabel.implicitWidth + Tokens.spaceMd

                    Text {
                        id: qsLabel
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

                // AI Status Placeholder Pill (Phase 5)
                StyledRect {
                    visible: panel.configStore ? panel.configStore.showAiPlaceholder : true
                    variant: "pill"
                    hovered: aiMouse.containsMouse
                    implicitHeight: 28
                    implicitWidth: aiLabel.implicitWidth + Tokens.spaceMd

                    Text {
                        id: aiLabel
                        anchors.centerIn: parent
                        readonly property bool aiOn: panel.configStore ? panel.configStore.aiEnabled : false
                        text: aiLabel.aiOn ? "󰚩  AI: Ready" : "󰚩  AI: Off (Phase 5)"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: aiLabel.aiOn ? Tokens.green : Tokens.accentMauve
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
