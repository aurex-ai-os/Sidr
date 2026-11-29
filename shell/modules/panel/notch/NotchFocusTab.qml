pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../themes"
import "../../../components"

ColumnLayout {
    id: root

    property bool timerRunning: false
    property bool timerPaused: false
    property int remainingSecs: 1500
    property int totalSecs: 1500
    property string presetLabel: "Focus"
    property bool autoCycleRounds: true

    signal selectPresetRequested(string label, int secs)
    signal adjustMinutesRequested(int deltaMins)
    signal toggleStartPauseRequested()
    signal resetRequested()
    signal toggleAutoCycleRequested()

    readonly property real fraction: root.totalSecs > 0
                                     ? Math.max(0.0, Math.min(1.0, root.remainingSecs / root.totalSecs))
                                     : 0.0
    readonly property color ringColor: root.presetLabel === "Focus" ? Tokens.accentMauve : Tokens.green

    function formatClock(secs) {
        const s = Math.max(0, Math.floor(secs));
        const m = Math.floor(s / 60);
        const rem = s % 60;
        return (m < 10 ? "0" + m : "" + m) + ":" + (rem < 10 ? "0" + rem : "" + rem);
    }

    onFractionChanged: timerCanvas.requestPaint()
    onRingColorChanged: timerCanvas.requestPaint()

    spacing: Tokens.spaceSm

    // Preset chips & minute adjustments
    RowLayout {
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: [
                { label: "Focus", secs: 1500, text: "25m Focus" },
                { label: "Break", secs: 300,  text: "5m Break" },
                { label: "Long Break", secs: 900, text: "15m Break" }
            ]

            delegate: StyledRect {
                id: presetChip
                required property var modelData
                readonly property bool selected: root.presetLabel === presetChip.modelData.label && root.totalSecs === presetChip.modelData.secs
                Layout.fillWidth: true
                variant: presetChip.selected ? "focus" : "internal"
                hovered: chipMouse.containsMouse
                implicitHeight: 28
                radius: 10

                Text {
                    anchors.centerIn: parent
                    text: presetChip.modelData.text
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                    color: presetChip.selected ? Tokens.accentText : Tokens.text
                }

                MouseArea {
                    id: chipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selectPresetRequested(presetChip.modelData.label, presetChip.modelData.secs)
                }
            }
        }
    }

    // Countdown Ring Card
    StyledRect {
        Layout.fillWidth: true
        implicitHeight: 146
        variant: "internal"
        radius: 14

        RowLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 16

            Item {
                Layout.preferredWidth: 110
                Layout.preferredHeight: 110
                Layout.alignment: Qt.AlignVCenter

                Canvas {
                    id: timerCanvas
                    anchors.fill: parent

                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        const cx = width / 2;
                        const cy = height / 2;
                        const r = 46;
                        const start = -Math.PI / 2;
                        const end = start + Math.PI * 2 * root.fraction;

                        ctx.strokeStyle = Qt.rgba(root.ringColor.r, root.ringColor.g, root.ringColor.b, 0.18);
                        ctx.lineWidth = 7;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        ctx.arc(cx, cy, r, 0, Math.PI * 2);
                        ctx.stroke();

                        if (root.fraction > 0.005) {
                            ctx.strokeStyle = root.ringColor;
                            ctx.lineWidth = 7;
                            ctx.lineCap = "round";
                            ctx.beginPath();
                            ctx.arc(cx, cy, r, start, end);
                            ctx.stroke();
                        }
                    }
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 1

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.formatClock(root.remainingSecs)
                        font.family: Tokens.fontSans
                        font.pixelSize: 22
                        font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                        color: Tokens.text
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.timerRunning ? "Running" : (root.timerPaused ? "Paused" : root.presetLabel)
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: root.timerRunning ? root.ringColor : Tokens.subtext0
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    StyledRect {
                        Layout.fillWidth: true
                        variant: "pill"
                        hovered: minusMouse.containsMouse
                        implicitHeight: 28
                        radius: 9

                        Text {
                            anchors.centerIn: parent
                            text: "−1m"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            color: Tokens.text
                        }

                        MouseArea {
                            id: minusMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.adjustMinutesRequested(-1)
                        }
                    }

                    StyledRect {
                        Layout.fillWidth: true
                        variant: "pill"
                        hovered: plusMouse.containsMouse
                        implicitHeight: 28
                        radius: 9

                        Text {
                            anchors.centerIn: parent
                            text: "+1m"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            color: Tokens.text
                        }

                        MouseArea {
                            id: plusMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.adjustMinutesRequested(1)
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    StyledRect {
                        Layout.fillWidth: true
                        variant: "focus"
                        hovered: startPauseMouse.containsMouse
                        implicitHeight: 34
                        radius: 10

                        Text {
                            anchors.centerIn: parent
                            text: root.timerRunning ? "Pause" : (root.timerPaused ? "Resume" : "Start")
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.DemiBold
                            color: Tokens.accentText
                        }

                        MouseArea {
                            id: startPauseMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleStartPauseRequested()
                        }
                    }

                    StyledRect {
                        Layout.preferredWidth: resetLabel.implicitWidth + 20
                        variant: "pill"
                        hovered: resetMouse.containsMouse
                        implicitHeight: 34
                        radius: 10

                        Text {
                            id: resetLabel
                            anchors.centerIn: parent
                            text: "Reset"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            id: resetMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.resetRequested()
                        }
                    }
                }

                StyledRect {
                    Layout.fillWidth: true
                    variant: root.autoCycleRounds ? "pill" : "bar"
                    hovered: autoLoopMouse.containsMouse
                    implicitHeight: 26
                    radius: 8
                    border.width: 1
                    border.color: root.autoCycleRounds ? Tokens.accentMauve : Tokens.rimHighlight

                    Text {
                        anchors.centerIn: parent
                        text: root.autoCycleRounds ? "Auto-Loop Rounds: On (Chime Every Round)" : "Auto-Loop Rounds: Off"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.Medium
                        color: root.autoCycleRounds ? Tokens.accentMauve : Tokens.subtext0
                    }

                    MouseArea {
                        id: autoLoopMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleAutoCycleRequested()
                    }
                }
            }
        }
    }
}
