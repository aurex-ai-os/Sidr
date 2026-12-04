pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"

Scope {
    id: overlayScope

    property bool dragging: false
    property point startPosition: Qt.point(0, 0)
    property rect selectionRect: Qt.rect(0, 0, 0, 0)

    function start(x, y) {
        overlayScope.startPosition = Qt.point(x, y);
        overlayScope.selectionRect = Qt.rect(x, y, 0, 0);
        overlayScope.dragging = true;
    }

    function update(x, y) {
        if (!overlayScope.dragging) return;
        const left = Math.min(overlayScope.startPosition.x, x);
        const top = Math.min(overlayScope.startPosition.y, y);
        overlayScope.selectionRect = Qt.rect(
            left,
            top,
            Math.abs(x - overlayScope.startPosition.x),
            Math.abs(y - overlayScope.startPosition.y)
        );
    }

    function stop() {
        overlayScope.dragging = false;
    }

    IpcHandler {
        target: "dragOverlay"

        function start(x: real, y: real): void {
            overlayScope.start(x, y);
        }

        function update(x: real, y: real): void {
            overlayScope.update(x, y);
        }

        function stop(): void {
            overlayScope.stop();
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property ShellScreen modelData
            screen: modelData

            readonly property real screenX: modelData ? modelData.x : 0
            readonly property real screenY: modelData ? modelData.y : 0
            readonly property real localX: overlayScope.selectionRect.x - win.screenX
            readonly property real localY: overlayScope.selectionRect.y - win.screenY
            readonly property bool intersectsScreen: overlayScope.dragging
                && overlayScope.selectionRect.width > 1
                && overlayScope.selectionRect.height > 1
                && (win.localX + overlayScope.selectionRect.width) > 0
                && win.localX < win.width
                && (win.localY + overlayScope.selectionRect.height) > 0
                && win.localY < win.height

            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            visible: overlayScope.dragging

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "ai-native-shell-drag-overlay"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            mask: Region {}

            Rectangle {
                visible: win.intersectsScreen
                x: win.localX
                y: win.localY
                width: overlayScope.selectionRect.width
                height: overlayScope.selectionRect.height
                radius: Tokens.radiusMd
                color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.22)
                border.width: 2
                border.color: Tokens.accentMauve

                Rectangle {
                    visible: parent.width > 64 && parent.height > 28
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 6
                    implicitHeight: 20
                    implicitWidth: dimTxt.implicitWidth + 10
                    radius: 6
                    color: Qt.rgba(0, 0, 0, 0.65)

                    Text {
                        id: dimTxt
                        anchors.centerIn: parent
                        text: Math.round(parent.parent.width) + " × " + Math.round(parent.parent.height)
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Tokens.text
                    }
                }
            }
        }
    }
}
