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

    // Previous /proc/stat jiffies for accurate CPU delta calculation
    property real _prevTotal: 0
    property real _prevIdle: 0

    visible: widgets.configStore ? widgets.configStore.showDesktopWidgets : true
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 276
    implicitHeight: Math.max(1, stack.implicitHeight)

    anchors {
        top: true
        left: true
    }

    margins {
        top: Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceLg
        left: Tokens.spaceLg
    }

    // Completely click-through ambient desktop layer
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

                // Line 0: cpu user nice system idle iowait irq softirq steal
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

                // Lines 1 & 2: MemTotal: kB, MemAvailable: kB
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

                // Last line: nvidia-smi util, temp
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

        // Editorial Clock & Date Widget
        StyledRect {
            Layout.fillWidth: true
            implicitHeight: clockCol.implicitHeight + Tokens.spaceLg * 2
            variant: "bar"

            ColumnLayout {
                id: clockCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceXs

                Text {
                    text: Qt.formatDateTime(wallClock.date, "HH:mm")
                    font.family: Tokens.fontMono
                    font.pixelSize: 36
                    font.weight: Font.Bold
                    color: Tokens.text
                }

                RowLayout {
                    spacing: Tokens.spaceSm

                    Rectangle {
                        Layout.preferredWidth: 18
                        Layout.preferredHeight: 3
                        radius: 1.5
                        color: Tokens.accentMauve
                    }

                    Text {
                        text: Qt.formatDateTime(wallClock.date, "dddd · dd MMM")
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: Tokens.accentLavender
                    }
                }
            }
        }

        // Compact System Telemetry Widget
        StyledRect {
            Layout.fillWidth: true
            implicitHeight: telCol.implicitHeight + Tokens.spaceMd * 2
            variant: "bar"

            ColumnLayout {
                id: telCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceSm

                Text {
                    text: "SYSTEM TELEMETRY"
                    font.family: Tokens.fontMono
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: Tokens.subtext0
                }

                // CPU
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "󰻠  CPU"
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
                    spacing: 3

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "󰍛  RAM"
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

                // NVIDIA RTX 3050
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: widgets.gpuAvailable
                    spacing: 3

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "󰢮  RTX 3050"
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
