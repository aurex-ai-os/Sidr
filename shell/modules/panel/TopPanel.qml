import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import "../../themes"
import "../../components"

PanelWindow {
    id: panel

    property var configStore: null
    property var notificationService: null
    property int windowSyncRevision: 0
    property bool forceNotchOpen: false
    signal launcherRequested()
    signal overviewRequested()
    signal notificationsRequested()
    signal quickSettingsRequested()
    signal settingsRequested()
    signal settingsBackgroundRequested()
    signal wifiRequested()
    signal lockRequested()
    signal askAiRequested()
    signal sendNoteToAiRequested(string noteText)
    signal snapLayoutsRequested(real anchorX, real anchorY)
    signal soundPopoverRequested(bool expandMic)

    readonly property bool isLiquid: panel.configStore && panel.configStore.barStyle === "liquid"
    readonly property bool isBottom: panel.configStore && panel.configStore.barPosition === "bottom"

    property bool hyprbarsLoaded: false
    property bool activeWinValid: false
    property bool activeWinFloating: true
    property int activeWinFullscreen: 0
    property bool activeWinMaximizedTag: false

    readonly property bool isWindowMaximized: panel.activeWinValid && (panel.activeWinFullscreen === 1 || panel.activeWinMaximizedTag)
    readonly property bool isMergedBar: panel.isLiquid || panel.isWindowMaximized
    readonly property bool showBarTrafficLights: (!panel.configStore || panel.configStore.trafficLightsOverlayEnabled)
                                                 && panel.activeWinValid
                                                 && (panel.isWindowMaximized || (!panel.hyprbarsLoaded && !panel.activeWinFloating))

    anchors {
        top: !panel.isBottom
        bottom: panel.isBottom
        left: true
        right: true
    }

    margins {
        top: (panel.isBottom || panel.isWindowMaximized) ? 0 : Tokens.panelMarginTop
        bottom: panel.isBottom ? (panel.isWindowMaximized ? 0 : Tokens.panelMarginTop) : 0
        left: panel.isWindowMaximized ? 0 : Tokens.panelMarginSide
        right: panel.isWindowMaximized ? 0 : Tokens.panelMarginSide
    }

    implicitHeight: panel.isWindowMaximized
                    ? 34
                    : ((panel.configStore && panel.configStore.panelHeight)
                       ? panel.configStore.panelHeight
                       : Tokens.panelHeight)
    color: "transparent"
    WlrLayershell.namespace: "ai-native-shell-panel"

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : []
    }

    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: audioSink !== null && audioSink.ready && audioSink.audio !== null
    readonly property bool audioMuted: audioReady ? audioSink.audio.muted : false
    readonly property int audioPercent: audioReady ? Math.round((audioSink.audio.volume || 0) * 100) : 0

    property string networkLabel: "..."
    property string networkIcon: "󰖪"
    property bool networkOnline: false

    // Compact workspace list: active + occupied workspaces (never 10 dead empty boxes)
    readonly property var visibleWorkspaces: {
        const maxWs = (panel.configStore && panel.configStore.workspaceCount)
                      ? panel.configStore.workspaceCount
                      : 10;
        const showAll = panel.configStore && panel.configStore.showEmptyWorkspaces;
        if (showAll) {
            const all = [];
            for (let id = 1; id <= maxWs; id++) all.push(id);
            return all;
        }
        const activeId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const list = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        const seen = {};
        const result = [];

        seen[activeId] = true;
        for (let i = 0; i < list.length; i++) {
            const ws = list[i];
            if (ws && ws.id >= 1 && ws.id <= maxWs) {
                seen[ws.id] = true;
            }
        }
        for (let id = 1; id <= maxWs; id++) {
            if (seen[id]) result.push(id);
        }
        return result.length > 0 ? result : [1];
    }

    property int _minTick: 0
    property int ipcMinimizedCount: 0

    function isClientMinimizedObj(obj) {
        if (!obj || obj.mapped === false) return false;
        const tags = Array.isArray(obj.tags) ? obj.tags : [];
        if (obj.hidden && (tags.indexOf("sidr-minimized") >= 0 || tags.indexOf("sidr-minimized*") >= 0)) {
            return true;
        }
        const wsName = (obj.workspace && obj.workspace.name) ? String(obj.workspace.name) : "";
        return wsName === "special:minimized";
    }

    readonly property int minimizedCount: panel.ipcMinimizedCount

    function isWorkspaceOccupied(wsId) {
        const list = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === wsId) return true;
        }
        return false;
    }

    Process {
        id: nmProcess
        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "device", "status"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                let activeLabel = "Offline";
                let activeIcon = "󰖪";
                let online = false;

                for (let i = 0; i < lines.length; i++) {
                    const parts = lines[i].split(":");
                    if (parts.length < 3) continue;
                    const devType = parts[0];
                    const devState = parts[1];
                    const connName = parts.slice(2).join(":");

                    if (devState === "connected") {
                        online = true;
                        if (devType === "ethernet") {
                            activeIcon = "󰈀";
                            activeLabel = connName !== "" ? connName : "Eth";
                            break;
                        } else if (devType === "wifi") {
                            activeIcon = "󰖩";
                            activeLabel = connName !== "" ? connName : "Wi-Fi";
                        }
                    }
                }

                panel.networkOnline = online;
                panel.networkIcon = activeIcon;
                panel.networkLabel = activeLabel;
            }
        }
    }

    Process {
        id: pluginPoll
        command: ["hyprctl", "plugins", "list"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                panel.hyprbarsLoaded = text.toLowerCase().indexOf("hyprbars") >= 0;
            }
        }
    }

    function refreshWindowState() {
        activeWinDebounce.stop();
        if (!activeWinPoll.running) {
            activeWinPoll.running = true;
        } else {
            activeWinDebounce.restart();
        }
        if (!minClientsPoll.running) {
            minClientsPoll.running = true;
        }
    }

    Process {
        id: minClientsPoll
        command: ["hyprctl", "clients", "-j"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const arr = JSON.parse(text.trim() || "[]");
                    let count = 0;
                    if (Array.isArray(arr)) {
                        for (let i = 0; i < arr.length; i++) {
                            if (panel.isClientMinimizedObj(arr[i])) count++;
                        }
                    }
                    panel.ipcMinimizedCount = count;
                } catch (e) {
                    // keep previous count on transient IPC error
                }
            }
        }
    }

    onWindowSyncRevisionChanged: {
        Hyprland.refreshToplevels();
        panel._minTick++;
        panelPostRefreshTimer.restart();
        panel.refreshWindowState();
    }

    Process {
        id: activeWinPoll
        command: ["hyprctl", "activewindow", "-j"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text.trim();
                if (!raw || raw === "{}") {
                    panel.activeWinValid = false;
                    panel.activeWinFullscreen = 0;
                    panel.activeWinMaximizedTag = false;
                    return;
                }
                try {
                    const obj = JSON.parse(raw);
                    const wsName = (obj && obj.workspace && obj.workspace.name) ? String(obj.workspace.name) : "";
                    if (!obj || !obj.address || obj.mapped === false || obj.hidden || wsName.indexOf("special:minimized") === 0) {
                        panel.activeWinValid = false;
                        panel.activeWinFullscreen = 0;
                        panel.activeWinMaximizedTag = false;
                        return;
                    }
                    panel.activeWinFloating = !!obj.floating;
                    panel.activeWinFullscreen = obj.fullscreen || 0;
                    panel.activeWinMaximizedTag = Array.isArray(obj.tags) && obj.tags.indexOf("maximized") >= 0;
                    panel.activeWinValid = true;
                } catch (e) {
                    panel.activeWinValid = false;
                    panel.activeWinFullscreen = 0;
                    panel.activeWinMaximizedTag = false;
                }
            }
        }
    }

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            if (!Hyprland.activeToplevel) {
                panel.activeWinValid = false;
                panel.activeWinFullscreen = 0;
                panel.activeWinMaximizedTag = false;
                return;
            }
            activeWinDebounce.restart();
        }
        function onRawEvent(event) {
            const n = event ? event.name : "";
            if (n === "configreloaded") {
                if (!pluginPoll.running) pluginPoll.running = true;
            }
            if (n === "activewindow" || n === "activewindowv2"
                || n === "fullscreen" || n === "changefloatingmode"
                || n === "movewindow" || n === "movewindowv2"
                || n === "openwindow" || n === "closewindow"
                || n === "workspace" || n === "workspacev2"
                || n === "activespecial" || n === "activespecialv2"
                || n === "createworkspace" || n === "destroyworkspace" || n === "destroyworkspacev2"
                || n === "minimized" || n.indexOf("tag") >= 0) {
                activeWinDebounce.restart();
                panel._minTick++;
            }
        }
    }

    Timer {
        id: activeWinDebounce
        interval: 12
        repeat: false
        onTriggered: {
            Hyprland.refreshToplevels();
            panel._minTick++;
            panelPostRefreshTimer.restart();
            panel.refreshWindowState();
        }
    }

    Timer {
        id: panelPostRefreshTimer
        interval: 160
        repeat: false
        onTriggered: panel._minTick++
    }

    Timer {
        interval: 8000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!nmProcess.running) nmProcess.running = true;
        }
    }

    Timer {
        interval: 1500
        running: panel.activeWinValid || Hyprland.activeToplevel !== null
        repeat: true
        triggeredOnStart: true
        onTriggered: panel.refreshWindowState()
    }

    // Unified merged bar backdrop when barStyle === "liquid" OR active window is maximized
    StyledRect {
        anchors.fill: parent
        visible: panel.isMergedBar
        variant: "bar"
        shadowEnabled: !panel.isWindowMaximized
        radius: panel.isWindowMaximized ? 0 : 16
        border.width: panel.isWindowMaximized ? 0 : 1
        color: panel.isWindowMaximized ? Tokens.glassElevated : Tokens.glassBase

        Rectangle {
            visible: panel.isWindowMaximized && !panel.isBottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Tokens.rimHighlight
        }

        Rectangle {
            visible: panel.isWindowMaximized && panel.isBottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: Tokens.rimHighlight
        }
    }

    // Ambxst-style tight floating pills (merging seamlessly into unified bar when maximized)
    Item {
        id: barContent
        anchors.fill: parent
        anchors.leftMargin: panel.isMergedBar ? Tokens.spaceXs : 0
        anchors.rightMargin: panel.isMergedBar ? Tokens.spaceXs : 0

        // LEFT CAPSULE: Launcher Icon + Active/Occupied Workspaces + Merged Traffic Lights + Active App Title
        StyledRect {
            id: leftPill
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: leftRow.implicitWidth + Tokens.spaceMd * 2
            implicitHeight: 30
            radius: 15
            variant: panel.isMergedBar ? "pill" : "bar"
            shadowEnabled: !panel.isMergedBar
            color: panel.isMergedBar ? "transparent" : Tokens.glassBase
            border.width: panel.isMergedBar ? 0 : 1

            RowLayout {
                id: leftRow
                anchors.centerIn: parent
                spacing: Tokens.spaceXs

                // Launcher SVG Icon
                Rectangle {
                    id: launcherPill
                    implicitHeight: 22
                    implicitWidth: 26
                    radius: 11
                    color: launcherMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "launcher"
                        size: 14
                        color: launcherMouse.containsMouse ? Tokens.text : Tokens.subtext1
                    }

                    MouseArea {
                        id: launcherMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.launcherRequested()
                    }
                }

                // Active + Occupied Workspaces (clean Inter tabular numbers)
                Row {
                    id: wsPill
                    spacing: 2

                    Repeater {
                        model: panel.visibleWorkspaces

                        delegate: Rectangle {
                            id: wsBtn
                            required property int modelData
                            readonly property int wsId: wsBtn.modelData
                            readonly property bool isActive: Hyprland.focusedWorkspace !== null
                                                             && Hyprland.focusedWorkspace.id === wsId
                            readonly property bool isOccupied: panel.isWorkspaceOccupied(wsId)

                            implicitWidth: wsBtn.isActive ? 26 : 22
                            implicitHeight: 22
                            radius: 11
                            color: wsBtn.isActive
                                   ? Tokens.accentMauve
                                   : (wsMouse.containsMouse ? Tokens.pillHover : "transparent")

                            Behavior on implicitWidth {
                                NumberAnimation { duration: Tokens.animFast }
                            }

                            Behavior on color {
                                ColorAnimation { duration: Tokens.animFast }
                            }

                            Text {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: wsBtn.isActive ? -1 : 0
                                text: wsBtn.wsId
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: wsBtn.isActive ? Font.Bold : Font.Medium
                                font.features: ({ "tnum": 1 })
                                color: wsBtn.isActive ? Tokens.accentText : (wsBtn.isOccupied ? Tokens.text : Tokens.subtext1)
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 2
                                width: wsBtn.isActive ? 10 : 3
                                height: 2
                                radius: 1
                                color: wsBtn.isActive ? Tokens.accentText : Tokens.subtext1
                                opacity: wsBtn.isActive ? 0.9 : 0.65
                            }

                            MouseArea {
                                id: wsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(mouse) {
                                    if (mouse.button === Qt.RightButton || wsBtn.isActive) {
                                        panel.overviewRequested();
                                        return;
                                    }
                                    if (Hyprland.usingLua) {
                                        Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsBtn.wsId + " })");
                                    } else {
                                        Hyprland.dispatch("workspace " + wsBtn.wsId);
                                    }
                                }
                            }
                        }
                    }
                }

                // Subtle divider before traffic lights / active window title
                Rectangle {
                    visible: topTrafficWrap.visible || appBadge.visible
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 13
                    Layout.leftMargin: 3
                    Layout.rightMargin: 3
                    color: Tokens.rimHighlight
                }

                // Inline Traffic-Light Controls when active window is maximized or tiled
                Item {
                    id: topTrafficWrap
                    visible: panel.showBarTrafficLights
                    implicitWidth: topTrafficDots.implicitWidth + Tokens.spaceXs
                    implicitHeight: 22

                    TrafficLightsDots {
                        id: topTrafficDots
                        anchors.centerIn: parent
                        dotSize: 11
                        dotSpacing: 5
                        mutedWhenIdle: true
                        isMaximized: panel.isWindowMaximized
                        onSnapLayoutsRequested: {
                            const mapped = topTrafficWrap.mapToItem(barContent, 0, topTrafficWrap.height);
                            panel.snapLayoutsRequested(Math.max(12, mapped.x), panel.isBottom ? -1 : (panel.implicitHeight + 10));
                        }
                    }
                }

                // Compact Snap Layouts Grid Button (always available when a window is open)
                Rectangle {
                    id: topSnapBtn
                    visible: panel.activeWinValid
                    implicitWidth: 22
                    implicitHeight: 22
                    radius: 8
                    color: topSnapMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 2

                        Rectangle {
                            width: 5
                            height: 10
                            radius: 1.5
                            color: topSnapMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                        }
                        Column {
                            spacing: 2
                            Rectangle {
                                width: 5
                                height: 4
                                radius: 1
                                color: topSnapMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                            }
                            Rectangle {
                                width: 5
                                height: 4
                                radius: 1
                                color: topSnapMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                            }
                        }
                    }

                    MouseArea {
                        id: topSnapMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const mapped = topSnapBtn.mapToItem(barContent, 0, topSnapBtn.height);
                            panel.snapLayoutsRequested(Math.max(12, mapped.x), panel.isBottom ? -1 : (panel.implicitHeight + 10));
                        }
                    }
                }

                // Active App Title (clean text on glass, auto-clamped before centered notch)
                Item {
                    id: appBadge
                    readonly property real availableSpace: (barContent.width / 2)
                                                           - (centerPill.width / 2)
                                                           - Tokens.spaceMd * 3
                                                           - launcherPill.width
                                                           - wsPill.width
                                                           - (topTrafficWrap.visible ? (topTrafficWrap.width + Tokens.spaceXs) : 0)
                    readonly property real maxBadgeWidth: Math.max(0, Math.min(320, appBadge.availableSpace))
                    visible: (!panel.configStore || panel.configStore.showActiveTitle)
                             && Hyprland.activeToplevel !== null
                             && Hyprland.activeToplevel.title !== ""
                             && appBadge.maxBadgeWidth >= 48
                    implicitHeight: 22
                    implicitWidth: Math.min(appBadge.maxBadgeWidth, appBadgeText.implicitWidth + Tokens.spaceSm)

                    Text {
                        id: appBadgeText
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceXs
                        anchors.rightMargin: Tokens.spaceXs
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        text: (Hyprland.activeToplevel && Hyprland.activeToplevel.title !== "")
                              ? Hyprland.activeToplevel.title
                              : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.Medium
                        color: Tokens.text
                    }

                    // Dragging the active title from the merged bar restores pre-maximize size under cursor and keeps dragging
                    MouseArea {
                        id: mergedBarDragArea
                        anchors.fill: parent
                        enabled: panel.isWindowMaximized
                        cursorShape: panel.isWindowMaximized ? Qt.OpenHandCursor : Qt.ArrowCursor
                        property real pressX: 0
                        property real pressY: 0
                        property bool dragStarted: false

                        onPressed: function(mouse) {
                            pressX = mouse.x;
                            pressY = mouse.y;
                            dragStarted = false;
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed || dragStarted) return;
                            if (Math.abs(mouse.x - pressX) > 6 || Math.abs(mouse.y - pressY) > 6) {
                                dragStarted = true;
                                Quickshell.execDetached([
                                    (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/toggle-maximize.sh",
                                    "--drag-restore"
                                ]);
                            }
                        }
                    }
                }

                // Minimized Windows Restore Badge (shown when special:minimized has windows)
                Rectangle {
                    visible: panel.minimizedCount > 0
                    implicitHeight: 22
                    implicitWidth: minTopRow.implicitWidth + Tokens.spaceSm * 2
                    radius: 11
                    color: minTopMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    Row {
                        id: minTopRow
                        anchors.centerIn: parent
                        spacing: 4

                        MonoIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "minimize"
                            size: 12
                            color: Tokens.yellow
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(panel.minimizedCount)
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            color: Tokens.text
                        }
                    }

                    MouseArea {
                        id: minTopMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Quickshell.execDetached([
                            (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/restore-minimized.sh"
                        ])
                    }
                }
            }
        }

        // CENTER CAPSULE: Dynamic Notch (locked to horizontal center)
        StyledRect {
            id: centerPill
            visible: panel.configStore ? panel.configStore.showDynamicNotch : true
            anchors.centerIn: parent
            z: 2
            implicitHeight: 30
            implicitWidth: dynamicNotch.implicitWidth + Tokens.spaceSm
            radius: 15
            variant: panel.isMergedBar ? "pill" : "bar"
            shadowEnabled: !panel.isMergedBar
            color: panel.isMergedBar ? "transparent" : Tokens.glassBase
            border.width: panel.isMergedBar ? 0 : 1

            DynamicNotch {
                id: dynamicNotch
                anchors.centerIn: parent
                configStore: panel.configStore

                Connections {
                    target: panel
                    function onForceNotchOpenChanged() {
                        dynamicNotch.pinned = panel.forceNotchOpen;
                    }
                }
                notificationService: panel.notificationService
                clockFormat: (panel.configStore && panel.configStore.clockFormat)
                             ? panel.configStore.clockFormat
                             : "HH:mm"
                onAskAiRequested: panel.askAiRequested()
                onSendNoteToAiRequested: function(noteText) {
                    panel.sendNoteToAiRequested(noteText);
                }
                onSettingsRequested: panel.settingsRequested()
                onSettingsBackgroundRequested: panel.settingsBackgroundRequested()
                onWifiRequested: panel.wifiRequested()
                onLockRequested: panel.lockRequested()
            }
        }

        // RIGHT CAPSULE: Monochrome Icon-First Status Triggers
        StyledRect {
            id: rightPill
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: rightRow.implicitWidth + Tokens.spaceSm * 2
            implicitHeight: 30
            radius: 15
            variant: panel.isMergedBar ? "pill" : "bar"
            shadowEnabled: !panel.isMergedBar
            color: panel.isMergedBar ? "transparent" : Tokens.glassBase
            border.width: panel.isMergedBar ? 0 : 1

            RowLayout {
                id: rightRow
                anchors.centerIn: parent
                spacing: 2

                // Volume Icon Trigger (Left-click Sound popover, Alt+Left-click with Mic, Right-click Mute, Middle-click QuickSettings, Wheel ±5%)
                Rectangle {
                    implicitHeight: 22
                    implicitWidth: 26
                    radius: 11
                    color: audioMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: panel.audioMuted ? "volume-mute" : "volume-high"
                        size: 15
                        color: panel.audioMuted
                               ? Tokens.subtext1
                               : (audioMouse.containsMouse ? Tokens.text : Tokens.subtext1)
                    }

                    MouseArea {
                        id: audioMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.MiddleButton) {
                                if (panel.audioReady) {
                                    panel.audioSink.audio.muted = !panel.audioSink.audio.muted;
                                }
                            } else if (mouse.button === Qt.RightButton) {
                                panel.quickSettingsRequested();
                            } else {
                                panel.soundPopoverRequested(!!(mouse.modifiers & Qt.AltModifier));
                            }
                        }
                        onWheel: function(wheel) {
                            if (!panel.audioReady) return;
                            const step = wheel.angleDelta.y > 0 ? 0.05 : (wheel.angleDelta.y < 0 ? -0.05 : 0);
                            if (step === 0) return;
                            const maxVol = (panel.configStore && panel.configStore.audioMaxPercent)
                                           ? (panel.configStore.audioMaxPercent / 100.0)
                                           : 1.0;
                            const cur = panel.audioSink.audio.volume || 0;
                            panel.audioSink.audio.volume = Math.max(0.0, Math.min(maxVol, cur + step));
                            wheel.accepted = true;
                        }
                    }
                }

                // Wi-Fi Icon Trigger (opens QuickSettings Wi-Fi drawer)
                Rectangle {
                    implicitHeight: 22
                    implicitWidth: 26
                    radius: 11
                    color: netMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: panel.networkOnline ? "wifi" : "wifi-off"
                        size: 15
                        color: panel.networkOnline
                               ? (netMouse.containsMouse ? Tokens.text : Tokens.subtext1)
                               : Tokens.red
                    }

                    MouseArea {
                        id: netMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.wifiRequested()
                    }
                }

                // Notification Bell Trigger + Subtle Unread Dot
                Rectangle {
                    id: notifPill
                    readonly property bool dnd: panel.notificationService ? panel.notificationService.dndEnabled : false
                    readonly property int unread: panel.notificationService ? panel.notificationService.unreadCount : 0

                    implicitHeight: 22
                    implicitWidth: 26
                    radius: 11
                    color: notifMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: notifPill.dnd ? "bell-off" : "bell"
                        size: 15
                        color: notifPill.dnd
                               ? Tokens.overlay0
                               : (notifMouse.containsMouse || notifPill.unread > 0 ? Tokens.text : Tokens.subtext1)
                    }

                    Rectangle {
                        visible: !notifPill.dnd && notifPill.unread > 0
                        width: 5
                        height: 5
                        radius: 2.5
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 3
                        anchors.rightMargin: 4
                        color: Tokens.yellow
                    }

                    MouseArea {
                        id: notifMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.RightButton) {
                                if (panel.notificationService) {
                                    panel.notificationService.toggleDnd();
                                }
                            } else {
                                panel.notificationsRequested();
                            }
                        }
                    }
                }

                // Settings Gear Icon
                Rectangle {
                    implicitHeight: 22
                    implicitWidth: 26
                    radius: 11
                    color: qsMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "settings"
                        size: 15
                        color: qsMouse.containsMouse ? Tokens.text : Tokens.subtext1
                    }

                    MouseArea {
                        id: qsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.settingsRequested()
                    }
                }

                // AI Sparkle Trigger
                Rectangle {
                    visible: panel.configStore ? panel.configStore.showAiPlaceholder : true
                    readonly property bool aiOn: panel.configStore ? panel.configStore.aiEnabled : false
                    implicitHeight: 22
                    implicitWidth: 26
                    radius: 11
                    color: aiMouse.containsMouse ? Tokens.pillHover : "transparent"

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "sparkles"
                        size: 15
                        color: parent.aiOn
                               ? Tokens.green
                               : (aiMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1)
                    }

                    MouseArea {
                        id: aiMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.askAiRequested()
                    }
                }
            }
        }
    }
}
