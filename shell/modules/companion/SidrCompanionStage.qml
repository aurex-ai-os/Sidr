pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../dock"

// Floating transparent desktop stage hosting Sidr's SINGLE Mochi avatar (AiBuddyAvatar)
// with click-through Region mask, drag/pin, gentle wander, and 420px Game Mode glass sidebar.
PanelWindow {
    id: stageWin

    property var configStore: null
    property bool askBarOpen: false
    property bool sidebarOpen: false
    property string activeGameTip: ""
    property string buddyState: "idle"
    property string toolName: ""
    property real companionX: -1
    property real companionY: -1
    property bool dragging: false
    property real _dragDx: 0
    property real _dragDy: 0

    signal toggleAskRequested()
    signal togglePanelRequested()
    signal quickVoiceRequested()
    signal quickScreenRequested()

    readonly property bool enabledStage: configStore ? (configStore.aiEnabled && configStore.aiCompanionFloating) : false
    readonly property string compSize: configStore ? String(configStore.aiCompanionSize || "default") : "default"
    readonly property int avatarPx: compSize === "cursor" ? 36 : (compSize === "compact" ? 54 : 74)
    readonly property bool isPinned: !!(configStore && configStore.aiCompanionPin && configStore.aiCompanionPin.pinned)

    function _syncPinPosition() {
        const pin = stageWin.configStore ? stageWin.configStore.aiCompanionPin : null;
        if (pin && typeof pin === "object" && typeof pin.x === "number" && typeof pin.y === "number") {
            stageWin.companionX = pin.x;
            stageWin.companionY = pin.y;
            return true;
        }
        return false;
    }

    Connections {
        target: stageWin.configStore
        function onAiCompanionPinChanged() {
            if (!stageWin.dragging) {
                stageWin._syncPinPosition();
            }
        }
        function onLoadedFromFileChanged() {
            if (stageWin.configStore && stageWin.configStore.loadedFromFile) {
                stageWin._syncPinPosition();
            }
        }
    }

    visible: enabledStage || sidebarOpen
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-companion-stage"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Click-through mask: only the floating Mochi stage wrapper (with hover pill) or Game Sidebar catches input
    mask: Region {
        item: stageWin.sidebarOpen ? gameSidebar : buddyStageWrap
    }

    onWidthChanged: {
        if (companionX < 0 && width > 200 && !stageWin._syncPinPosition()) {
            companionX = width - avatarPx - 34;
        }
    }
    onHeightChanged: {
        if (companionY < 0 && height > 200 && !stageWin._syncPinPosition()) {
            companionY = height - avatarPx - 116;
        }
    }

    // Gentle autonomous wander when idle + unpinned + not in reducedMotion
    Timer {
        interval: 9500
        repeat: true
        running: stageWin.visible && !stageWin.dragging && !stageWin.isPinned && !Tokens.reducedMotion && stageWin.buddyState === "idle" && stageWin.compSize !== "cursor"
        onTriggered: {
            if (stageWin.width < 300 || stageWin.height < 300) return;
            const minX = 48;
            const maxX = Math.max(minX, stageWin.width - stageWin.avatarPx - 42);
            const minY = 96;
            const maxY = Math.max(minY, stageWin.height - stageWin.avatarPx - 110);
            stageWin.companionX = Math.max(minX, Math.min(maxX, stageWin.companionX + (Math.random() - 0.5) * 90));
            stageWin.companionY = Math.max(minY, Math.min(maxY, stageWin.companionY + (Math.random() - 0.5) * 44));
        }
    }

    // Floating Single Mochi Capsule + Hover Quick-Action Pill
    Item {
        id: buddyStageWrap
        visible: stageWin.enabledStage
        readonly property real curX: Math.max(12, Math.min(Math.max(12, stageWin.width - buddyCapsule.width - 12), stageWin.companionX >= 0 ? stageWin.companionX : (stageWin.width - buddyCapsule.width - 34)))
        readonly property real curY: Math.max(48, Math.min(Math.max(48, stageWin.height - buddyCapsule.height - 72), stageWin.companionY >= 0 ? stageWin.companionY : (stageWin.height - buddyCapsule.height - 116)))
        x: hoverPill.visible ? Math.max(8, Math.min(stageWin.width - width - 8, curX + buddyCapsule.width * 0.5 - width * 0.5)) : curX
        y: hoverPill.visible ? Math.max(36, curY - 38) : curY
        width: hoverPill.visible ? Math.max(buddyCapsule.width, hoverPill.implicitWidth) : buddyCapsule.width
        height: buddyCapsule.height + (hoverPill.visible ? 38 : 0)

        Behavior on x {
            enabled: !stageWin.dragging && !wrapHover.hovered && !Tokens.reducedMotion
            SpringAnimation { spring: 2.8; damping: 0.42 }
        }
        Behavior on y {
            enabled: !stageWin.dragging && !wrapHover.hovered && !Tokens.reducedMotion
            SpringAnimation { spring: 2.8; damping: 0.42 }
        }

        HoverHandler { id: wrapHover }

        // Hover Speech-Pill Toolbar above Mochi (Tokens.glassElevated)
        Rectangle {
            id: hoverPill
            visible: wrapHover.hovered && !stageWin.dragging
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            implicitWidth: hpRow.implicitWidth + 14
            implicitHeight: 28
            radius: 14
            color: Tokens.glassElevated
            border.width: 1
            border.color: Tokens.accentMauve

            RowLayout {
                id: hpRow
                anchors.centerIn: parent
                spacing: 6
                Repeater {
                    model: [
                        { lbl: "Ask", act: "ask" },
                        { lbl: "Talk", act: "voice" },
                        { lbl: "Pen", act: "pen" },
                        { lbl: "Panel", act: "panel" },
                        { lbl: "Side", act: "side" }
                    ]
                    delegate: Rectangle {
                        id: hpBtn
                        required property var modelData
                        implicitWidth: hpLbl.implicitWidth + 10
                        Layout.preferredHeight: 20
                        radius: 8
                        color: Tokens.surface0
                        border.color: Tokens.rimSubtle
                        border.width: 1
                        Text {
                            id: hpLbl
                            anchors.centerIn: parent
                            text: hpBtn.modelData.lbl
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            font.weight: Font.Medium
                            color: hpBtn.modelData.act === "panel" ? Tokens.mauve : Tokens.text
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const a = hpBtn.modelData.act;
                                if (a === "ask") stageWin.toggleAskRequested();
                                else if (a === "voice") stageWin.quickVoiceRequested();
                                else if (a === "pen") stageWin.quickScreenRequested();
                                else if (a === "panel") stageWin.togglePanelRequested();
                                else if (a === "side") stageWin.sidebarOpen = !stageWin.sidebarOpen;
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: buddyCapsule
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: stageWin.avatarPx + 14
            height: stageWin.avatarPx + 14
            radius: width * 0.5
            color: Qt.rgba(Tokens.mantle.r, Tokens.mantle.g, Tokens.mantle.b, hoverM.hovered ? 0.90 : 0.68)
            border.width: 1
            border.color: hoverM.hovered ? Tokens.accentMauve : Tokens.rimSubtle

        AiBuddyAvatar {
            id: stageMochi
            anchors.centerIn: parent
            companionSize: stageWin.compSize
            buddySize: stageWin.avatarPx
            stateName: stageWin.buddyState
            toolName: stageWin.toolName
            reducedMotion: Tokens.reducedMotion
            pointerActive: hoverM.hovered
        }

        HoverHandler { id: hoverM }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            cursorShape: stageWin.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
            onPressed: function(mouse) {
                stageWin._dragDx = mouse.x;
                stageWin._dragDy = mouse.y;
                stageWin.dragging = false;
            }
            onPositionChanged: function(mouse) {
                if (!(mouse.buttons & Qt.LeftButton)) return;
                if (Math.abs(mouse.x - stageWin._dragDx) > 4 || Math.abs(mouse.y - stageWin._dragDy) > 4) {
                    stageWin.dragging = true;
                }
                if (stageWin.dragging) {
                    const globalPt = buddyCapsule.mapToItem(stageWin.contentItem, mouse.x, mouse.y);
                    stageWin.companionX = globalPt.x - stageWin._dragDx;
                    stageWin.companionY = globalPt.y - stageWin._dragDy;
                }
            }
            onReleased: function(mouse) {
                if (stageWin.dragging) {
                    stageWin.dragging = false;
                    stageMochi.squash();
                    if (stageWin.configStore) {
                        stageWin.configStore.setCompanionPin({
                            x: stageWin.companionX,
                            y: stageWin.companionY,
                            pinned: true
                        });
                    }
                    return;
                }
                if (mouse.button === Qt.RightButton && (mouse.modifiers & Qt.ControlModifier)) {
                    stageWin.sidebarOpen = !stageWin.sidebarOpen;
                } else if (mouse.button === Qt.RightButton) {
                    stageWin.togglePanelRequested();
                } else if (mouse.button === Qt.MiddleButton) {
                    stageWin.quickVoiceRequested();
                } else {
                    stageMochi.triggerGreet();
                    stageWin.toggleAskRequested();
                }
            }
        }
        }
    }

    // 420px Game Mode Frosted Glass Sidebar (right edge)
    Rectangle {
        id: gameSidebar
        visible: stageWin.sidebarOpen
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.topMargin: 52
        anchors.bottomMargin: 24
        anchors.rightMargin: 16
        width: 420
        radius: 18
        color: Tokens.glassElevated
        border.width: 1
        border.color: Tokens.rimSubtle

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                AiBuddyAvatar {
                    buddySize: 34
                    companionSize: "cursor"
                    stateName: stageWin.buddyState
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "Sidr Companion Sidebar"
                        font.family: Tokens.fontSans
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Tokens.text
                    }
                    Text {
                        text: "420px Game / Fullscreen Co-Pilot Drawer"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.subtext0
                    }
                }
                Rectangle {
                    implicitWidth: 28
                    implicitHeight: 28
                    radius: 14
                    color: Tokens.surface0
                    border.color: Tokens.rimSubtle
                    border.width: 1
                    Text { anchors.centerIn: parent; text: "✕"; font.pixelSize: 12; color: Tokens.text }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: stageWin.sidebarOpen = false
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Tokens.rimSubtle }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: 8
                    color: Tokens.surface0
                    border.color: Tokens.rimSubtle
                    border.width: 1
                    Text { anchors.centerIn: parent; text: "Ask Cursor Bar"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.text }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: stageWin.toggleAskRequested()
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: 8
                    color: Tokens.surface0
                    border.color: Tokens.rimSubtle
                    border.width: 1
                    Text { anchors.centerIn: parent; text: "See Region"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.teal }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: stageWin.quickScreenRequested()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 12
                color: Tokens.glassRecessed
                border.color: Tokens.rimSubtle
                border.width: 1
                Text {
                    anchors.fill: parent
                    anchors.margins: 12
                    text: stageWin.activeGameTip !== ""
                          ? stageWin.activeGameTip
                          : "Use Ctrl+Right-Click on Mochi or Super+Shift+G to toggle this frosted sidebar during fullscreen games, coding sessions, or walkthroughs."
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.subtext1
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
