pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../themes"
import "../../components"

PanelWindow {
    id: overlay

    property var configStore: null
    property bool suppressed: false

    property bool hyprbarsLoaded: false
    property bool winValid: false
    property bool winFloating: false
    property int winFullscreen: 0
    property real winX: 0
    property real winY: 0
    property real winW: 0
    property real winH: 0

    readonly property bool enabledByCfg: overlay.configStore ? overlay.configStore.trafficLightsOverlayEnabled : true
    readonly property int topClearance: (overlay.configStore && overlay.configStore.barPosition === "bottom")
                                        ? 8
                                        : ((overlay.configStore ? overlay.configStore.panelHeight : Tokens.panelHeight) + Tokens.panelMarginTop + 6)
    readonly property bool shouldShow: overlay.enabledByCfg
                                       && !overlay.hyprbarsLoaded
                                       && !overlay.suppressed
                                       && overlay.winValid
                                       && overlay.winFloating
                                       && overlay.winFullscreen === 0
                                       && overlay.winW > 120
                                       && overlay.winH > 80

    function refreshActiveWindow() {
        if (!activeWinProc.running) {
            activeWinProc.running = true;
        }
    }

    Process {
        id: pluginCheckProc
        command: ["hyprctl", "plugins", "list"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                overlay.hyprbarsLoaded = text.toLowerCase().indexOf("hyprbars") >= 0;
            }
        }
    }

    Process {
        id: activeWinProc
        command: ["hyprctl", "activewindow", "-j"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text.trim();
                if (!raw || raw === "{}") {
                    overlay.winValid = false;
                    return;
                }
                try {
                    const obj = JSON.parse(raw);
                    if (!obj || !obj.address || !obj.at || !obj.size || obj.mapped === false || obj.hidden) {
                        overlay.winValid = false;
                        return;
                    }
                    overlay.winFloating = !!obj.floating;
                    overlay.winFullscreen = obj.fullscreen || 0;
                    overlay.winX = obj.at[0] || 0;
                    overlay.winY = obj.at[1] || 0;
                    overlay.winW = obj.size[0] || 0;
                    overlay.winH = obj.size[1] || 0;
                    overlay.winValid = true;
                } catch (e) {
                    overlay.winValid = false;
                }
            }
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            const n = event ? event.name : "";
            if (n === "activewindow" || n === "activewindowv2"
                || n === "movewindow" || n === "movewindowv2"
                || n === "resizewindow" || n === "changefloatingmode"
                || n === "fullscreen" || n === "openwindow"
                || n === "closewindow" || n === "workspace" || n === "workspacev2") {
                pollDebounce.restart();
            }
        }
    }

    Timer {
        id: pollDebounce
        interval: 25
        repeat: false
        onTriggered: overlay.refreshActiveWindow()
    }

    Timer {
        interval: 350
        running: overlay.enabledByCfg && !overlay.hyprbarsLoaded && !overlay.suppressed
        repeat: true
        triggeredOnStart: true
        onTriggered: overlay.refreshActiveWindow()
    }

    visible: overlay.shouldShow
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    mask: Region {
        item: trafficPill
    }

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "ai-native-shell-traffic-lights"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    StyledRect {
        id: trafficPill

        readonly property int monX: overlay.screen ? overlay.screen.x : 0
        readonly property int monY: overlay.screen ? overlay.screen.y : 0

        width: 58
        height: 22
        radius: 11
        variant: "bar"
        shadowEnabled: false
        color: Tokens.glassElevated
        x: Math.max(8, Math.min(overlay.width - width - 8, (overlay.winX - monX) + 10))
        y: Math.max(overlay.topClearance, Math.min(overlay.height - height - 8, (overlay.winY - monY) + 10))
        opacity: pillHover.hovered ? 0.98 : 0.78

        Behavior on opacity {
            NumberAnimation { duration: Tokens.animFast }
        }

        HoverHandler {
            id: pillHover
        }

        Row {
            anchors.centerIn: parent
            spacing: 6

            // Close (#FF5F56)
            Rectangle {
                width: 12
                height: 12
                radius: 6
                color: "#FF5F56"
                border.width: 1
                border.color: "#22000000"

                Text {
                    anchors.centerIn: parent
                    visible: pillHover.hovered
                    text: "×"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: "#4a0000"
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -2
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.window.close()" : "killactive")
                }
            }

            // Minimize (#FFBD2E)
            Rectangle {
                width: 12
                height: 12
                radius: 6
                color: "#FFBD2E"
                border.width: 1
                border.color: "#22000000"

                Text {
                    anchors.centerIn: parent
                    visible: pillHover.hovered
                    text: "−"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: "#523300"
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -2
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Quickshell.execDetached(["hyprctl", "dispatch", "movetoworkspacesilent", "special:minimized"])
                }
            }

            // Maximize (#27C93F)
            Rectangle {
                width: 12
                height: 12
                radius: 6
                color: "#27C93F"
                border.width: 1
                border.color: "#22000000"

                Text {
                    anchors.centerIn: parent
                    visible: pillHover.hovered
                    text: "+"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: "#003d0c"
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -2
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.window.fullscreen({ mode = 1 })" : "fullscreen 1")
                }
            }
        }
    }
}
