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
    property string captureType: "screenshot" // "screenshot" | "record" | "ocr" | "lens"
    property string areaMode: "region"        // "region" | "window" | "screen"
    property string destMode: "clipboard"     // "clipboard" | "save"

    property bool freezeEnabled: true
    property string frozenImagePath: ""
    property int frozenSeq: 0
    property int frozenOffsetX: 0
    property int frozenOffsetY: 0
    property int frozenTotalW: 0
    property int frozenTotalH: 0
    property string preActiveWindowGeom: ""

    signal screenFrozen()

    property bool isRecording: false
    property bool isPaused: false
    property int recSeconds: 0
    property bool recSystemAudio: true
    property bool recMicAudio: false

    readonly property string audioModeArg: {
        if (captureRootWrapper.recSystemAudio && captureRootWrapper.recMicAudio) return "both";
        if (captureRootWrapper.recSystemAudio) return "sys";
        if (captureRootWrapper.recMicAudio) return "mic";
        return "none";
    }
    readonly property string audioSummaryLabel: {
        if (captureRootWrapper.recSystemAudio && captureRootWrapper.recMicAudio) return "System + Mic";
        if (captureRootWrapper.recSystemAudio) return "System Audio";
        if (captureRootWrapper.recMicAudio) return "Mic Audio";
        return "Video Only";
    }

    property bool countdownOpen: false
    property int countdownValue: 5
    property string pendingGeom: ""

    property bool isDragging: false
    property bool hasSelection: false
    property real dragStartX: 0
    property real dragStartY: 0
    property real selX: 0
    property real selY: 0
    property real selW: 0
    property real selH: 0

    readonly property string scriptsDir: (Quickshell.env("HOME") || "") + "/.config/hypr/scripts"
    readonly property bool showFrozenBackdrop: captureRootWrapper.freezeEnabled
                                               && captureRootWrapper.frozenImagePath !== ""
                                               && captureRootWrapper.captureType !== "record"
    readonly property bool showSelectionCutout: captureRootWrapper.areaMode === "region"
                                                && (captureRootWrapper.hasSelection || (captureRootWrapper.isDragging && captureRootWrapper.selW >= 6 && captureRootWrapper.selH >= 6))

    function resetSelection() {
        captureRootWrapper.isDragging = false;
        captureRootWrapper.hasSelection = false;
        captureRootWrapper.selX = 0;
        captureRootWrapper.selY = 0;
        captureRootWrapper.selW = 0;
        captureRootWrapper.selH = 0;
        captureRootWrapper.pendingGeom = "";
    }

    function openHudNow() {
        captureRootWrapper.open = true;
        Qt.callLater(function() {
            captureFocusRoot.forceActiveFocus();
        });
    }

    function captureFreezeFrame() {
        if (freezeSnapProc.running) return;
        captureRootWrapper.frozenSeq++;
        const seq = captureRootWrapper.frozenSeq;
        freezeSnapProc.command = [
            "bash",
            "-c",
            "mkdir -p /tmp/sidr-capture && rm -f /tmp/sidr-capture/freeze-*.png && "
            + "out=\"/tmp/sidr-capture/freeze-$1.png\"; "
            + "win_geom=$(hyprctl activewindow -j 2>/dev/null | jq -r 'if .address then \"\\(.at[0]),\\(.at[1]) \\(.size[0])x\\(.size[1])\" else \"\" end' 2>/dev/null || true); "
            + "bounds=$(hyprctl monitors -j 2>/dev/null | jq -r '[.[] | select(.disabled | not)] | if length == 0 then \"0,0,1920,1080\" else (map(.x) | min) as $minx | (map(.y) | min) as $miny | (map(.x + ((.width / (.scale // 1)) | round)) | max) as $maxx | (map(.y + ((.height / (.scale // 1)) | round)) | max) as $maxy | \"\\($minx),\\($miny),\\($maxx-$minx),\\($maxy-$miny)\" end' 2>/dev/null || echo \"0,0,1920,1080\"); "
            + "grim -l 0 -t png \"$out\" && printf '%s|%s|%s\\n' \"$out\" \"$bounds\" \"$win_geom\"",
            "bash",
            String(seq)
        ];
        freezeSnapProc.running = true;
    }

    function show(mode) {
        if (freezeSnapProc.running) return;
        captureRootWrapper.refreshRecordingStatus();
        captureRootWrapper.resetSelection();
        if (!captureRootWrapper.isRecording && !captureRootWrapper.isPaused) {
            // Always activate Clipboard by default unless user explicitly clicks Folder
            captureRootWrapper.destMode = "clipboard";
            if (mode && mode !== "") {
                captureRootWrapper.captureType = mode;
            } else {
                captureRootWrapper.captureType = "screenshot";
            }
            captureRootWrapper.areaMode = "region";
        }
        if (captureRootWrapper.freezeEnabled && captureRootWrapper.captureType !== "record" && !captureRootWrapper.open) {
            captureRootWrapper.captureFreezeFrame();
            return;
        }
        if (captureRootWrapper.captureType === "record") {
            captureRootWrapper.screenFrozen();
        }
        captureRootWrapper.openHudNow();
    }

    function hide() {
        captureRootWrapper.open = false;
        captureRootWrapper.isDragging = false;
    }

    function toggle(mode) {
        if (captureRootWrapper.open) {
            if (mode && mode !== "" && mode !== captureRootWrapper.captureType) {
                captureRootWrapper.show(mode);
            } else {
                captureRootWrapper.hide();
            }
        } else {
            captureRootWrapper.show(mode || "screenshot");
        }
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
        captureRootWrapper.destMode = dest || "clipboard";
        captureRootWrapper.hide();
        if (captureRootWrapper.areaMode === "region") {
            if (captureRootWrapper.hasSelection && captureRootWrapper.pendingGeom !== "") {
                captureRootWrapper.beginCountdown();
            } else {
                regionSelectDelay.restart();
            }
        } else {
            captureRootWrapper.pendingGeom = "";
            captureRootWrapper.beginCountdown();
        }
    }

    function runCaptureAction() {
        let scriptName = "screenshot.sh";
        if (captureRootWrapper.captureType === "ocr") {
            scriptName = "ocr.sh";
        } else if (captureRootWrapper.captureType === "lens") {
            scriptName = "lens.sh";
        }
        const useFrozen = captureRootWrapper.showFrozenBackdrop;
        let geomArg = "";
        if (captureRootWrapper.areaMode === "region") {
            geomArg = captureRootWrapper.pendingGeom;
        } else if (captureRootWrapper.areaMode === "window" && useFrozen && captureRootWrapper.preActiveWindowGeom !== "") {
            geomArg = captureRootWrapper.preActiveWindowGeom;
        } else if (captureRootWrapper.areaMode === "screen" && useFrozen && captureHudWin.screen) {
            const mx = Math.round(captureHudWin.screen.x);
            const my = Math.round(captureHudWin.screen.y);
            const mw = Math.round(captureHudWin.screen.width);
            const mh = Math.round(captureHudWin.screen.height);
            geomArg = mx + "," + my + " " + mw + "x" + mh;
        }
        const cmd = useFrozen
            ? [
                "env",
                "SIDR_FROZEN_IMG=" + captureRootWrapper.frozenImagePath,
                "SIDR_FROZEN_OFFSET=" + captureRootWrapper.frozenOffsetX + "," + captureRootWrapper.frozenOffsetY,
                "SIDR_FROZEN_LOGICAL_SIZE=" + captureRootWrapper.frozenTotalW + "x" + captureRootWrapper.frozenTotalH,
                "bash",
                captureRootWrapper.scriptsDir + "/" + scriptName,
                captureRootWrapper.areaMode,
                captureRootWrapper.destMode
            ]
            : [
                "bash",
                captureRootWrapper.scriptsDir + "/" + scriptName,
                captureRootWrapper.areaMode,
                captureRootWrapper.destMode
            ];
        if (geomArg !== "") {
            cmd.push(geomArg);
        }
        Quickshell.execDetached(cmd);
        captureRootWrapper.resetSelection();
    }

    function triggerShutter() {
        if (captureRootWrapper.isRecording || captureRootWrapper.isPaused) {
            captureRootWrapper.terminateRecording();
            captureRootWrapper.hide();
            return;
        }
        const canInstantFrozen = captureRootWrapper.showFrozenBackdrop && captureRootWrapper.captureType !== "record";
        captureRootWrapper.hide();
        if (captureRootWrapper.captureType === "record") {
            captureRootWrapper.startRecordFlow(captureRootWrapper.areaMode, captureRootWrapper.destMode);
        } else if (canInstantFrozen) {
            captureRootWrapper.runCaptureAction();
        } else {
            captureActionDelayTimer.restart();
        }
    }

    Process {
        id: freezeSnapProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                if (raw !== "") {
                    const parts = raw.split("|");
                    captureRootWrapper.frozenImagePath = parts[0] || "";
                    const bParts = (parts[1] || "0,0,1920,1080").split(",");
                    captureRootWrapper.frozenOffsetX = parseInt(bParts[0], 10) || 0;
                    captureRootWrapper.frozenOffsetY = parseInt(bParts[1], 10) || 0;
                    captureRootWrapper.frozenTotalW = parseInt(bParts[2], 10) || 1920;
                    captureRootWrapper.frozenTotalH = parseInt(bParts[3], 10) || 1080;
                    captureRootWrapper.preActiveWindowGeom = parts[2] || "";
                } else {
                    captureRootWrapper.frozenImagePath = "";
                }
                captureRootWrapper.screenFrozen();
                captureRootWrapper.openHudNow();
            }
        }

        onExited: function(exitCode) {
            if (exitCode !== 0 && !captureRootWrapper.open) {
                captureRootWrapper.frozenImagePath = "";
                captureRootWrapper.screenFrozen();
                captureRootWrapper.openHudNow();
            }
        }
    }

    Timer {
        id: refreezeDelayTimer
        interval: 90
        repeat: false
        onTriggered: captureRootWrapper.captureFreezeFrame()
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
        interval: 150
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
                "env",
                "SIDR_REC_AUDIO=" + captureRootWrapper.audioModeArg,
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
            captureRootWrapper.resetSelection();
        }
    }

    Timer {
        id: captureActionDelayTimer
        interval: 150
        repeat: false
        onTriggered: captureRootWrapper.runCaptureAction()
    }

    // 1. Interactive Foggy Screenshot / Record / OCR / Google Lens HUD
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
                captureRootWrapper.resetSelection();
            }

            Keys.onReturnPressed: function(event) {
                event.accepted = true;
                captureRootWrapper.triggerShutter();
            }

            Keys.onEnterPressed: function(event) {
                event.accepted = true;
                captureRootWrapper.triggerShutter();
            }

            // Frozen desktop snapshot (keeps tooltips, autohide panels & hover states intact while selecting)
            Image {
                id: frozenBackdrop
                visible: captureRootWrapper.showFrozenBackdrop
                x: captureRootWrapper.frozenOffsetX - (captureHudWin.screen ? captureHudWin.screen.x : 0)
                y: captureRootWrapper.frozenOffsetY - (captureHudWin.screen ? captureHudWin.screen.y : 0)
                width: captureRootWrapper.frozenTotalW > 0 ? captureRootWrapper.frozenTotalW : parent.width
                height: captureRootWrapper.frozenTotalH > 0 ? captureRootWrapper.frozenTotalH : parent.height
                source: captureRootWrapper.frozenImagePath !== "" ? ("file://" + captureRootWrapper.frozenImagePath) : ""
                cache: false
                asynchronous: false
                fillMode: Image.PreserveAspectFit
                smooth: false
            }

            // Full-screen foggy ready scrim when no region cutout is active
            Rectangle {
                anchors.fill: parent
                visible: !captureRootWrapper.showSelectionCutout
                color: "#610a0c14"
            }

            // 4-rect foggy inverse mask around the crystal-clear selected region cutout
            Item {
                anchors.fill: parent
                visible: captureRootWrapper.showSelectionCutout

                // Top fog
                Rectangle {
                    x: 0
                    y: 0
                    width: parent.width
                    height: Math.max(0, captureRootWrapper.selY)
                    color: "#6b0a0c14"
                }

                // Bottom fog
                Rectangle {
                    x: 0
                    y: captureRootWrapper.selY + captureRootWrapper.selH
                    width: parent.width
                    height: Math.max(0, parent.height - (captureRootWrapper.selY + captureRootWrapper.selH))
                    color: "#6b0a0c14"
                }

                // Left fog
                Rectangle {
                    x: 0
                    y: captureRootWrapper.selY
                    width: Math.max(0, captureRootWrapper.selX)
                    height: captureRootWrapper.selH
                    color: "#6b0a0c14"
                }

                // Right fog
                Rectangle {
                    x: captureRootWrapper.selX + captureRootWrapper.selW
                    y: captureRootWrapper.selY
                    width: Math.max(0, parent.width - (captureRootWrapper.selX + captureRootWrapper.selW))
                    height: captureRootWrapper.selH
                    color: "#6b0a0c14"
                }

                // Crisp selection frame
                Rectangle {
                    x: captureRootWrapper.selX
                    y: captureRootWrapper.selY
                    width: captureRootWrapper.selW
                    height: captureRootWrapper.selH
                    color: "transparent"
                    border.width: 2
                    border.color: {
                        if (captureRootWrapper.captureType === "record") return Tokens.red;
                        if (captureRootWrapper.captureType === "ocr") return Tokens.accentMauve;
                        if (captureRootWrapper.captureType === "lens") return Tokens.accentBlue;
                        return Tokens.text;
                    }
                    radius: 2
                }

                // Live W x H pill above or below the box
                StyledRect {
                    variant: "pill"
                    implicitHeight: 24
                    implicitWidth: dimLabel.implicitWidth + 16
                    x: Math.max(12, Math.min(parent.width - width - 12, captureRootWrapper.selX))
                    y: (captureRootWrapper.selY >= 34) ? (captureRootWrapper.selY - 30) : (captureRootWrapper.selY + 8)

                    Text {
                        id: dimLabel
                        anchors.centerIn: parent
                        text: Math.round(captureRootWrapper.selW) + " × " + Math.round(captureRootWrapper.selH)
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.features: ({ "tnum": 1 })
                        color: Tokens.text
                    }
                }
            }

            // Interactive Region Drag Surface (auto-captures on release for Shot / Grab Text / Google Lens)
            MouseArea {
                id: regionDragArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: captureRootWrapper.areaMode === "region" ? Qt.CrossCursor : Qt.ArrowCursor

                onPressed: function(mouse) {
                    if (captureRootWrapper.areaMode !== "region") {
                        return;
                    }
                    captureRootWrapper.dragStartX = mouse.x;
                    captureRootWrapper.dragStartY = mouse.y;
                    captureRootWrapper.selX = mouse.x;
                    captureRootWrapper.selY = mouse.y;
                    captureRootWrapper.selW = 0;
                    captureRootWrapper.selH = 0;
                    captureRootWrapper.hasSelection = false;
                    captureRootWrapper.pendingGeom = "";
                    captureRootWrapper.isDragging = true;
                }

                onPositionChanged: function(mouse) {
                    if (!captureRootWrapper.isDragging) return;
                    const maxW = captureFocusRoot.width;
                    const maxH = captureFocusRoot.height;
                    const cx = Math.max(0, Math.min(maxW, mouse.x));
                    const cy = Math.max(0, Math.min(maxH, mouse.y));
                    captureRootWrapper.selX = Math.min(captureRootWrapper.dragStartX, cx);
                    captureRootWrapper.selY = Math.min(captureRootWrapper.dragStartY, cy);
                    captureRootWrapper.selW = Math.abs(cx - captureRootWrapper.dragStartX);
                    captureRootWrapper.selH = Math.abs(cy - captureRootWrapper.dragStartY);
                }

                onReleased: function(mouse) {
                    if (captureRootWrapper.areaMode !== "region") {
                        captureRootWrapper.hide();
                        return;
                    }
                    const wasDragging = captureRootWrapper.isDragging;
                    captureRootWrapper.isDragging = false;
                    if (wasDragging && captureRootWrapper.selW >= 8 && captureRootWrapper.selH >= 8) {
                        const monX = captureHudWin.screen ? captureHudWin.screen.x : 0;
                        const monY = captureHudWin.screen ? captureHudWin.screen.y : 0;
                        const gx = Math.round(monX + captureRootWrapper.selX);
                        const gy = Math.round(monY + captureRootWrapper.selY);
                        const gw = Math.round(captureRootWrapper.selW);
                        const gh = Math.round(captureRootWrapper.selH);
                        captureRootWrapper.pendingGeom = gx + "," + gy + " " + gw + "x" + gh;
                        captureRootWrapper.hasSelection = true;

                        // Auto-capture immediately after region selection for Shot, Grab Text, and Google Lens
                        if (captureRootWrapper.captureType !== "record") {
                            captureRootWrapper.hide();
                            if (captureRootWrapper.showFrozenBackdrop) {
                                captureRootWrapper.runCaptureAction();
                            } else {
                                captureActionDelayTimer.restart();
                            }
                        }
                    } else {
                        if (captureRootWrapper.hasSelection) {
                            captureRootWrapper.resetSelection();
                        } else {
                            captureRootWrapper.hide();
                        }
                    }
                }
            }

            // Helper Hint Chip above Control Bar
            StyledRect {
                visible: captureRootWrapper.open
                variant: "pill"
                radius: 14
                implicitHeight: 28
                implicitWidth: hintText.implicitWidth + Tokens.spaceLg * 2
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: barCard.top
                anchors.bottomMargin: 12

                Text {
                    id: hintText
                    anchors.centerIn: parent
                    text: {
                        if (captureRootWrapper.areaMode === "region") {
                            if (captureRootWrapper.captureType === "record") {
                                return captureRootWrapper.hasSelection
                                       ? ("Region ready (" + Math.round(captureRootWrapper.selW) + "×" + Math.round(captureRootWrapper.selH) + ") · " + captureRootWrapper.audioSummaryLabel + " · Click Shutter or Enter")
                                       : ("Drag to select recording region · " + captureRootWrapper.audioSummaryLabel + " · Esc to cancel");
                            }
                            if (captureRootWrapper.captureType === "ocr") {
                                return "Drag region to auto-grab text to clipboard · Esc to cancel";
                            }
                            if (captureRootWrapper.captureType === "lens") {
                                return "Drag region to auto-search with Google Lens · Esc to cancel";
                            }
                            return "Drag region to auto-capture screenshot · Esc to cancel";
                        }
                        if (captureRootWrapper.areaMode === "window") {
                            return captureRootWrapper.captureType === "record"
                                   ? ("Active window · " + captureRootWrapper.audioSummaryLabel + " · Click Shutter or Enter")
                                   : "Active window mode · Click Shutter or Enter";
                        }
                        return captureRootWrapper.captureType === "record"
                               ? ("Full screen · " + captureRootWrapper.audioSummaryLabel + " · Click Shutter or Enter")
                               : "Full screen mode · Click Shutter or Enter";
                    }
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    font.features: ({ "tnum": 1 })
                    color: Tokens.subtext1
                }
            }

            // Bottom Floating Control Bar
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
                    hoverEnabled: true
                    onClicked: function(mouse) { mouse.accepted = true; }
                }

                RowLayout {
                    id: barRow
                    anchors.centerIn: parent
                    spacing: Tokens.spaceMd

                    // Capture Type: Shot | Record | Grab Text | Google Lens
                    Row {
                        spacing: 4

                        Repeater {
                            model: [
                                { id: "screenshot", label: "Shot",   icon: "camera" },
                                { id: "record",     label: "Record", icon: "video" },
                                { id: "ocr",        label: "Text",   icon: "scan-text" },
                                { id: "lens",       label: "Lens",   icon: "lens" }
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
                                               ? (typeBtn.modelData.id === "record"
                                                  ? Tokens.red
                                                  : (typeBtn.modelData.id === "lens"
                                                     ? Tokens.accentBlue
                                                     : (typeBtn.modelData.id === "ocr" ? Tokens.accentMauve : Tokens.text)))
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
                                    onClicked: {
                                        captureRootWrapper.captureType = typeBtn.modelData.id;
                                        captureRootWrapper.resetSelection();
                                        if (captureRootWrapper.freezeEnabled
                                            && typeBtn.modelData.id !== "record"
                                            && captureRootWrapper.frozenImagePath === "") {
                                            captureRootWrapper.hide();
                                            refreezeDelayTimer.restart();
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 24
                        color: Tokens.rimHighlight
                    }

                    // Area Mode: Region | Window | Full Screen
                    Row {
                        spacing: 4

                        Repeater {
                            model: [
                                { id: "region", label: "Region", icon: "region" },
                                { id: "window", label: "Window", icon: "window" },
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
                                    onClicked: {
                                        captureRootWrapper.areaMode = areaBtn.modelData.id;
                                        if (areaBtn.modelData.id !== "region") {
                                            captureRootWrapper.resetSelection();
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 24
                        color: Tokens.rimHighlight
                    }

                    // Destination: Clipboard (always default) vs Folder
                    Row {
                        spacing: 4

                        Repeater {
                            model: [
                                { id: "clipboard", label: "Clipboard", icon: "clipboard" },
                                { id: "save",      label: "Folder",    icon: "folder" }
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

                    // Screen Freeze Toggle (ON by default for Shot/Text/Lens)
                    Rectangle {
                        id: freezeBtn
                        visible: captureRootWrapper.captureType !== "record"
                        readonly property bool active: captureRootWrapper.freezeEnabled
                        implicitHeight: 34
                        implicitWidth: freezeRow.implicitWidth + Tokens.spaceMd
                        radius: 12
                        color: freezeBtn.active
                               ? Tokens.pillHover
                               : (freezeMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                        border.width: freezeBtn.active ? 1 : 0
                        border.color: Tokens.accentBlue

                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                        Row {
                            id: freezeRow
                            anchors.centerIn: parent
                            spacing: 6

                            MonoIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "pause"
                                size: 13
                                color: freezeBtn.active ? Tokens.accentBlue : Tokens.subtext1
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Freeze"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: freezeBtn.active ? Font.DemiBold : Font.Medium
                                color: freezeBtn.active ? Tokens.text : Tokens.subtext1
                            }
                        }

                        MouseArea {
                            id: freezeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (captureRootWrapper.freezeEnabled) {
                                    captureRootWrapper.freezeEnabled = false;
                                } else {
                                    captureRootWrapper.freezeEnabled = true;
                                    captureRootWrapper.hide();
                                    refreezeDelayTimer.restart();
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: captureRootWrapper.captureType !== "record"
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 24
                        color: Tokens.rimHighlight
                    }

                    // Recording Audio Source Toggles: System Audio + Microphone (visible in Record mode)
                    Row {
                        visible: captureRootWrapper.captureType === "record"
                        spacing: 4

                        Repeater {
                            model: [
                                {
                                    id: "sys",
                                    label: "Sys",
                                    onIcon: "volume-high",
                                    offIcon: "volume-mute",
                                    active: captureRootWrapper.recSystemAudio,
                                    tint: Tokens.accentBlue
                                },
                                {
                                    id: "mic",
                                    label: "Mic",
                                    onIcon: "mic",
                                    offIcon: "mic-off",
                                    active: captureRootWrapper.recMicAudio,
                                    tint: Tokens.accentMauve
                                }
                            ]

                            delegate: Rectangle {
                                id: audioToggleBtn
                                required property var modelData
                                readonly property bool isOn: !!audioToggleBtn.modelData.active
                                readonly property bool locked: captureRootWrapper.isRecording || captureRootWrapper.isPaused
                                implicitHeight: 34
                                implicitWidth: audioToggleRow.implicitWidth + Tokens.spaceMd
                                radius: 12
                                color: audioToggleBtn.isOn
                                       ? Tokens.pillHover
                                       : (audioToggleMouse.containsMouse ? Tokens.glassRecessed : "transparent")
                                border.width: audioToggleBtn.isOn ? 1 : 0
                                border.color: audioToggleBtn.modelData.tint
                                opacity: audioToggleBtn.locked ? 0.5 : 1.0

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                Row {
                                    id: audioToggleRow
                                    anchors.centerIn: parent
                                    spacing: 5

                                    MonoIcon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: audioToggleBtn.isOn ? audioToggleBtn.modelData.onIcon : audioToggleBtn.modelData.offIcon
                                        size: 14
                                        color: audioToggleBtn.isOn ? audioToggleBtn.modelData.tint : Tokens.subtext0
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: audioToggleBtn.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: audioToggleBtn.isOn ? Font.DemiBold : Font.Medium
                                        color: audioToggleBtn.isOn ? Tokens.text : Tokens.subtext1
                                    }
                                }

                                MouseArea {
                                    id: audioToggleMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: !audioToggleBtn.locked
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (audioToggleBtn.modelData.id === "sys") {
                                            captureRootWrapper.recSystemAudio = !captureRootWrapper.recSystemAudio;
                                        } else {
                                            captureRootWrapper.recMicAudio = !captureRootWrapper.recMicAudio;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: captureRootWrapper.captureType === "record"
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
                                          : (captureRootWrapper.captureType === "lens"
                                             ? Tokens.accentBlue
                                             : (captureRootWrapper.captureType === "ocr" ? Tokens.accentMauve : Tokens.text))
                            scale: shutterMouse.containsMouse ? 1.06 : 1.0

                            Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

                            Rectangle {
                                anchors.centerIn: parent
                                width: shutterOuter.recActive ? 16 : 32
                                height: shutterOuter.recActive ? 16 : 32
                                radius: shutterOuter.recActive ? 4 : 16
                                color: (shutterOuter.recActive || captureRootWrapper.captureType === "record")
                                       ? Tokens.red
                                       : (captureRootWrapper.captureType === "lens"
                                          ? Tokens.accentBlue
                                          : (captureRootWrapper.captureType === "ocr" ? Tokens.accentMauve : Tokens.text))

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
                                onClicked: {
                                    captureRootWrapper.hide();
                                    captureRootWrapper.resetSelection();
                                }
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
                        text: (captureRootWrapper.destMode === "clipboard"
                               ? "Recording to clipboard"
                               : "Starting recording") + " · " + captureRootWrapper.audioSummaryLabel + "…"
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
