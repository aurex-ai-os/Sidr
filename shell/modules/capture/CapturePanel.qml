pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"

PanelWindow {
    id: capture

    property bool open: false
    property string captureType: "screenshot" // "screenshot" | "record"
    property string areaMode: "region"        // "region" | "screen"
    property string destMode: "save"          // "save" | "clipboard"
    property bool isRecording: false
    property int recSeconds: 0

    readonly property string scriptsDir: (Quickshell.env("HOME") || "") + "/.config/hypr/scripts"

    function show() {
        capture.refreshRecordingStatus();
        capture.open = true;
        Qt.callLater(function() {
            captureRoot.forceActiveFocus();
        });
    }

    function hide() {
        capture.open = false;
    }

    function toggle() {
        if (capture.open) capture.hide(); else capture.show();
    }

    function refreshRecordingStatus() {
        if (!recStatusProc.running) recStatusProc.running = true;
    }

    function formatDuration(secs) {
        const m = Math.floor(secs / 60);
        const s = secs % 60;
        return (m < 10 ? "0" + m : "" + m) + ":" + (s < 10 ? "0" + s : "" + s);
    }

    function triggerShutter() {
        if (capture.isRecording) {
            Quickshell.execDetached(["bash", capture.scriptsDir + "/record.sh", "stop"]);
            capture.isRecording = false;
            capture.recSeconds = 0;
            capture.hide();
            return;
        }
        capture.hide();
        launchDelayTimer.restart();
    }

    Process {
        id: recStatusProc
        command: ["bash", capture.scriptsDir + "/record.sh", "status"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const active = text.trim() === "recording";
                if (active && !capture.isRecording) {
                    capture.recSeconds = 0;
                } else if (!active) {
                    capture.recSeconds = 0;
                }
                capture.isRecording = active;
            }
        }
    }

    Timer {
        interval: 1000
        running: capture.isRecording || capture.open
        repeat: true
        onTriggered: {
            if (capture.isRecording) capture.recSeconds++;
            capture.refreshRecordingStatus();
        }
    }

    Timer {
        id: launchDelayTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (capture.captureType === "record") {
                Quickshell.execDetached([
                    "bash",
                    capture.scriptsDir + "/record.sh",
                    capture.areaMode,
                    capture.destMode
                ]);
                capture.isRecording = true;
                capture.recSeconds = 0;
            } else {
                Quickshell.execDetached([
                    "bash",
                    capture.scriptsDir + "/screenshot.sh",
                    capture.areaMode,
                    capture.destMode
                ]);
            }
        }
    }

    visible: capture.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-capture"
    WlrLayershell.keyboardFocus: capture.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: captureRoot
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            capture.hide();
        }

        MouseArea {
            anchors.fill: parent
            onClicked: capture.hide()
        }

        StyledRect {
            id: barCard
            variant: "popup"
            radius: 20
            implicitHeight: 68
            implicitWidth: barRow.implicitWidth + Tokens.spaceLg * 2
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 84
            opacity: capture.open ? 1.0 : 0.0
            scale: capture.open ? 1.0 : 0.96

            Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }
            Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            RowLayout {
                id: barRow
                anchors.centerIn: parent
                spacing: Tokens.spaceMd

                // Capture Type: Screenshot vs Record
                Row {
                    spacing: 4

                    Repeater {
                        model: [
                            { id: "screenshot", label: "Shot", icon: "camera" },
                            { id: "record",     label: "Record", icon: "video" }
                        ]

                        delegate: Rectangle {
                            id: typeBtn
                            required property var modelData
                            readonly property bool selected: capture.captureType === typeBtn.modelData.id
                            implicitHeight: 34
                            implicitWidth: typeRow.implicitWidth + Tokens.spaceMd
                            radius: 12
                            color: typeBtn.selected
                                   ? Tokens.pillHover
                                   : (typeMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                            opacity: capture.isRecording ? 0.5 : 1.0

                            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                            Row {
                                id: typeRow
                                anchors.centerIn: parent
                                spacing: 6

                                MonoIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: typeBtn.modelData.icon
                                    size: 14
                                    color: typeBtn.selected
                                           ? (typeBtn.modelData.id === "record" ? Tokens.red : Tokens.text)
                                           : Tokens.subtext1
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: typeBtn.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: typeBtn.selected ? Font.DemiBold : Font.Medium
                                    color: typeBtn.selected ? Tokens.text : Tokens.subtext1
                                }
                            }

                            MouseArea {
                                id: typeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !capture.isRecording
                                cursorShape: Qt.PointingHandCursor
                                onClicked: capture.captureType = typeBtn.modelData.id
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 24
                    color: Tokens.rimHighlight
                }

                // Area Mode: Region vs Full Screen
                Row {
                    spacing: 4

                    Repeater {
                        model: [
                            { id: "region", label: "Region", icon: "region" },
                            { id: "screen", label: "Full",   icon: "fullscreen" }
                        ]

                        delegate: Rectangle {
                            id: areaBtn
                            required property var modelData
                            readonly property bool selected: capture.areaMode === areaBtn.modelData.id
                            implicitHeight: 34
                            implicitWidth: areaRow.implicitWidth + Tokens.spaceMd
                            radius: 12
                            color: areaBtn.selected
                                   ? Tokens.pillHover
                                   : (areaMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                            opacity: capture.isRecording ? 0.5 : 1.0

                            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                            Row {
                                id: areaRow
                                anchors.centerIn: parent
                                spacing: 6

                                MonoIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: areaBtn.modelData.icon
                                    size: 14
                                    color: areaBtn.selected ? Tokens.text : Tokens.subtext1
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: areaBtn.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: areaBtn.selected ? Font.DemiBold : Font.Medium
                                    color: areaBtn.selected ? Tokens.text : Tokens.subtext1
                                }
                            }

                            MouseArea {
                                id: areaMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !capture.isRecording
                                cursorShape: Qt.PointingHandCursor
                                onClicked: capture.areaMode = areaBtn.modelData.id
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 24
                    color: Tokens.rimHighlight
                }

                // Destination: Folder vs Clipboard Only
                Row {
                    spacing: 4

                    Repeater {
                        model: [
                            { id: "save",      label: "Folder",    icon: "folder" },
                            { id: "clipboard", label: "Clipboard", icon: "clipboard" }
                        ]

                        delegate: Rectangle {
                            id: destBtn
                            required property var modelData
                            readonly property bool selected: capture.destMode === destBtn.modelData.id
                            implicitHeight: 34
                            implicitWidth: destRow.implicitWidth + Tokens.spaceMd
                            radius: 12
                            color: destBtn.selected
                                   ? Tokens.pillHover
                                   : (destMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                            opacity: capture.isRecording ? 0.5 : 1.0

                            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                            Row {
                                id: destRow
                                anchors.centerIn: parent
                                spacing: 6

                                MonoIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: destBtn.modelData.icon
                                    size: 14
                                    color: destBtn.selected ? Tokens.accentMauve : Tokens.subtext1
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: destBtn.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: destBtn.selected ? Font.DemiBold : Font.Medium
                                    color: destBtn.selected ? Tokens.text : Tokens.subtext1
                                }
                            }

                            MouseArea {
                                id: destMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !capture.isRecording
                                cursorShape: Qt.PointingHandCursor
                                onClicked: capture.destMode = destBtn.modelData.id
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 24
                    color: Tokens.rimHighlight
                }

                // Shutter / Record / Stop Button
                Row {
                    spacing: Tokens.spaceSm

                    Text {
                        visible: capture.isRecording
                        anchors.verticalCenter: parent.verticalCenter
                        text: capture.formatDuration(capture.recSeconds)
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        font.features: ({ "tnum": 1 })
                        color: Tokens.red
                    }

                    Rectangle {
                        id: shutterOuter
                        width: 44
                        height: 44
                        radius: 22
                        color: "transparent"
                        border.width: 2
                        border.color: (capture.isRecording || capture.captureType === "record")
                                      ? Tokens.red
                                      : Tokens.text
                        scale: shutterMouse.containsMouse ? 1.06 : 1.0

                        Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

                        Rectangle {
                            anchors.centerIn: parent
                            width: capture.isRecording ? 16 : 32
                            height: capture.isRecording ? 16 : 32
                            radius: capture.isRecording ? 4 : 16
                            color: (capture.isRecording || capture.captureType === "record")
                                   ? Tokens.red
                                   : Tokens.text

                            Behavior on width { NumberAnimation { duration: Tokens.animFast } }
                            Behavior on height { NumberAnimation { duration: Tokens.animFast } }
                            Behavior on radius { NumberAnimation { duration: Tokens.animFast } }
                        }

                        MouseArea {
                            id: shutterMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: capture.triggerShutter()
                        }
                    }

                    // Close Button
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 28
                        height: 28
                        radius: 14
                        color: closeCapMouse.containsMouse ? Tokens.pillHover : "transparent"

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 13
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            id: closeCapMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: capture.hide()
                        }
                    }
                }
            }
        }
    }
}
