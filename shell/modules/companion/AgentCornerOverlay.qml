pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../dock"

// Bottom-right non-intrusive HUD showing active computer-use execution & Emergency Stop
PanelWindow {
    id: cornerWin

    property bool runningAction: false
    property string toolLabel: ""
    property string statusNote: ""
    property string sidrBin: "sidr"

    visible: runningAction
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        bottom: true
        right: true
    }
    margins.bottom: 32
    margins.right: 24
    implicitWidth: Math.min(340, rowWrap.implicitWidth + 24)
    implicitHeight: 46

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-agent-corner-overlay"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Rectangle {
        anchors.fill: parent
        radius: 23
        color: Tokens.glassElevated
        border.width: 1
        border.color: Tokens.accentMauve

        RowLayout {
            id: rowWrap
            anchors.centerIn: parent
            spacing: 10

            AiBuddyAvatar {
                buddySize: 28
                companionSize: "cursor"
                stateName: "tool"
                toolName: cornerWin.toolLabel
            }

            ColumnLayout {
                spacing: 1
                Text {
                    text: cornerWin.toolLabel !== "" ? cornerWin.toolLabel : "Desktop Automation"
                    font.family: Tokens.fontMono
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }
                Text {
                    visible: cornerWin.statusNote !== ""
                    text: cornerWin.statusNote
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    color: Tokens.subtext0
                    elide: Text.ElideRight
                    Layout.maximumWidth: 165
                }
            }

            Rectangle {
                implicitWidth: stopLbl.implicitWidth + 12
                implicitHeight: 24
                radius: 12
                color: Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.22)
                border.width: 1
                border.color: Tokens.red
                Text {
                    id: stopLbl
                    anchors.centerIn: parent
                    text: "Stop"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: Tokens.red
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        cornerWin.runningAction = false;
                        Quickshell.execDetached([cornerWin.sidrBin, "stop", "--reason", "Stopped from AgentCornerOverlay"]);
                    }
                }
            }
        }
    }
}
