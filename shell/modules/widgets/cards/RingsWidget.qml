pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "../../../themes"
import "../../../components"

StyledRect {
    id: card

    variant: "popup"
    radius: 22
    implicitWidth: 316
    implicitHeight: 112

    property bool desktopCovered: false

    property int cpuPct: 0
    property int ramPct: 0
    property string ramText: "--"
    property int gpuPct: 0
    property int gpuTemp: 0
    property bool gpuAvailable: false
    property bool _hasNvidiaSmi: false

    property real _prevTotal: 0
    property real _prevIdle: 0

    function refreshCpuRam() {
        if (!cpuRamProc.running) {
            cpuRamProc.running = true;
        }
    }

    function refreshGpu() {
        if (card._hasNvidiaSmi && !gpuProc.running) {
            gpuProc.running = true;
        }
    }

    Component.onCompleted: {
        card.refreshCpuRam();
    }

    onDesktopCoveredChanged: {
        if (!card.desktopCovered && card.visible) {
            card.refreshCpuRam();
        }
    }

    // Ultra-light virtual procfs only (/proc/stat + /proc/meminfo) — zero GPU wakeup
    Process {
        id: cpuRamProc
        command: [
            "sh",
            "-c",
            "head -n1 /proc/stat; awk '/MemTotal|MemAvailable/ {print $1, $2}' /proc/meminfo"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").trim().split("\n");
                if (lines.length < 2) return;

                const cpuParts = lines[0].trim().split(/\s+/);
                if (cpuParts.length >= 5 && cpuParts[0] === "cpu") {
                    let total = 0;
                    for (let i = 1; i < cpuParts.length; i++) {
                        total += parseFloat(cpuParts[i]) || 0;
                    }
                    const idle = (parseFloat(cpuParts[4]) || 0) + (parseFloat(cpuParts[5]) || 0);
                    if (card._prevTotal > 0 && total > card._prevTotal) {
                        const dt = total - card._prevTotal;
                        const di = idle - card._prevIdle;
                        card.cpuPct = Math.max(0, Math.min(100, Math.round((1 - di / dt) * 100)));
                    }
                    card._prevTotal = total;
                    card._prevIdle = idle;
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
                    card.ramPct = Math.round((usedKb / memTotalKb) * 100);
                    card.ramText = (usedKb / 1048576).toFixed(1) + "G";
                }

                cpuRing.requestPaint();
                ramRing.requestPaint();
            }
        }
    }

    Process {
        id: nvidiaProbeProc
        command: ["sh", "-c", "command -v nvidia-smi >/dev/null 2>&1 && echo 1 || echo 0"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                card._hasNvidiaSmi = (text || "").trim() === "1";
                if (card._hasNvidiaSmi) card.refreshGpu();
            }
        }
    }

    // Separate low-frequency GPU telemetry ONLY when nvidia-smi exists and desktop is uncovered
    Process {
        id: gpuProc
        command: [
            "nvidia-smi",
            "--query-gpu=utilization.gpu,temperature.gpu",
            "--format=csv,noheader,nounits"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const gpuLine = (text || "").trim().split("\n")[0] || "";
                const gpuParts = gpuLine.split(",");
                if (gpuParts.length >= 2 && gpuParts[0].trim() !== "") {
                    const u = parseFloat(gpuParts[0]);
                    const t = parseFloat(gpuParts[1]);
                    if (!isNaN(u) && !isNaN(t)) {
                        card.gpuAvailable = true;
                        card.gpuPct = Math.max(0, Math.min(100, Math.round(u)));
                        card.gpuTemp = Math.round(t);
                        gpuRing.requestPaint();
                    }
                }
            }
        }
    }

    Timer {
        interval: 4000
        running: card.visible && !card.desktopCovered
        repeat: true
        onTriggered: card.refreshCpuRam()
    }

    Timer {
        interval: 20000
        running: card._hasNvidiaSmi && card.visible && !card.desktopCovered
        repeat: true
        onTriggered: card.refreshGpu()
    }

    component RingGauge: Item {
        id: gauge
        property string label: ""
        property string valueText: ""
        property real pct: 0
        property color ringColor: Tokens.accentBlue
        property string iconName: "cpu"

        function requestPaint() {
            ringCanvas.requestPaint();
        }

        implicitWidth: 88
        implicitHeight: 88

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 4

            Item {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 56
                Layout.preferredHeight: 56

                Canvas {
                    id: ringCanvas
                    anchors.fill: parent

                    property real animPct: gauge.pct
                    Behavior on animPct {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
                    }
                    onAnimPctChanged: requestPaint()

                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        const cx = width / 2;
                        const cy = height / 2;
                        const r = 22;
                        const start = -Math.PI / 2;
                        const end = start + (Math.PI * 2 * Math.max(0.03, Math.min(1.0, animPct / 100.0)));

                        ctx.strokeStyle = Qt.rgba(gauge.ringColor.r, gauge.ringColor.g, gauge.ringColor.b, 0.20);
                        ctx.lineWidth = 5.5;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        ctx.arc(cx, cy, r, 0, Math.PI * 2);
                        ctx.stroke();

                        ctx.strokeStyle = gauge.ringColor;
                        ctx.lineWidth = 5.5;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        ctx.arc(cx, cy, r, start, end);
                        ctx.stroke();
                    }
                }

                MonoIcon {
                    anchors.centerIn: parent
                    name: gauge.iconName
                    size: 16
                    color: gauge.ringColor
                }
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: gauge.label + " " + gauge.valueText
                color: Tokens.text
                font.family: Tokens.fontSans
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 6

        RingGauge {
            id: cpuRing
            Layout.fillWidth: true
            label: "CPU"
            valueText: card.cpuPct + "%"
            pct: card.cpuPct
            ringColor: Tokens.accentBlue
            iconName: "cpu"
        }

        RingGauge {
            id: ramRing
            Layout.fillWidth: true
            label: "RAM"
            valueText: card.ramPct + "%"
            pct: card.ramPct
            ringColor: Tokens.accentMauve
            iconName: "ram"
        }

        RingGauge {
            id: gpuRing
            Layout.fillWidth: true
            label: "GPU"
            valueText: card.gpuAvailable ? (card.gpuPct + "% " + card.gpuTemp + "°") : "--"
            pct: card.gpuAvailable ? card.gpuPct : 0
            ringColor: card.gpuTemp >= 78 ? Tokens.red : Tokens.green
            iconName: "gpu"
        }
    }
}
