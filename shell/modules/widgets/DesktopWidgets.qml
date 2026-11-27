pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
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
    implicitWidth: 276
    implicitHeight: Math.max(1, stack.implicitHeight + 12)

    anchors {
        top: true
        left: true
    }

    // Explicit safe viewport margins to prevent any edge clipping
    margins {
        top: 64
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

        // Borderless Editorial Clock & Date (harmonized with wallpaper)
        Item {
            Layout.fillWidth: true
            implicitHeight: clockCol.implicitHeight

            MultiEffect {
                anchors.fill: clockCol
                source: clockCol
                visible: !Tokens.reducedMotion
                z: -1
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: Tokens.shadowColor
                shadowOpacity: 0.45
                shadowBlur: 0.4
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 2
            }

            ColumnLayout {
                id: clockCol
                width: parent.width
                spacing: 2
                visible: Tokens.reducedMotion

                Text {
                    text: Qt.formatDateTime(wallClock.date, "HH:mm")
                    font.family: Tokens.fontSans
                    font.pixelSize: 48
                    font.weight: Font.Light
                    font.letterSpacing: -1.5
                    color: Tokens.text
                }

                RowLayout {
                    spacing: Tokens.spaceSm

                    Rectangle {
                        Layout.preferredWidth: 6
                        Layout.preferredHeight: 6
                        radius: 3
                        color: Tokens.accentMauve
                        opacity: 0.85
                    }

                    Text {
                        text: Qt.formatDateTime(wallClock.date, "dddd, dd MMMM")
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeMd
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                    }
                }
            }
        }

        // Minimalist Frosted System Telemetry Pill (monochrome + soft accent)
        StyledRect {
            Layout.fillWidth: true
            implicitHeight: telCol.implicitHeight + Tokens.spaceMd * 2
            variant: "bar"
            radius: 16

            ColumnLayout {
                id: telCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceSm

                // CPU
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        text: "󰻠"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeSm
                        color: Tokens.subtext1
                    }
                    Text {
                        text: "CPU"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                        Layout.preferredWidth: 36
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 4
                        radius: Tokens.radiusPill
                        color: Tokens.glassRecessed

                        Rectangle {
                            height: parent.height
                            width: (widgets.cpuPct / 100.0) * parent.width
                            radius: Tokens.radiusPill
                            color: Tokens.accentLavender
                            Behavior on width { NumberAnimation { duration: Tokens.animNormal } }
                        }
                    }
                    Text {
                        text: widgets.cpuPct + "%"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        color: Tokens.text
                        horizontalAlignment: Text.AlignRight
                        Layout.preferredWidth: 34
                    }
                }

                // RAM
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        text: "󰍛"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeSm
                        color: Tokens.subtext1
                    }
                    Text {
                        text: "RAM"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                        Layout.preferredWidth: 36
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 4
                        radius: Tokens.radiusPill
                        color: Tokens.glassRecessed

                        Rectangle {
                            height: parent.height
                            width: (widgets.ramPct / 100.0) * parent.width
                            radius: Tokens.radiusPill
                            color: Tokens.accentMauve
                            Behavior on width { NumberAnimation { duration: Tokens.animNormal } }
                        }
                    }
                    Text {
                        text: widgets.ramPct + "%"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        color: Tokens.text
                        horizontalAlignment: Text.AlignRight
                        Layout.preferredWidth: 34
                    }
                }

                // RTX 3050 GPU
                RowLayout {
                    Layout.fillWidth: true
                    visible: widgets.gpuAvailable
                    spacing: Tokens.spaceSm

                    Text {
                        text: "󰢮"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeSm
                        color: widgets.gpuTemp >= 78 ? Tokens.red : Tokens.subtext1
                    }
                    Text {
                        text: "GPU"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                        Layout.preferredWidth: 36
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 4
                        radius: Tokens.radiusPill
                        color: Tokens.glassRecessed

                        Rectangle {
                            height: parent.height
                            width: (widgets.gpuPct / 100.0) * parent.width
                            radius: Tokens.radiusPill
                            color: widgets.gpuTemp >= 78 ? Tokens.red : Tokens.accentLavender
                            Behavior on width { NumberAnimation { duration: Tokens.animNormal } }
                        }
                    }
                    Text {
                        text: widgets.gpuTemp + "°C"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        color: widgets.gpuTemp >= 78 ? Tokens.red : Tokens.text
                        horizontalAlignment: Text.AlignRight
                        Layout.preferredWidth: 34
                    }
                }
            }
        }
    }
}
