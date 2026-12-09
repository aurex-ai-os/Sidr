pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import "../../../themes"
import "../../../components"
import "../../dock"

RowLayout {
    id: root

    property bool tabActive: false
    property string displayName: "User"
    property bool confirmEnabled: true

    signal lockClicked()
    signal actionTriggered()

    property string hoveredAction: "" // "" | "lock" | "logout" | "shutdown" | "reboot"
    property string pendingAction: "" // "" | "logout" | "shutdown" | "reboot"

    readonly property string effectiveFocusAction: root.pendingAction !== "" ? root.pendingAction : root.hoveredAction

    readonly property string buddyState: {
        const act = root.effectiveFocusAction;
        if (act === "lock") return "done";
        if (act === "logout") return "question";
        if (act === "reboot") return "approval";
        if (act === "shutdown") return "error";
        return "idle";
    }

    readonly property string statusHeading: {
        if (root.pendingAction === "logout") return "Confirm Log Out?";
        if (root.pendingAction === "shutdown") return "Confirm Shut Down?";
        if (root.pendingAction === "reboot") return "Confirm Restart?";
        if (root.hoveredAction === "lock") return "Lock Desktop";
        if (root.hoveredAction === "logout") return "End Session";
        if (root.hoveredAction === "shutdown") return "Power Off";
        if (root.hoveredAction === "reboot") return "Restart System";
        return "See you soon, " + root.displayName;
    }

    readonly property string statusSubtitle: {
        if (root.pendingAction !== "") return "Click the highlighted card again to proceed";
        if (root.hoveredAction === "lock") return "Secures Wayland with PAM Lock Screen";
        if (root.hoveredAction === "logout") return "Exits Hyprland cleanly to SDDM login";
        if (root.hoveredAction === "shutdown") return "Turns off the computer safely";
        if (root.hoveredAction === "reboot") return "Reboots cleanly into your bootloader";
        return "Choose a session or power action";
    }

    function resetPending() {
        root.pendingAction = "";
        root.hoveredAction = "";
    }

    function executeOrArm(actionKey) {
        if (actionKey === "lock") {
            root.resetPending();
            root.actionTriggered();
            root.lockClicked();
            return;
        }
        if (!root.confirmEnabled || root.pendingAction === actionKey) {
            root.resetPending();
            root.actionTriggered();
            if (actionKey === "logout") {
                if (typeof Hyprland !== "undefined" && Hyprland.dispatch) {
                    Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.exit()" : "exit");
                } else {
                    Quickshell.execDetached([
                        "sh", "-c",
                        "hyprctl dispatch 'hl.dsp.exit()' || hyprctl dispatch exit || loginctl terminate-session \"${XDG_SESSION_ID:-self}\""
                    ]);
                }
            } else if (actionKey === "reboot") {
                Quickshell.execDetached(["systemctl", "reboot"]);
            } else if (actionKey === "shutdown") {
                Quickshell.execDetached(["systemctl", "poweroff"]);
            }
            return;
        }
        root.pendingAction = actionKey;
        confirmTimer.restart();
        if (!Tokens.reducedMotion) {
            powerBuddy.squash();
            if (actionKey === "reboot") {
                powerBuddy.triggerGreet();
            }
        }
    }

    onTabActiveChanged: {
        if (root.tabActive) {
            if (!Tokens.reducedMotion) {
                tabGreetTimer.restart();
            }
        } else {
            root.resetPending();
        }
    }

    Timer {
        id: tabGreetTimer
        interval: 80
        onTriggered: {
            if (root.tabActive) {
                powerBuddy.triggerGreet();
            }
        }
    }

    Timer {
        id: confirmTimer
        interval: 4500
        onTriggered: root.pendingAction = ""
    }

    spacing: 12

    // Left AI Companion Reaction Card
    Rectangle {
        Layout.preferredWidth: 214
        Layout.fillHeight: true
        radius: 16
        color: Tokens.surface
        border.color: root.pendingAction !== ""
                      ? Qt.rgba(0.953, 0.545, 0.659, 0.45)
                      : Tokens.hover
        border.width: 1

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: powerBuddy.pointerActive = true
            onExited: {
                powerBuddy.pointerActive = false;
                powerBuddy.lookX = 0;
                powerBuddy.lookY = 0;
            }
            onPositionChanged: function(mouse) {
                const nx = Math.max(-1, Math.min(1, (mouse.x / Math.max(1, width) - 0.5) * 2.0));
                const ny = Math.max(-1, Math.min(1, (mouse.y / Math.max(1, height) - 0.5) * 2.0));
                powerBuddy.lookX = nx;
                powerBuddy.lookY = ny;
                powerBuddy.handlePointerSweep(nx);
            }
            onClicked: powerBuddy.triggerGreet()
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            Item {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 96
                Layout.preferredHeight: 96

                Rectangle {
                    anchors.centerIn: parent
                    width: 82
                    height: 82
                    radius: 41
                    color: Qt.rgba(powerBuddy.stateTint.r, powerBuddy.stateTint.g, powerBuddy.stateTint.b, 0.14)
                    border.width: 1
                    border.color: Qt.rgba(powerBuddy.stateTint.r, powerBuddy.stateTint.g, powerBuddy.stateTint.b, 0.32)

                    Behavior on color {
                        enabled: !Tokens.reducedMotion
                        ColorAnimation { duration: 180 }
                    }
                }

                AiBuddyAvatar {
                    id: powerBuddy
                    anchors.centerIn: parent
                    buddySize: 88
                    stateName: root.buddyState
                    reducedMotion: Tokens.reducedMotion
                }
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: root.statusHeading
                elide: Text.ElideRight
                font.family: Tokens.fontSans
                font.pixelSize: 13
                font.weight: Font.Bold
                color: root.pendingAction !== "" ? Tokens.yellow : Tokens.textPrimary
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                text: root.statusSubtitle
                font.family: Tokens.fontSans
                font.pixelSize: 11
                color: Tokens.textSecondary
            }
        }
    }

    // Right 2x2 Bento Grid: Lock, Logout, Shut Down, Restart
    GridLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        columns: 2
        rowSpacing: 10
        columnSpacing: 10

        Repeater {
            model: [
                { key: "lock",     icon: "lock",   title: "Lock",      desc: "Lock screen now",    tone: Tokens.isDark ? "#89b4fa" : "#2563EB", danger: false },
                { key: "logout",   icon: "logout", title: "Log Out",   desc: "Exit Hyprland",      tone: Tokens.isDark ? "#cba6f7" : "#7C3AED", danger: false },
                { key: "shutdown", icon: "power",  title: "Shut Down", desc: "Power off system",   tone: Tokens.isDark ? "#f38ba8" : "#DC2626", danger: true  },
                { key: "reboot",   icon: "reboot", title: "Restart",   desc: "Reboot computer",    tone: Tokens.isDark ? "#fab387" : "#D97706", danger: false }
            ]

            delegate: Rectangle {
                id: actionCard
                required property var modelData
                readonly property bool isArmed: root.pendingAction === actionCard.modelData.key
                readonly property bool isHovered: cardMouse.containsMouse

                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 15
                color: actionCard.isArmed
                       ? Qt.rgba(Qt.color(actionCard.modelData.tone).r, Qt.color(actionCard.modelData.tone).g, Qt.color(actionCard.modelData.tone).b, 0.24)
                       : (actionCard.isHovered ? Tokens.hover : Tokens.surface)
                border.width: 1
                border.color: actionCard.isArmed
                              ? actionCard.modelData.tone
                              : (actionCard.isHovered
                                 ? Qt.rgba(Qt.color(actionCard.modelData.tone).r, Qt.color(actionCard.modelData.tone).g, Qt.color(actionCard.modelData.tone).b, 0.50)
                                 : Tokens.border)

                Behavior on color {
                    enabled: !Tokens.reducedMotion
                    ColorAnimation { duration: Tokens.animFast }
                }
                Behavior on border.color {
                    enabled: !Tokens.reducedMotion
                    ColorAnimation { duration: Tokens.animFast }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.preferredWidth: 32
                            Layout.preferredHeight: 32
                            radius: 10
                            color: Qt.rgba(Qt.color(actionCard.modelData.tone).r,
                                           Qt.color(actionCard.modelData.tone).g,
                                           Qt.color(actionCard.modelData.tone).b,
                                           actionCard.isArmed ? 0.35 : 0.16)

                            MonoIcon {
                                anchors.centerIn: parent
                                name: actionCard.modelData.icon
                                size: 16
                                color: actionCard.modelData.tone
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            visible: actionCard.isArmed
                            radius: 8
                            implicitWidth: confirmBadgeTxt.implicitWidth + 10
                            implicitHeight: 18
                            color: actionCard.modelData.tone

                            Text {
                                id: confirmBadgeTxt
                                anchors.centerIn: parent
                                text: "Confirm"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                color: Tokens.surface
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    Text {
                        Layout.fillWidth: true
                        text: actionCard.isArmed
                              ? ("Confirm " + actionCard.modelData.title)
                              : actionCard.modelData.title
                        font.family: Tokens.fontSans
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: actionCard.modelData.danger ? Tokens.danger : Tokens.textPrimary
                    }

                    Text {
                        Layout.fillWidth: true
                        text: actionCard.isArmed ? "Click again to execute" : actionCard.modelData.desc
                        elide: Text.ElideRight
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.textSecondary
                    }
                }

                MouseArea {
                    id: cardMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: {
                        root.hoveredAction = actionCard.modelData.key;
                        if (!Tokens.reducedMotion && actionCard.modelData.key === "lock") {
                            powerBuddy.squash();
                        }
                    }
                    onExited: {
                        if (root.hoveredAction === actionCard.modelData.key) {
                            root.hoveredAction = "";
                        }
                    }
                    onClicked: root.executeOrArm(actionCard.modelData.key)
                }
            }
        }
    }
}
