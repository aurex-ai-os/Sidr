pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Hyprland
import "../../themes"
import "../../components"

PanelWindow {
    id: dock

    readonly property var pinnedIds: ["kitty", "org.kde.dolphin", "firedragon"]
    readonly property var liveToplevels: Hyprland.toplevels ? Hyprland.toplevels.values : []

    function focusWindow(toplevel) {
        if (!toplevel) return;
        let addr = toplevel.address || "";
        if (addr !== "") {
            if (!addr.startsWith("0x")) {
                addr = "0x" + addr;
            }
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + addr + "\" })");
            } else {
                Hyprland.dispatch("focuswindow address:" + addr);
            }
        } else if (toplevel.wayland) {
            toplevel.wayland.activate();
        }
    }

    function lookupDesktopEntry(nameOrClass) {
        if (!nameOrClass || nameOrClass === "") return null;
        return DesktopEntries.byId(nameOrClass) || DesktopEntries.heuristicLookup(nameOrClass);
    }

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: Math.max(120, dockCard.implicitWidth)
    implicitHeight: 58

    anchors {
        bottom: true
    }

    margins {
        bottom: 8
    }

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "ai-native-shell-dock"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    StyledRect {
        id: dockCard
        anchors.centerIn: parent
        variant: "bar"
        implicitHeight: 52
        implicitWidth: dockRow.implicitWidth + Tokens.spaceMd * 2

        RowLayout {
            id: dockRow
            anchors.centerIn: parent
            spacing: Tokens.spaceSm

            // Pinned quick-launch apps
            Repeater {
                model: dock.pinnedIds

                delegate: Item {
                    id: pinSlot
                    required property string modelData
                    readonly property var entry: dock.lookupDesktopEntry(pinSlot.modelData)

                    implicitWidth: 38
                    implicitHeight: 42

                    StyledRect {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: pinMouse.containsMouse ? -3 : 0
                        width: 36
                        height: 36
                        variant: "pill"
                        hovered: pinMouse.containsMouse

                        Behavior on anchors.verticalCenterOffset {
                            NumberAnimation { duration: Tokens.animFast }
                        }

                        IconImage {
                            id: pinIcon
                            anchors.centerIn: parent
                            implicitSize: 24
                            asynchronous: false
                            source: (pinSlot.entry && pinSlot.entry.icon)
                                    ? Quickshell.iconPath(pinSlot.entry.icon, "application-x-executable")
                                    : Quickshell.iconPath(pinSlot.modelData, "application-x-executable")
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: pinIcon.status !== Image.Ready
                            text: "󰣆"
                            font.family: Tokens.fontMono
                            font.pixelSize: 18
                            color: Tokens.accentMauve
                        }
                    }

                    MouseArea {
                        id: pinMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (pinSlot.entry) {
                                pinSlot.entry.execute();
                            } else {
                                Quickshell.execDetached([pinSlot.modelData]);
                            }
                        }
                    }
                }
            }

            // Separator before live running windows
            Rectangle {
                visible: dock.liveToplevels.length > 0
                Layout.preferredWidth: 1
                Layout.preferredHeight: 26
                color: Tokens.rimSubtle
            }

            // Live Hyprland toplevel windows
            Repeater {
                model: dock.liveToplevels

                delegate: Item {
                    id: winSlot
                    required property var modelData
                    readonly property bool isFocused: winSlot.modelData && winSlot.modelData.activated
                    readonly property string winClass: {
                        if (!winSlot.modelData || !winSlot.modelData.lastIpcObject) return "";
                        return winSlot.modelData.lastIpcObject["class"] || "";
                    }
                    readonly property var entry: dock.lookupDesktopEntry(winSlot.winClass || (winSlot.modelData ? winSlot.modelData.title : ""))

                    implicitWidth: 38
                    implicitHeight: 42

                    StyledRect {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: winMouse.containsMouse ? 0 : 3
                        width: 36
                        height: 34
                        variant: winSlot.isFocused ? "focus" : "internal"
                        active: winSlot.isFocused
                        hovered: winMouse.containsMouse

                        Behavior on anchors.topMargin {
                            NumberAnimation { duration: Tokens.animFast }
                        }

                        IconImage {
                            id: winIcon
                            anchors.centerIn: parent
                            implicitSize: 22
                            asynchronous: false
                            source: (winSlot.entry && winSlot.entry.icon)
                                    ? Quickshell.iconPath(winSlot.entry.icon, "application-x-executable")
                                    : Quickshell.iconPath("application-x-executable", true)
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: winIcon.status !== Image.Ready
                            text: "󰖯"
                            font.family: Tokens.fontMono
                            font.pixelSize: 16
                            color: winSlot.isFocused ? Tokens.accentText : Tokens.text
                        }
                    }

                    // Non-color state cue: wide bar when focused, dot when running unfocused
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width: winSlot.isFocused ? 16 : 5
                        height: 3
                        radius: 1.5
                        color: winSlot.isFocused ? Tokens.accentMauve : Tokens.subtext0

                        Behavior on width {
                            NumberAnimation { duration: Tokens.animFast }
                        }
                    }

                    MouseArea {
                        id: winMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: dock.focusWindow(winSlot.modelData)
                    }
                }
            }
        }
    }
}
