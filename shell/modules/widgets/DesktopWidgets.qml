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
    readonly property bool scratchpadFocused: scratchpadCard.editorActiveFocus
    readonly property real targetDimOpacity: (widgets.hasActiveWindow && !stackHover.hovered && !widgets.scratchpadFocused) ? 0.78 : 1.0

    visible: (widgets.configStore ? widgets.configStore.showDesktopWidgets : true) && widgets.anyCardEnabled
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // Normal state: click-through everywhere except widgetColumn.
    // While typing in Scratchpad: expand mask over bare wallpaper so any wallpaper click immediately blurs & hides the cursor.
    mask: Region {
        item: widgets.scratchpadFocused ? wallpaperDismissArea : widgetColumn
    }

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "ai-native-shell-desktop-widgets"
    WlrLayershell.keyboardFocus: widgets.scratchpadFocused ? WlrKeyboardFocus.OnDemand : (widgets.scratchpadEnabled ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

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
                if (n === "activewindow" || n === "activewindowv2" || n === "workspace" || n === "workspacev2") {
                    scratchpadCard.clearFocus();
                }
                checkDebounce.restart();
            }
        }
    }

    SystemClock {
        id: desktopClock
        precision: SystemClock.Minutes
    }

    // Invisible wallpaper backdrop active in Region ONLY while scratchpad has keyboard focus
    MouseArea {
        id: wallpaperDismissArea
        anchors.fill: parent
        z: 0
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: scratchpadCard.clearFocus()
    }

    ColumnLayout {
        id: widgetColumn
        z: 1
        y: 54
        x: {
            const availW = widgets.width > 0 ? widgets.width : 1920;
            if (widgets.pos === "top-right") return Math.max(20, availW - 316 - 32);
            if (widgets.pos === "top-center") return Math.round((availW - 316) / 2);
            return 32;
        }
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
                    font.features: ({ "tnum": 1 })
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
            desktopCovered: widgets.hasActiveWindow
            Layout.fillWidth: true
        }

        // 3. Live Weather Card
        WeatherWidget {
            visible: widgets.weatherEnabled
            configStore: widgets.configStore
            Layout.fillWidth: true
        }

        // 4. Quick Scratchpad & Focus Card
        ScratchpadWidget {
            id: scratchpadCard
            visible: widgets.scratchpadEnabled
            Layout.fillWidth: true
        }

        // 5. Apple-Watch-Style Hardware Rings Trio
        RingsWidget {
            visible: widgets.ringsEnabled
            desktopCovered: widgets.hasActiveWindow
            Layout.fillWidth: true
        }
    }
}
