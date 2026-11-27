import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../themes"

Item {
    id: dotsRoot

    property int dotSize: 12
    property int dotSpacing: 6
    property bool isMaximized: false
    property bool mutedWhenIdle: false

    implicitWidth: dotsRow.implicitWidth
    implicitHeight: dotsRoot.dotSize + 4

    HoverHandler {
        id: groupHover
    }

    Row {
        id: dotsRow
        anchors.centerIn: parent
        spacing: dotsRoot.dotSpacing

        // Close (#FF5F56)
        Rectangle {
            width: dotsRoot.dotSize
            height: dotsRoot.dotSize
            radius: dotsRoot.dotSize / 2
            color: "#FF5F56"
            opacity: (!dotsRoot.mutedWhenIdle || groupHover.hovered) ? 1.0 : 0.85
            border.width: 1
            border.color: "#22000000"

            Text {
                anchors.centerIn: parent
                visible: groupHover.hovered
                text: "×"
                font.family: Tokens.fontSans
                font.pixelSize: Math.max(8, dotsRoot.dotSize - 2)
                font.weight: Font.Bold
                color: "#4a0000"
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: Qt.PointingHandCursor
                onClicked: Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.window.close()" : "killactive")
            }
        }

        // Minimize (#FFBD2E)
        Rectangle {
            width: dotsRoot.dotSize
            height: dotsRoot.dotSize
            radius: dotsRoot.dotSize / 2
            color: "#FFBD2E"
            opacity: (!dotsRoot.mutedWhenIdle || groupHover.hovered) ? 1.0 : 0.85
            border.width: 1
            border.color: "#22000000"

            Text {
                anchors.centerIn: parent
                visible: groupHover.hovered
                text: "−"
                font.family: Tokens.fontSans
                font.pixelSize: Math.max(8, dotsRoot.dotSize - 2)
                font.weight: Font.Bold
                color: "#523300"
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (Hyprland.usingLua) {
                        Hyprland.dispatch("hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"unset\" })");
                        Hyprland.dispatch("hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\" })");
                        Hyprland.dispatch("hl.dsp.window.move({ workspace = \"special:minimized\", silent = true })");
                    } else {
                        Hyprland.dispatch("fullscreen 0");
                        Hyprland.dispatch("movetoworkspacesilent special:minimized");
                    }
                }
            }
        }

        // Maximize / Restore (#27C93F)
        Rectangle {
            width: dotsRoot.dotSize
            height: dotsRoot.dotSize
            radius: dotsRoot.dotSize / 2
            color: "#27C93F"
            opacity: (!dotsRoot.mutedWhenIdle || groupHover.hovered) ? 1.0 : 0.85
            border.width: 1
            border.color: "#22000000"

            Text {
                anchors.centerIn: parent
                visible: groupHover.hovered
                text: dotsRoot.isMaximized ? "⤡" : "+"
                font.family: Tokens.fontSans
                font.pixelSize: Math.max(8, dotsRoot.dotSize - 2)
                font.weight: Font.Bold
                color: "#003d0c"
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: Qt.PointingHandCursor
                onClicked: Hyprland.dispatch(Hyprland.usingLua
                                             ? "hl.dsp.window.fullscreen({ mode = \"maximized\" })"
                                             : "fullscreen 1")
            }
        }
    }
}
