pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"

PanelWindow {
    id: widgets

    property var configStore: null

    property int cpuPct: 0
    property int ramPct: 0
    property string ramText: "-- / -- GiB"
    property int gpuPct: 0
    property int gpuTemp: 0
    property bool gpuAvailable: false

    property real _prevTotal: 0
    property real _prevIdle: 0

    visible: widgets.configStore ? widgets.configStore.showDesktopWidgets : true
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 304
    implicitHeight: Math.max(1, stack.implicitHeight)

    anchors {
        top: true
        left: true
    }

    // Explicit safe viewport margins to prevent any edge clipping
    margins {
        top: 68
        left: 28
    }

    mask: Region {}

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "ai-native-shell-desktop-widgets"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    SystemClock {
        id: wallClock
        precision: SystemClock.Minutes
    }

    Process {
        id: telemetryProc
        command: [
            "sh",
            "-c",
            "head -n1 /proc/stat; awk '/MemTotal|MemAvailable/ {print $1, $2}' /proc/meminfo; nvidia-smi --query-gpu=utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>/dev/null || echo 'NA,NA'"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                if (lines.length < 3) return;

                const cpuParts = lines[0].trim().split(/\s+/);
                if (cpuParts.length >= 5 && cpuParts[0] === "cpu") {
                    let total = 0;
                    for (let i = 1; i < cpuParts.length; i++) {
                        total += parseFloat(cpuParts[i]) || 0;
                    }
                    const idle = (parseFloat(cpuParts[4]) || 0) + (parseFloat(cpuParts[5]) || 0);
                    if (widgets._prevTotal > 0 && total > widgets._prevTotal) {
                        const dt = total - widgets._prevTotal;
                        const di = idle - widgets._prevIdle;
                        widgets.cpuPct = Math.max(0, Math.min(100, Math.round((1 - di / dt) * 100)));
                    }
                    widgets._prevTotal = total;
                    widgets._prevIdle = idle;
                }

                let memTotalKb = 0;
                let memAvailKb = 0;
                for (let j = 1; j < lines.length; j++) {
                    const line = lines[j];
                    if (line.startsWith("MemTotal:")) {
                        memTotalKb = parseFloat(line.split(/\s+/)[1]) || 0;
                    } else if (line.startsWith("MemAvailable:")) {
                        memAvailKb = parseFloat(line.split(/\s+/)[1]) || 0;
                    }
                }
                if (memTotalKb > 0) {
                    const usedKb = Math.max(0, memTotalKb - memAvailKb);
                    widgets.ramPct = Math.round((usedKb / memTotalKb) * 100);
                    const usedGib = (usedKb / 1048576).toFixed(1);
                    const totalGib = (memTotalKb / 1048576).toFixed(0);
                    widgets.ramText = usedGib + " / " + totalGib + " GiB";
                }

                const gpuLine = lines[lines.length - 1].trim();
                const gpuParts = gpuLine.split(",");
                if (gpuParts.length >= 2 && gpuParts[0].trim() !== "NA") {
                    const u = parseFloat(gpuParts[0]);
                    const t = parseFloat(gpuParts[1]);
                    if (!isNaN(u) && !isNaN(t)) {
                        widgets.gpuAvailable = true;
                        widgets.gpuPct = Math.max(0, Math.min(100, Math.round(u)));
                        widgets.gpuTemp = Math.round(t);
                    }
                }
            }
        }
    }

    Timer {
        interval: 3000
        running: widgets.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!telemetryProc.running) {
                telemetryProc.running = true;
            }
        }
    }

    ColumnLayout {
        id: stack
        width: widgets.implicitWidth
        spacing: Tokens.spaceMd

        // Ryoku Editorial Clock & Theme Plate
        StyledRect {
            Layout.fillWidth: true
            implicitHeight: clockCol.implicitHeight + Tokens.spaceLg * 2
            variant: "bar"

            ColumnLayout {
                id: clockCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceSm

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        text: Qt.formatDateTime(wallClock.date, "HH:mm")
                        font.family: Tokens.fontSans
                        font.pixelSize: 42
                        font.weight: Font.DemiBold
                        font.letterSpacing: -1.0
                        color: Tokens.text
                    }

                    Item { Layout.fillWidth: true }

                    StyledRect {
                        variant: "pill"
                        implicitHeight: 22
                        implicitWidth: themeBadge.implicitWidth + Tokens.spaceMd
                        Layout.alignment: Qt.AlignTop

                        Text {
                            id: themeBadge
                            anchors.centerIn: parent
                            text: Tokens.themeDisplayName
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: Tokens.accentMauve
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Rectangle {
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 3
                        radius: 1.5
                        color: Tokens.accentMauve
                    }

                    Text {
                        text: Qt.formatDateTime(wallClock.date, "dddd · dd MMMM")
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: Tokens.accentLavender
                    }
                }
            }
        }

        // Sleek Telemetry Card (dedicated monospace icons prevent font-fallback clipping)
        StyledRect {
            Layout.fillWidth: true
            implicitHeight: telCol.implicitHeight + Tokens.spaceLg * 2
            variant: "bar"

            ColumnLayout {
                id: telCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceSm

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: "SYSTEM TELEMETRY"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.letterSpacing: 0.8
                        color: Tokens.subtext0
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: "LIVE · 3s"
                        font.family: Tokens.fontMono
                        font.pixelSize: 9
                        color: Tokens.overlay0
                    }
                }

                // CPU
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs

                        Text {
                            text: "󰻠"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.accentBlue
                        }
                        Text {
                            text: "CPU"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: widgets.cpuPct + "%"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
                            color: Tokens.accentBlue
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 5
                        radius: Tokens.radiusPill
                        color: Tokens.surface0

                        Rectangle {
                            height: parent.height
                            width: (widgets.cpuPct / 100.0) * parent.width
                            radius: Tokens.radiusPill
                            color: Tokens.accentBlue
                            Behavior on width { NumberAnimation { duration: Tokens.animNormal } }
                        }
                    }
                }

                // RAM
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs

                        Text {
                            text: "󰍛"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.teal
                        }
                        Text {
                            text: "RAM"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: widgets.ramText + " (" + widgets.ramPct + "%)"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
                            color: Tokens.teal
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 5
                        radius: Tokens.radiusPill
                        color: Tokens.surface0

                        Rectangle {
                            height: parent.height
                            width: (widgets.ramPct / 100.0) * parent.width
                            radius: Tokens.radiusPill
                            color: Tokens.teal
                            Behavior on width { NumberAnimation { duration: Tokens.animNormal } }
                        }
                    }
                }

                // RTX 3050 GPU
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: widgets.gpuAvailable
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs

                        Text {
                            text: "󰢮"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeSm
                            color: widgets.gpuTemp >= 78 ? Tokens.red : Tokens.accentMauve
                        }
                        Text {
                            text: "RTX 3050"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: widgets.gpuPct + "% · " + widgets.gpuTemp + "°C"
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
                            color: widgets.gpuTemp >= 78 ? Tokens.red : Tokens.accentMauve
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 5
                        radius: Tokens.radiusPill
                        color: Tokens.surface0

                        Rectangle {
                            height: parent.height
                            width: (widgets.gpuPct / 100.0) * parent.width
                            radius: Tokens.radiusPill
                            color: widgets.gpuTemp >= 78 ? Tokens.red : Tokens.accentMauve
                            Behavior on width { NumberAnimation { duration: Tokens.animNormal } }
                        }
                    }
                }
            }
        }
    }
}
