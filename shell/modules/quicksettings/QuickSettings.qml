pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pipewire
import "../../themes"
import "../../components"

PanelWindow {
    id: qs

    property var notificationService: null
    property bool open: false

    function show() {
        qs.open = true;
        if (!nmPoll.running) nmPoll.running = true;
        Qt.callLater(function() {
            qsRoot.forceActiveFocus();
        });
    }

    function hide() {
        qs.open = false;
    }

    function toggle() {
        if (qs.open) qs.hide(); else qs.show();
    }

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : []
    }

    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: audioSink !== null && audioSink.ready && audioSink.audio !== null
    readonly property real audioVol: audioReady ? Math.max(0, Math.min(1, audioSink.audio.volume || 0)) : 0
    readonly property bool audioMuted: audioReady ? audioSink.audio.muted : false
    readonly property int audioPercent: Math.round(audioVol * 100)

    property string netStatusText: "Checking..."
    property bool netOnline: false

    Process {
        id: nmPoll
        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "device", "status"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                let status = "Disconnected";
                let online = false;
                for (let i = 0; i < lines.length; i++) {
                    const parts = lines[i].split(":");
                    if (parts.length < 3) continue;
                    if (parts[1] === "connected") {
                        online = true;
                        const label = parts.slice(2).join(":") || parts[0];
                        status = parts[0] + " · " + label;
                        break;
                    }
                }
                qs.netOnline = online;
                qs.netStatusText = status;
            }
        }
    }

    visible: qs.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-quicksettings"
    WlrLayershell.keyboardFocus: qs.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: qsRoot
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            qs.hide();
        }

        MouseArea {
            anchors.fill: parent
            onClicked: qs.hide()
        }

        StyledRect {
            width: Math.min(350, parent.width - Tokens.spaceLg * 2)
            implicitHeight: qsCol.implicitHeight + Tokens.spaceLg * 2
            variant: "popup"
            anchors {
                top: parent.top
                right: parent.right
                topMargin: Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
                rightMargin: Tokens.panelMarginSide
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                id: qsCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd

                // Header
                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: "󰒓  Quick Settings"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeLg
                        font.weight: Font.Bold
                        color: Tokens.accentMauve
                    }

                    Item { Layout.fillWidth: true }

                    StyledRect {
                        variant: "internal"
                        hovered: closeBtnMouse.containsMouse
                        implicitWidth: 26
                        implicitHeight: 26

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            id: closeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: qs.hide()
                        }
                    }
                }

                // PipeWire Output Volume Slider Card
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: volCardCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"

                    ColumnLayout {
                        id: volCardCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        RowLayout {
                            Layout.fillWidth: true

                            StyledRect {
                                variant: qs.audioMuted ? "pill" : "focus"
                                hovered: muteMouse.containsMouse
                                implicitHeight: 26
                                implicitWidth: muteRow.implicitWidth + Tokens.spaceSm

                                Row {
                                    id: muteRow
                                    anchors.centerIn: parent
                                    spacing: Tokens.spaceXs

                                    Text {
                                        text: qs.audioMuted ? "󰖁" : "󰕾"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: Tokens.fontSizeMd
                                        color: qs.audioMuted ? Tokens.red : Tokens.accentText
                                    }

                                    Text {
                                        text: qs.audioMuted ? "Muted" : "Output"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.Bold
                                        color: qs.audioMuted ? Tokens.red : Tokens.accentText
                                    }
                                }

                                MouseArea {
                                    id: muteMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (qs.audioReady) {
                                            qs.audioSink.audio.muted = !qs.audioSink.audio.muted;
                                        }
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Text {
                                text: qs.audioReady ? (qs.audioPercent + "%") : "--"
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.Bold
                                color: Tokens.text
                            }
                        }

                        // Interactive Volume Track
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 20

                            Rectangle {
                                id: sliderTrack
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: 8
                                radius: Tokens.radiusPill
                                color: Tokens.surface1

                                Rectangle {
                                    height: parent.height
                                    width: qs.audioVol * parent.width
                                    radius: Tokens.radiusPill
                                    color: qs.audioMuted ? Tokens.overlay0 : Tokens.accentMauve
                                }

                                Rectangle {
                                    width: 14
                                    height: 14
                                    radius: 7
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: Math.max(0, Math.min(parent.width - width, qs.audioVol * parent.width - width / 2))
                                    color: Tokens.text
                                    border.width: 2
                                    border.color: Tokens.accentMauve
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                function setFromMouse(mx) {
                                    if (!qs.audioReady || width <= 0) return;
                                    const ratio = Math.max(0, Math.min(1, mx / width));
                                    qs.audioSink.audio.volume = ratio;
                                }
                                onPressed: function(mouse) { setFromMouse(mouse.x); }
                                onPositionChanged: function(mouse) {
                                    if (pressed) setFromMouse(mouse.x);
                                }
                            }
                        }
                    }
                }

                // NetworkManager Status Card
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 44
                    variant: "internal"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceMd
                        anchors.rightMargin: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        Text {
                            text: qs.netOnline ? "󰈀" : "󰖪"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeMd
                            color: qs.netOnline ? Tokens.green : Tokens.red
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: "Network: " + qs.netStatusText
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.Medium
                            color: Tokens.text
                        }

                        Text {
                            text: qs.netOnline ? "ON" : "OFF"
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: qs.netOnline ? Tokens.green : Tokens.red
                        }
                    }
                }

                // Toggles: DND + Reduced Motion
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    StyledRect {
                        id: dndTile
                        readonly property bool dnd: qs.notificationService ? qs.notificationService.dndEnabled : false
                        Layout.fillWidth: true
                        implicitHeight: 42
                        variant: dndTile.dnd ? "focus" : "internal"
                        active: dndTile.dnd
                        hovered: dndTileMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: dndTile.dnd ? "󰂛  DND: ON" : "󰂜  DND: OFF"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
                            color: dndTile.dnd ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: dndTileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (qs.notificationService) {
                                    qs.notificationService.toggleDnd();
                                }
                            }
                        }
                    }

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 42
                        variant: Tokens.reducedMotion ? "focus" : "internal"
                        active: Tokens.reducedMotion
                        hovered: motionTileMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: Tokens.reducedMotion ? "󰚀  Motion: Low" : "󰚀  Motion: Full"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
                            color: Tokens.reducedMotion ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: motionTileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Tokens.reducedMotion = !Tokens.reducedMotion
                        }
                    }
                }

                // Quick Actions: Lock, Screenshot, Reload
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: "pill"
                        hovered: lockMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: "󰌾  Lock"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }

                        MouseArea {
                            id: lockMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                qs.hide();
                                Quickshell.execDetached(["sh", "-c", "pidof hyprlock || hyprlock"]);
                            }
                        }
                    }

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: "pill"
                        hovered: shotMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: "󰹑  Shot"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }

                        MouseArea {
                            id: shotMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                qs.hide();
                                Quickshell.execDetached([
                                    "bash",
                                    "-c",
                                    (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/screenshot.sh region"
                                ]);
                            }
                        }
                    }

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: "pill"
                        hovered: reloadMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: "󰑓  Reload"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.accentMauve
                        }

                        MouseArea {
                            id: reloadMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                qs.hide();
                                Quickshell.reload(false);
                            }
                        }
                    }
                }
            }
        }
    }
}
