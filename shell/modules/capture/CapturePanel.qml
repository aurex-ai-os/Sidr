pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"

Item {
    id: captureRootWrapper

    property bool open: false
    property string captureType: "screenshot" // "screenshot" | "record"
    property string areaMode: "region"        // "region" | "screen"
    property string destMode: "save"          // "save" | "clipboard"

    property bool isRecording: false
    property bool isPaused: false
    property int recSeconds: 0

    property bool countdownOpen: false
    property int countdownValue: 5
    property string pendingGeom: ""

    readonly property string scriptsDir: (Quickshell.env("HOME") || "") + "/.config/hypr/scripts"

    function show() {
        captureRootWrapper.refreshRecordingStatus();
        captureRootWrapper.open = true;
        Qt.callLater(function() {
            captureFocusRoot.forceActiveFocus();
        });
    }

    function hide() {
        captureRootWrapper.open = false;
    }

    function toggle() {
        if (captureRootWrapper.open) captureRootWrapper.hide(); else captureRootWrapper.show();
    }

    function refreshRecordingStatus() {
        if (!recStatusProc.running) recStatusProc.running = true;
    }

    function formatDuration(secs) {
        const m = Math.floor(secs / 60);
        const s = secs % 60;
        return (m < 10 ? "0" + m : "" + m) + ":" + (s < 10 ? "0" + s : "" + s);
    }

    function cancelCountdown() {
        countdownTimer.stop();
        captureRootWrapper.countdownOpen = false;
        captureRootWrapper.pendingGeom = "";
    }

    function beginCountdown() {
        captureRootWrapper.countdownValue = 5;
        captureRootWrapper.countdownOpen = true;
        countdownTimer.restart();
    }

    function pauseRecording() {
        Quickshell.execDetached(["bash", captureRootWrapper.scriptsDir + "/record.sh", "pause"]);
        captureRootWrapper.isRecording = false;
        captureRootWrapper.isPaused = true;
    }

    function resumeRecording() {
        Quickshell.execDetached(["bash", captureRootWrapper.scriptsDir + "/record.sh", "resume"]);
        captureRootWrapper.isRecording = true;
        captureRootWrapper.isPaused = false;
    }

    function terminateRecording() {
        Quickshell.execDetached(["bash", captureRootWrapper.scriptsDir + "/record.sh", "stop"]);
        captureRootWrapper.isRecording = false;
        captureRootWrapper.isPaused = false;
        captureRootWrapper.recSeconds = 0;
    }

    function startRecordFlow(area, dest) {
        if (captureRootWrapper.isRecording || captureRootWrapper.isPaused) {
            captureRootWrapper.terminateRecording();
            return;
        }
        captureRootWrapper.areaMode = area || "region";
        captureRootWrapper.destMode = dest || "save";
        captureRootWrapper.hide();
        if (captureRootWrapper.areaMode === "region") {
            regionSelectDelay.restart();
        } else {
            captureRootWrapper.pendingGeom = "";
            captureRootWrapper.beginCountdown();
        }
    }

    function triggerShutter() {
        if (captureRootWrapper.isRecording || captureRootWrapper.isPaused) {
            captureRootWrapper.terminateRecording();
            captureRootWrapper.hide();
            return;
        }
        captureRootWrapper.hide();
        if (captureRootWrapper.captureType === "record") {
            captureRootWrapper.startRecordFlow(captureRootWrapper.areaMode, captureRootWrapper.destMode);
        } else {
            screenshotDelayTimer.restart();
        }
    }

    Process {
        id: recStatusProc
        command: ["bash", captureRootWrapper.scriptsDir + "/record.sh", "status"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const st = text.trim();
                const rec = st === "recording";
                const paused = st === "paused";
                if (!rec && !paused) {
                    captureRootWrapper.recSeconds = 0;
                }
                captureRootWrapper.isRecording = rec;
                captureRootWrapper.isPaused = paused;
            }
        }
    }

    Process {
        id: slurpRecProc
        command: [
            "sh",
            "-c",
            "exec slurp -d -b '#11111b88' -c '#f38ba8ee' -s '#00000000' -B '#171724e6' -F 'Inter' -w 2 </dev/null"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const geom = text.trim();
                if (geom !== "") {
                    captureRootWrapper.pendingGeom = geom;
                    captureRootWrapper.beginCountdown();
                }
            }
        }
    }

    Timer {
        interval: 1000
        running: captureRootWrapper.isRecording || captureRootWrapper.isPaused || captureRootWrapper.open
        repeat: true
        onTriggered: {
            if (captureRootWrapper.isRecording) captureRootWrapper.recSeconds++;
            captureRootWrapper.refreshRecordingStatus();
        }
    }

    Timer {
        id: regionSelectDelay
        interval: 180
        repeat: false
        onTriggered: {
            if (!slurpRecProc.running) {
                slurpRecProc.running = true;
            }
        }
    }

    Timer {
        id: countdownTimer
        interval: 1000
        repeat: true
        onTriggered: {
            if (captureRootWrapper.countdownValue > 1) {
                captureRootWrapper.countdownValue--;
            } else {
                countdownTimer.stop();
                captureRootWrapper.countdownOpen = false;
                startRecordDelay.restart();
            }
        }
    }

    Timer {
        id: startRecordDelay
        interval: 90
        repeat: false
        onTriggered: {
            const cmd = [
                "bash",
                captureRootWrapper.scriptsDir + "/record.sh",
                "start",
                captureRootWrapper.areaMode,
                captureRootWrapper.destMode
            ];
            if (captureRootWrapper.areaMode === "region" && captureRootWrapper.pendingGeom !== "") {
                cmd.push(captureRootWrapper.pendingGeom);
            }
            Quickshell.execDetached(cmd);
            captureRootWrapper.isRecording = true;
            captureRootWrapper.isPaused = false;
            captureRootWrapper.recSeconds = 0;
            captureRootWrapper.pendingGeom = "";
        }
    }

    Timer {
        id: screenshotDelayTimer
        interval: 180
        repeat: false
        onTriggered: {
            Quickshell.execDetached([
                "bash",
                captureRootWrapper.scriptsDir + "/screenshot.sh",
                captureRootWrapper.areaMode,
                captureRootWrapper.destMode
            ]);
        }
    }

    // 1. Interactive Screenshot & Recording HUD
    PanelWindow {
        id: captureHudWin

        visible: captureRootWrapper.open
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
        WlrLayershell.keyboardFocus: captureRootWrapper.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        Item {
            id: captureFocusRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                captureRootWrapper.hide();
            }

            MouseArea {
                anchors.fill: parent
                onClicked: captureRootWrapper.hide()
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
                opacity: captureRootWrapper.open ? 1.0 : 0.0
                scale: captureRootWrapper.open ? 1.0 : 0.96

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
                                readonly property bool selected: captureRootWrapper.captureType === typeBtn.modelData.id
                                readonly property bool locked: captureRootWrapper.isRecording || captureRootWrapper.isPaused
                                implicitHeight: 34
                                implicitWidth: typeRow.implicitWidth + Tokens.spaceMd
                                radius: 12
                                color: typeBtn.selected
                                       ? Tokens.pillHover
                                       : (typeMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                                opacity: typeBtn.locked ? 0.5 : 1.0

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
                                    enabled: !typeBtn.locked
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: captureRootWrapper.captureType = typeBtn.modelData.id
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
                                readonly property bool selected: captureRootWrapper.areaMode === areaBtn.modelData.id
                                readonly property bool locked: captureRootWrapper.isRecording || captureRootWrapper.isPaused
                                implicitHeight: 34
                                implicitWidth: areaRow.implicitWidth + Tokens.spaceMd
                                radius: 12
                                color: areaBtn.selected
                                       ? Tokens.pillHover
                                       : (areaMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                                opacity: areaBtn.locked ? 0.5 : 1.0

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
                                    enabled: !areaBtn.locked
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: captureRootWrapper.areaMode = areaBtn.modelData.id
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
                                readonly property bool selected: captureRootWrapper.destMode === destBtn.modelData.id
                                readonly property bool locked: captureRootWrapper.isRecording || captureRootWrapper.isPaused
                                implicitHeight: 34
                                implicitWidth: destRow.implicitWidth + Tokens.spaceMd
                                radius: 12
                                color: destBtn.selected
                                       ? Tokens.pillHover
                                       : (destMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                                opacity: destBtn.locked ? 0.5 : 1.0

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
                                    enabled: !destBtn.locked
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: captureRootWrapper.destMode = destBtn.modelData.id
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
                            visible: captureRootWrapper.isRecording || captureRootWrapper.isPaused
                            anchors.verticalCenter: parent.verticalCenter
                            text: captureRootWrapper.formatDuration(captureRootWrapper.recSeconds)
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            color: captureRootWrapper.isPaused ? Tokens.yellow : Tokens.red
                        }

                        Rectangle {
                            id: shutterOuter
                            readonly property bool recActive: captureRootWrapper.isRecording || captureRootWrapper.isPaused
                            width: 44
                            height: 44
                            radius: 22
                            color: "transparent"
                            border.width: 2
                            border.color: (shutterOuter.recActive || captureRootWrapper.captureType === "record")
                                          ? Tokens.red
                                          : Tokens.text
                            scale: shutterMouse.containsMouse ? 1.06 : 1.0

                            Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

                            Rectangle {
                                anchors.centerIn: parent
                                width: shutterOuter.recActive ? 16 : 32
                                height: shutterOuter.recActive ? 16 : 32
                                radius: shutterOuter.recActive ? 4 : 16
                                color: (shutterOuter.recActive || captureRootWrapper.captureType === "record")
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
                                onClicked: captureRootWrapper.triggerShutter()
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
                                onClicked: captureRootWrapper.hide()
                            }
                        }
                    }
                }
            }
        }
    }

    // 2. 5-Second Countdown Overlay (excluded from video via Hyprland no_screen_share)
    PanelWindow {
        id: countdownWin

        visible: captureRootWrapper.countdownOpen
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-capture-countdown"
        WlrLayershell.keyboardFocus: captureRootWrapper.countdownOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                Qt.callLater(function() { countdownFocusRoot.forceActiveFocus(); });
            }
        }

        Item {
            id: countdownFocusRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                captureRootWrapper.cancelCountdown();
            }

            StyledRect {
                width: 224
                height: 196
                anchors.centerIn: parent
                variant: "popup"
                radius: 24

                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: Tokens.spaceSm

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: String(captureRootWrapper.countdownValue)
                        font.family: Tokens.fontSans
                        font.pixelSize: 58
                        font.weight: Font.Light
                        font.features: ({ "tnum": 1 })
                        color: Tokens.text
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: captureRootWrapper.destMode === "clipboard"
                              ? "Recording to clipboard…"
                              : "Starting recording…"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                    }

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: 4
                        implicitWidth: cancelLabel.implicitWidth + Tokens.spaceMd * 2
                        implicitHeight: 26
                        radius: 13
                        color: cancelCdMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                        Text {
                            id: cancelLabel
                            anchors.centerIn: parent
                            text: "Cancel"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            id: cancelCdMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: captureRootWrapper.cancelCountdown()
                        }
                    }
                }
            }
        }
    }

    // 3. Bottom-Right Floating Recording Indicator (fixed Wayland window size + Region mask for zero-stutter expand)
    PanelWindow {
        id: recIndicatorWin

        visible: captureRootWrapper.isRecording || captureRootWrapper.isPaused
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        implicitWidth: 280
        implicitHeight: 46

        anchors {
            bottom: true
            right: true
        }

        margins {
            bottom: 14
            right: 14
        }

        mask: Region {
            item: recPill
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-recording-indicator"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        StyledRect {
            id: recPill
            readonly property real collapsedW: compactRow.implicitWidth + 24
            readonly property real expandedW: compactRow.implicitWidth + controlsRow.implicitWidth + 32

            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            variant: "popup"
            shadowEnabled: false
            radius: 18
            height: 36
            width: recPillHover.hovered ? recPill.expandedW : recPill.collapsedW
            clip: true

            Behavior on width {
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }

            HoverHandler {
                id: recPillHover
            }

            Row {
                id: compactRow
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: Tokens.spaceSm

                // Pulsing red dot (recording) or amber dot (paused)
                Rectangle {
                    id: statusDot
                    width: 9
                    height: 9
                    radius: 4.5
                    anchors.verticalCenter: parent.verticalCenter
                    color: captureRootWrapper.isPaused ? Tokens.yellow : Tokens.red

                    SequentialAnimation on opacity {
                        running: captureRootWrapper.isRecording && !Tokens.reducedMotion
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.3; duration: 650; easing.type: Easing.InOutQuad }
                        NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutQuad }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: captureRootWrapper.isPaused
                          ? ("Paused · " + captureRootWrapper.formatDuration(captureRootWrapper.recSeconds))
                          : captureRootWrapper.formatDuration(captureRootWrapper.recSeconds)
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                    color: Tokens.text
                }
            }

            // Expanded Controls on Hover: Pause/Resume & Terminate
            Row {
                id: controlsRow
                anchors.left: compactRow.right
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                opacity: recPillHover.hovered ? 1.0 : 0.0
                enabled: recPillHover.hovered

                Behavior on opacity {
                    NumberAnimation { duration: Tokens.animFast }
                }

                Rectangle {
                    width: 1
                    height: 16
                    anchors.verticalCenter: parent.verticalCenter
                    color: Tokens.rimHighlight
                }

                // Pause / Resume Button
                Rectangle {
                    width: pauseRow.implicitWidth + Tokens.spaceSm * 2
                    height: 26
                    radius: 13
                    color: pauseHoverMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: pauseRow
                        anchors.centerIn: parent
                        spacing: 5

                        MonoIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: captureRootWrapper.isPaused ? "play" : "pause"
                            size: 12
                            color: captureRootWrapper.isPaused ? Tokens.green : Tokens.yellow
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: captureRootWrapper.isPaused ? "Resume" : "Pause"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: Tokens.text
                        }
                    }

                    MouseArea {
                        id: pauseHoverMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (captureRootWrapper.isPaused) {
                                captureRootWrapper.resumeRecording();
                            } else {
                                captureRootWrapper.pauseRecording();
                            }
                        }
                    }
                }

                // Terminate Button
                Rectangle {
                    width: stopRow.implicitWidth + Tokens.spaceSm * 2
                    height: 26
                    radius: 13
                    color: stopHoverMouse.containsMouse ? "#45f38ba8" : "#26f38ba8"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: stopRow
                        anchors.centerIn: parent
                        spacing: 5

                        MonoIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "stop"
                            size: 12
                            color: Tokens.red
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Stop"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.red
                        }
                    }

                    MouseArea {
                        id: stopHoverMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: captureRootWrapper.terminateRecording()
                    }
                }
            }
        }
    }
}
