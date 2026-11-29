pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../themes"
import "./cards"

PanelWindow {
    id: widgets

    property var configStore: null
    property bool hasActiveWindow: false

    readonly property string pos: widgets.configStore ? widgets.configStore.desktopClockPosition : "top-left"
    readonly property string timeFmt: widgets.configStore ? widgets.configStore.clockFormat : "HH:mm"
    readonly property bool clockEnabled: widgets.configStore ? widgets.configStore.widgetClockEnabled : true
    readonly property bool mediaEnabled: widgets.configStore ? widgets.configStore.widgetMediaEnabled : true
    readonly property bool weatherEnabled: widgets.configStore ? widgets.configStore.widgetWeatherEnabled : true
    readonly property bool scratchpadEnabled: widgets.configStore ? widgets.configStore.widgetScratchpadEnabled : true
    readonly property bool ringsEnabled: widgets.configStore ? widgets.configStore.widgetRingsEnabled : true
    readonly property bool anyCardEnabled: widgets.clockEnabled || widgets.mediaEnabled || widgets.weatherEnabled || widgets.scratchpadEnabled || widgets.ringsEnabled
    readonly property real targetDimOpacity: (widgets.hasActiveWindow && !stackHover.hovered) ? 0.78 : 1.0

    visible: (widgets.configStore ? widgets.configStore.showDesktopWidgets : true) && widgets.anyCardEnabled
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 340
    implicitHeight: Math.max(1, widgetColumn.implicitHeight + 24)

    anchors {
        top: true
        left: widgets.pos === "top-left"
        right: widgets.pos === "top-right"
    }

    margins {
        top: 54
        left: widgets.pos === "top-left" ? 20 : 0
        right: widgets.pos === "top-right" ? 20 : 0
    }

    mask: Region {
        item: widgetColumn
    }

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "ai-native-shell-desktop-widgets"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    function checkActiveWorkspaceWindows() {
        if (!windowCheckProc.running) {
            windowCheckProc.running = true;
        }
    }

    Component.onCompleted: widgets.checkActiveWorkspaceWindows()

    Process {
        id: windowCheckProc
        command: [
            "sh",
            "-c",
            "ws=$(hyprctl -j activeworkspace 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get(\"id\", \"\"))' 2>/dev/null); hyprctl -j clients 2>/dev/null | python3 -c 'import json,sys; ws=sys.argv[1]; cs=json.load(sys.stdin); print(\"1\" if any(c.get(\"mapped\") and not c.get(\"hidden\") and str(c.get(\"workspace\",{}).get(\"id\",\"\"))==ws and not str(c.get(\"workspace\",{}).get(\"name\",\"\")).startswith(\"special:minimized\") for c in cs) else \"0\")' \"$ws\" 2>/dev/null || echo 0"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                widgets.hasActiveWindow = (text || "").trim() === "1";
            }
        }
    }

    Timer {
        id: checkDebounce
        interval: 80
        repeat: false
        onTriggered: widgets.checkActiveWorkspaceWindows()
    }

    Connections {
        target: Hyprland
        ignoreUnknownSignals: true

        function onRawEvent(event) {
            const n = event ? String(event.name || "") : "";
            if (n.indexOf("window") >= 0 || n.indexOf("workspace") >= 0 || n.indexOf("special") >= 0 || n === "focusedmon") {
                checkDebounce.restart();
            }
        }
    }

    SystemClock {
        id: desktopClock
        precision: SystemClock.Minutes
    }

    ColumnLayout {
        id: widgetColumn
        x: 12
        y: 8
        width: 316
        spacing: 10
        opacity: widgets.targetDimOpacity

        Behavior on opacity {
            enabled: !Tokens.reducedMotion
            NumberAnimation {
                duration: Tokens.animNormal
                easing.type: Easing.OutCubic
            }
        }

        HoverHandler {
            id: stackHover
        }

        // 1. Borderless editorial desktop clock overlay
        Item {
            id: clockBox
            visible: widgets.clockEnabled
            Layout.fillWidth: true
            implicitHeight: clockCol.implicitHeight

            ColumnLayout {
                id: clockCol
                width: parent.width
                spacing: 0
                visible: Tokens.reducedMotion

                Text {
                    id: timeLabel
                    Layout.alignment: widgets.pos === "top-right" ? Qt.AlignRight : (widgets.pos === "top-left" ? Qt.AlignLeft : Qt.AlignHCenter)
                    text: Qt.formatDateTime(desktopClock.date, widgets.timeFmt)
                    color: Tokens.text
                    opacity: 0.90
                    font.family: Tokens.fontSans
                    font.pixelSize: 58
                    font.weight: Font.Bold
                    font.letterSpacing: -1.5
                }

                Text {
                    id: dateLabel
                    Layout.alignment: widgets.pos === "top-right" ? Qt.AlignRight : (widgets.pos === "top-left" ? Qt.AlignLeft : Qt.AlignHCenter)
                    text: Qt.formatDateTime(desktopClock.date, "dddd, d MMMM")
                    color: Tokens.subtext1
                    opacity: 0.85
                    font.family: Tokens.fontSans
                    font.pixelSize: 15
                    font.weight: Font.Medium
                }
            }

            MultiEffect {
                anchors.fill: clockCol
                source: clockCol
                visible: !Tokens.reducedMotion
                shadowEnabled: true
                shadowColor: "#b0000000"
                shadowBlur: 0.45
                shadowOpacity: 0.55
                shadowVerticalOffset: 2
            }
        }

        // 2. Brush-Script Media Player & Album Art Card
        BrushMediaWidget {
            visible: widgets.mediaEnabled
            Layout.fillWidth: true
        }

        // 3. Jaipur Live Weather Card
        WeatherWidget {
            visible: widgets.weatherEnabled
            Layout.fillWidth: true
        }

        // 4. Quick Scratchpad & Focus Card
        ScratchpadWidget {
            visible: widgets.scratchpadEnabled
            Layout.fillWidth: true
        }

        // 5. Apple-Watch-Style Hardware Rings Trio
        RingsWidget {
            visible: widgets.ringsEnabled
            Layout.fillWidth: true
        }
    }
}
