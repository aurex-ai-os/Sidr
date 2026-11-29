pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Hyprland
import "../../themes"
import "../../components"

Item {
    id: snapRoot

    property var configStore: null

    // Live edge-drag ghost preview state
    property string previewZone: ""
    property real previewX: 0
    property real previewY: 0
    property real previewW: 0
    property real previewH: 0

    // Snap Layouts flyout state
    property bool layoutsOpen: false
    property real layoutsAnchorX: 112
    property real layoutsAnchorY: 42
    property string layoutsTargetAddr: ""
    property string hoveredZoneTitle: ""

    // Snap Assist state
    property bool assistOpen: false
    property var pendingZones: []
    property var usedAddrs: []
    property int _winTick: 0

    readonly property bool isBottomBar: snapRoot.configStore && snapRoot.configStore.barPosition === "bottom"
    readonly property real screenX: layoutsWin.screen ? layoutsWin.screen.x : 0
    readonly property real screenY: layoutsWin.screen ? layoutsWin.screen.y : 0
    readonly property real screenW: layoutsWin.screen ? layoutsWin.screen.width : 1920
    readonly property real screenH: layoutsWin.screen ? layoutsWin.screen.height : 1080

    function normalizeAddr(raw) {
        let a = String(raw || "").trim();
        if (a !== "" && !a.startsWith("0x")) a = "0x" + a;
        return a;
    }

    function normalizeAppId(raw) {
        if (!raw) return "";
        return String(raw).trim().toLowerCase().replace(/\.desktop$/, "");
    }

    function toplevelAppId(tl) {
        if (!tl) return "";
        if (tl.wayland && tl.wayland.appId) {
            return snapRoot.normalizeAppId(tl.wayland.appId);
        }
        if (tl.lastIpcObject) {
            const cls = tl.lastIpcObject["initialClass"] || tl.lastIpcObject["class"] || "";
            if (cls !== "") return snapRoot.normalizeAppId(cls);
        }
        return snapRoot.normalizeAppId(tl.title || "window");
    }

    function lookupDesktopEntry(appId) {
        if (!appId || appId === "") return null;
        return DesktopEntries.byId(appId)
               || DesktopEntries.byId(appId + ".desktop")
               || DesktopEntries.heuristicLookup(appId);
    }

    function zoneDisplayName(zone) {
        const names = {
            "max": "Maximize",
            "left": "Left Half",
            "right": "Right Half",
            "top": "Top Half",
            "bottom": "Bottom Half",
            "tl": "Top-Left Quarter",
            "tr": "Top-Right Quarter",
            "bl": "Bottom-Left Quarter",
            "br": "Bottom-Right Quarter",
            "left23": "Left Two-Thirds",
            "right13": "Right One-Third",
            "col1": "Left Column (1/3)",
            "col2": "Center Column (1/3)",
            "col3": "Right Column (1/3)"
        };
        return names[zone] || zone;
    }

    function zoneVisualRect(zone) {
        const mx = 0;
        const my = 0;
        const mw = snapRoot.screenW;
        const mh = snapRoot.screenH;
        const barH = 34;
        const gap = 6;
        const workY = my + (snapRoot.isBottomBar ? 0 : barH);
        const workH = mh - barH;
        const halfW = Math.floor((mw - 3 * gap) / 2);
        const twoThirdW = Math.floor((mw - 3 * gap) * 2 / 3);
        const oneThirdW = (mw - 3 * gap) - twoThirdW;
        const colW = Math.floor((mw - 4 * gap) / 3);
        const fullH = workH - 2 * gap;
        const halfH = Math.floor((workH - 3 * gap) / 2);

        const xLeft = mx + gap;
        const xRight = mx + 2 * gap + halfW;
        const xRight13 = mx + 2 * gap + twoThirdW;
        const xCol1 = mx + gap;
        const xCol2 = mx + 2 * gap + colW;
        const xCol3 = mx + 3 * gap + 2 * colW;
        const yTop = workY + gap;
        const yBot = workY + 2 * gap + halfH;

        const map = {
            "max":     { x: xLeft,     y: yTop, w: mw - 2 * gap, h: fullH },
            "left":    { x: xLeft,     y: yTop, w: halfW,        h: fullH },
            "right":   { x: xRight,    y: yTop, w: halfW,        h: fullH },
            "top":     { x: xLeft,     y: yTop, w: mw - 2 * gap, h: halfH },
            "bottom":  { x: xLeft,     y: yBot, w: mw - 2 * gap, h: halfH },
            "tl":      { x: xLeft,     y: yTop, w: halfW,        h: halfH },
            "tr":      { x: xRight,    y: yTop, w: halfW,        h: halfH },
            "bl":      { x: xLeft,     y: yBot, w: halfW,        h: halfH },
            "br":      { x: xRight,    y: yBot, w: halfW,        h: halfH },
            "left23":  { x: xLeft,     y: yTop, w: twoThirdW,    h: fullH },
            "right13": { x: xRight13,  y: yTop, w: oneThirdW,    h: fullH },
            "col1":    { x: xCol1,     y: yTop, w: colW,         h: fullH },
            "col2":    { x: xCol2,     y: yTop, w: colW,         h: fullH },
            "col3":    { x: xCol3,     y: yTop, w: mw - gap - xCol3, h: fullH }
        };
        return map[zone] || { x: xRight, y: yTop, w: halfW, h: fullH };
    }

    readonly property var assistCandidates: {
        void(snapRoot._winTick);
        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        const excluded = {};
        for (let i = 0; i < snapRoot.usedAddrs.length; i++) {
            excluded[snapRoot.usedAddrs[i]] = true;
        }
        const items = [];
        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl || !tl.lastIpcObject) continue;
            const ipc = tl.lastIpcObject;
            if (ipc.mapped === false || ipc.hidden) continue;
            const addr = snapRoot.normalizeAddr(tl.address);
            if (!addr || excluded[addr]) continue;
            const aid = snapRoot.toplevelAppId(tl);
            const entry = snapRoot.lookupDesktopEntry(aid);
            const wsName = (ipc.workspace && ipc.workspace.name) ? String(ipc.workspace.name) : "";
            const isMin = wsName === "special:minimized";
            if (wsName.startsWith("special:") && !isMin) continue;
            const wsId = (ipc.workspace && ipc.workspace.id) ? ipc.workspace.id : 1;
            items.push({
                tl: tl,
                addr: addr,
                appId: aid,
                entry: entry,
                displayName: (entry && entry.name) ? entry.name : (aid || "Window"),
                title: tl.title || ((entry && entry.name) ? entry.name : "Window"),
                wsId: wsId,
                minimized: isMin
            });
        }
        return items;
    }

    readonly property string activeAssistZone: snapRoot.pendingZones.length > 0 ? snapRoot.pendingZones[0] : ""
    readonly property var activeAssistRect: snapRoot.zoneVisualRect(snapRoot.activeAssistZone)

    function toggleLayouts(anchorX, anchorY) {
        if (snapRoot.layoutsOpen) {
            snapRoot.layoutsOpen = false;
        } else {
            snapRoot.showLayouts(anchorX, anchorY);
        }
    }

    function showLayouts(anchorX, anchorY) {
        snapRoot.assistOpen = false;
        if (anchorX !== undefined && anchorX >= 0) {
            snapRoot.layoutsAnchorX = anchorX;
        } else {
            snapRoot.layoutsAnchorX = Math.round(snapRoot.screenW / 2 - 186);
        }
        if (anchorY !== undefined && anchorY >= 0) {
            snapRoot.layoutsAnchorY = anchorY;
        } else {
            snapRoot.layoutsAnchorY = snapRoot.isBottomBar ? Math.max(40, snapRoot.screenH - 290) : 42;
        }
        const activeAddr = Hyprland.activeToplevel ? snapRoot.normalizeAddr(Hyprland.activeToplevel.address) : "";
        snapRoot.layoutsTargetAddr = activeAddr;
        snapRoot.hoveredZoneTitle = "";
        snapRoot.layoutsOpen = true;
    }

    function hideAll() {
        snapRoot.layoutsOpen = false;
        snapRoot.assistOpen = false;
        snapRoot.pendingZones = [];
        snapRoot.usedAddrs = [];
    }

    function snapFromLayout(zone, nextZones) {
        const target = snapRoot.layoutsTargetAddr !== ""
                       ? ("address:" + snapRoot.layoutsTargetAddr)
                       : (Hyprland.activeToplevel ? ("address:" + snapRoot.normalizeAddr(Hyprland.activeToplevel.address)) : "active");
        const cleanAddr = target.startsWith("address:") ? target.slice(8) : "";
        snapRoot.layoutsOpen = false;
        Quickshell.execDetached([
            (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/snap-window.sh",
            target,
            zone
        ]);

        if (nextZones && nextZones.length > 0 && zone !== "max") {
            Hyprland.refreshToplevels();
            snapRoot._winTick++;
            snapRoot.usedAddrs = cleanAddr !== "" ? [cleanAddr] : [];
            snapRoot.pendingZones = nextZones.slice();
            assistDelayTimer.restart();
        } else {
            snapRoot.assistOpen = false;
        }
    }

    function chooseAssistCandidate(addr) {
        const z = snapRoot.activeAssistZone;
        if (!addr || !z) {
            snapRoot.assistOpen = false;
            return;
        }
        Quickshell.execDetached([
            (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/snap-window.sh",
            "address:" + addr,
            z
        ]);
        const nextUsed = snapRoot.usedAddrs.slice();
        nextUsed.push(addr);
        snapRoot.usedAddrs = nextUsed;
        snapRoot.pendingZones = snapRoot.pendingZones.slice(1);
        snapRoot._winTick++;
        if (snapRoot.pendingZones.length === 0 || snapRoot.assistCandidates.length === 0) {
            snapRoot.assistOpen = false;
        }
    }

    Timer {
        id: assistDelayTimer
        interval: 120
        repeat: false
        onTriggered: {
            snapRoot._winTick++;
            if (snapRoot.pendingZones.length > 0 && snapRoot.assistCandidates.length > 0) {
                snapRoot.assistOpen = true;
            }
        }
    }

    // Background drag-to-edge watcher (0% idle CPU inside kernel select())
    Process {
        id: dragWatchProc
        command: ["python3", (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/snap-drag-watch.py"]
        running: true

        stdout: SplitParser {
            onRead: function(data) {
                const line = String(data || "").trim();
                if (line === "") return;
                try {
                    const msg = JSON.parse(line);
                    if (msg.type === "preview") {
                        snapRoot.previewZone = msg.zone || "";
                        if (snapRoot.previewZone !== "") {
                            snapRoot.previewX = Number(msg.x || 0) - snapRoot.screenX;
                            snapRoot.previewY = Number(msg.y || 0) - snapRoot.screenY;
                            snapRoot.previewW = Number(msg.w || 0);
                            snapRoot.previewH = Number(msg.h || 0);
                        }
                    } else if (msg.type === "assist") {
                        Hyprland.refreshToplevels();
                        const src = snapRoot.normalizeAddr(msg.sourceAddr);
                        snapRoot.usedAddrs = src !== "" ? [src] : [];
                        snapRoot.pendingZones = Array.isArray(msg.zones) ? msg.zones : (msg.zone ? [msg.zone] : []);
                        snapRoot.layoutsOpen = false;
                        assistDelayTimer.restart();
                    }
                } catch (e) {
                }
            }
        }

        onExited: dragRestartTimer.restart()
    }

    Timer {
        id: dragRestartTimer
        interval: 1200
        repeat: false
        onTriggered: {
            if (!dragWatchProc.running) dragWatchProc.running = true;
        }
    }

    // 1. Live Drag Ghost Preview Overlay (click-through)
    PanelWindow {
        id: previewWin

        visible: snapRoot.previewZone !== "" && snapRoot.previewW > 0 && snapRoot.previewH > 0
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        mask: Region {}

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-snap-preview"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            id: ghostBox
            x: snapRoot.previewX
            y: snapRoot.previewY
            width: Math.max(0, snapRoot.previewW)
            height: Math.max(0, snapRoot.previewH)
            radius: 16
            color: "#2a89b4fa"
            border.width: 2
            border.color: Tokens.accentMauve

            Behavior on x { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
            Behavior on y { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
            Behavior on width { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
            Behavior on height { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

            StyledRect {
                anchors.centerIn: parent
                variant: "pill"
                implicitHeight: 30
                implicitWidth: ghostLabel.implicitWidth + Tokens.spaceLg * 2

                Text {
                    id: ghostLabel
                    anchors.centerIn: parent
                    text: snapRoot.zoneDisplayName(snapRoot.previewZone)
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }
            }
        }
    }

    // 2. Windows-11 Style Snap Layouts Picker Flyout
    PanelWindow {
        id: layoutsWin

        visible: snapRoot.layoutsOpen
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-snap-layouts"
        WlrLayershell.keyboardFocus: snapRoot.layoutsOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                Qt.callLater(function() { layoutsFocusRoot.forceActiveFocus(); });
            }
        }

        Item {
            id: layoutsFocusRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                snapRoot.layoutsOpen = false;
            }

            MouseArea {
                anchors.fill: parent
                onClicked: snapRoot.layoutsOpen = false
            }

            StyledRect {
                id: layoutsCard
                variant: "popup"
                radius: 18
                width: layoutsCol.implicitWidth + Tokens.spaceLg * 2
                implicitHeight: layoutsCol.implicitHeight + Tokens.spaceLg * 2
                x: Math.max(Tokens.spaceMd, Math.min(parent.width - width - Tokens.spaceMd, snapRoot.layoutsAnchorX))
                y: Math.max(Tokens.spaceMd, Math.min(parent.height - height - Tokens.spaceMd, snapRoot.layoutsAnchorY))
                opacity: snapRoot.layoutsOpen ? 1.0 : 0.0
                scale: snapRoot.layoutsOpen ? 1.0 : 0.96

                Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }
                Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                MouseArea {
                    anchors.fill: parent
                    onClicked: function(mouse) { mouse.accepted = true; }
                }

                ColumnLayout {
                    id: layoutsCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceMd

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        Text {
                            text: snapRoot.hoveredZoneTitle !== "" ? snapRoot.hoveredZoneTitle : "Snap Layouts"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.Bold
                            color: snapRoot.hoveredZoneTitle !== "" ? Tokens.accentMauve : Tokens.text
                        }

                        Item { Layout.fillWidth: true }

                        StyledRect {
                            variant: "pill"
                            hovered: maxQuickMouse.containsMouse
                            implicitHeight: 24
                            implicitWidth: maxQuickLabel.implicitWidth + Tokens.spaceMd

                            Text {
                                id: maxQuickLabel
                                anchors.centerIn: parent
                                text: "Maximize"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                color: Tokens.text
                            }

                            MouseArea {
                                id: maxQuickMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: snapRoot.hoveredZoneTitle = "Maximize"
                                onExited: snapRoot.hoveredZoneTitle = ""
                                onClicked: snapRoot.snapFromLayout("max", [])
                            }
                        }
                    }

                    // 3x2 Windows-11 Layout Grid
                    GridLayout {
                        columns: 3
                        rowSpacing: Tokens.spaceSm
                        columnSpacing: Tokens.spaceSm

                        // Layout 1: 50 / 50 Split
                        Rectangle {
                            implicitWidth: 102; implicitHeight: 60; radius: 10
                            color: Tokens.glassRecessed; border.width: 1; border.color: Tokens.rimHighlight

                            RowLayout {
                                anchors.fill: parent; anchors.margins: 6; spacing: 4
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "left"; nextZones: ["right"]
                                }
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "right"; nextZones: ["left"]
                                }
                            }
                        }

                        // Layout 2: 66 / 33 Priority Split
                        Rectangle {
                            implicitWidth: 102; implicitHeight: 60; radius: 10
                            color: Tokens.glassRecessed; border.width: 1; border.color: Tokens.rimHighlight

                            RowLayout {
                                anchors.fill: parent; anchors.margins: 6; spacing: 4
                                SnapZoneTile {
                                    Layout.preferredWidth: 56; Layout.fillHeight: true
                                    zone: "left23"; nextZones: ["right13"]
                                }
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "right13"; nextZones: ["left23"]
                                }
                            }
                        }

                        // Layout 3: 3 Equal Columns
                        Rectangle {
                            implicitWidth: 102; implicitHeight: 60; radius: 10
                            color: Tokens.glassRecessed; border.width: 1; border.color: Tokens.rimHighlight

                            RowLayout {
                                anchors.fill: parent; anchors.margins: 6; spacing: 4
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "col1"; nextZones: ["col2", "col3"]
                                }
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "col2"; nextZones: ["col1", "col3"]
                                }
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "col3"; nextZones: ["col1", "col2"]
                                }
                            }
                        }

                        // Layout 4: Left 1/2 + Top-Right & Bottom-Right
                        Rectangle {
                            implicitWidth: 102; implicitHeight: 60; radius: 10
                            color: Tokens.glassRecessed; border.width: 1; border.color: Tokens.rimHighlight

                            RowLayout {
                                anchors.fill: parent; anchors.margins: 6; spacing: 4
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "left"; nextZones: ["tr", "br"]
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true; Layout.fillHeight: true; spacing: 4
                                    SnapZoneTile {
                                        Layout.fillWidth: true; Layout.fillHeight: true
                                        zone: "tr"; nextZones: ["left", "br"]
                                    }
                                    SnapZoneTile {
                                        Layout.fillWidth: true; Layout.fillHeight: true
                                        zone: "br"; nextZones: ["left", "tr"]
                                    }
                                }
                            }
                        }

                        // Layout 5: 4 Quarters Grid
                        Rectangle {
                            implicitWidth: 102; implicitHeight: 60; radius: 10
                            color: Tokens.glassRecessed; border.width: 1; border.color: Tokens.rimHighlight

                            GridLayout {
                                anchors.fill: parent; anchors.margins: 6; columns: 2; rowSpacing: 4; columnSpacing: 4
                                SnapZoneTile { Layout.fillWidth: true; Layout.fillHeight: true; zone: "tl"; nextZones: ["tr", "bl", "br"] }
                                SnapZoneTile { Layout.fillWidth: true; Layout.fillHeight: true; zone: "tr"; nextZones: ["tl", "bl", "br"] }
                                SnapZoneTile { Layout.fillWidth: true; Layout.fillHeight: true; zone: "bl"; nextZones: ["tl", "tr", "br"] }
                                SnapZoneTile { Layout.fillWidth: true; Layout.fillHeight: true; zone: "br"; nextZones: ["tl", "tr", "bl"] }
                            }
                        }

                        // Layout 6: Top / Bottom Split
                        Rectangle {
                            implicitWidth: 102; implicitHeight: 60; radius: 10
                            color: Tokens.glassRecessed; border.width: 1; border.color: Tokens.rimHighlight

                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 6; spacing: 4
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "top"; nextZones: ["bottom"]
                                }
                                SnapZoneTile {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    zone: "bottom"; nextZones: ["top"]
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    component SnapZoneTile: Rectangle {
        id: zoneTile
        required property string zone
        required property var nextZones

        radius: 5
        color: zoneMouse.containsMouse ? Tokens.accentMauve : "#28ffffff"
        border.width: 1
        border.color: zoneMouse.containsMouse ? Tokens.accentText : "#33ffffff"

        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

        MouseArea {
            id: zoneMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: snapRoot.hoveredZoneTitle = snapRoot.zoneDisplayName(zoneTile.zone)
            onExited: {
                if (snapRoot.hoveredZoneTitle === snapRoot.zoneDisplayName(zoneTile.zone)) {
                    snapRoot.hoveredZoneTitle = "";
                }
            }
            onClicked: snapRoot.snapFromLayout(zoneTile.zone, zoneTile.nextZones)
        }
    }

    // 3. Windows-11 Snap Assist Window Picker (renders inside complementary empty zone)
    PanelWindow {
        id: assistWin

        visible: snapRoot.assistOpen && snapRoot.assistCandidates.length > 0 && snapRoot.activeAssistZone !== ""
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-snap-assist"
        WlrLayershell.keyboardFocus: assistWin.visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                Qt.callLater(function() { assistFocusRoot.forceActiveFocus(); });
            }
        }

        Item {
            id: assistFocusRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                snapRoot.assistOpen = false;
                snapRoot.pendingZones = [];
            }

            MouseArea {
                anchors.fill: parent
                onClicked: {
                    snapRoot.assistOpen = false;
                    snapRoot.pendingZones = [];
                }
            }

            StyledRect {
                id: assistCard
                readonly property var zr: snapRoot.activeAssistRect
                variant: "popup"
                radius: 18
                width: Math.min(Math.max(260, zr.w - 28), 520)
                implicitHeight: Math.min(Math.max(180, zr.h - 28), assistCol.implicitHeight + Tokens.spaceLg * 2)
                x: Math.max(Tokens.spaceMd, Math.min(parent.width - width - Tokens.spaceMd, Math.round(zr.x + (zr.w - width) / 2)))
                y: Math.max(Tokens.spaceMd, Math.min(parent.height - height - Tokens.spaceMd, Math.round(zr.y + (zr.h - height) / 2)))

                MouseArea {
                    anchors.fill: parent
                    onClicked: function(mouse) { mouse.accepted = true; }
                }

                ColumnLayout {
                    id: assistCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceMd

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        Text {
                            text: "Snap into " + snapRoot.zoneDisplayName(snapRoot.activeAssistZone)
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.Bold
                            color: Tokens.text
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: "Esc to skip"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.overlay0
                        }
                    }

                    GridView {
                        id: assistGrid
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(340, Math.ceil(snapRoot.assistCandidates.length / Math.max(1, Math.floor(assistCard.width / 160))) * 108)
                        clip: true
                        cellWidth: Math.max(145, Math.floor((assistCard.width - Tokens.spaceLg * 2) / Math.max(1, Math.min(3, Math.floor((assistCard.width - Tokens.spaceLg * 2) / 145)))))
                        cellHeight: 104
                        model: snapRoot.assistCandidates

                        delegate: Item {
                            id: assistSlot
                            required property var modelData
                            width: assistGrid.cellWidth
                            height: assistGrid.cellHeight

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 4
                                radius: 12
                                color: assistMouse.containsMouse ? Tokens.surface0 : Tokens.glassRecessed
                                border.width: 1
                                border.color: assistMouse.containsMouse ? Tokens.accentMauve : Tokens.rimHighlight

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }
                                Behavior on border.color { ColorAnimation { duration: Tokens.animFast } }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: Tokens.spaceSm
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        IconImage {
                                            id: candIcon
                                            implicitSize: 22
                                            asynchronous: false
                                            source: (assistSlot.modelData.entry && assistSlot.modelData.entry.icon)
                                                    ? Quickshell.iconPath(assistSlot.modelData.entry.icon, "application-x-executable")
                                                    : Quickshell.iconPath(assistSlot.modelData.appId, "application-x-executable")
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: assistSlot.modelData.displayName
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                        }

                                        Rectangle {
                                            radius: 5
                                            implicitHeight: 16
                                            implicitWidth: wsBadgeTxt.implicitWidth + 8
                                            color: assistSlot.modelData.minimized ? "#2af9e2af" : "#26cba6f7"

                                            Text {
                                                id: wsBadgeTxt
                                                anchors.centerIn: parent
                                                text: assistSlot.modelData.minimized ? "MIN" : ("WS " + assistSlot.modelData.wsId)
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 9
                                                font.weight: Font.Bold
                                                color: assistSlot.modelData.minimized ? Tokens.yellow : Tokens.accentMauve
                                            }
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        text: assistSlot.modelData.title
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: Tokens.subtext1
                                    }
                                }

                                MouseArea {
                                    id: assistMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: snapRoot.chooseAssistCandidate(assistSlot.modelData.addr)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
