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

PanelWindow {
    id: switcher

    property var configStore: null
    property bool open: false
    property var items: []
    property int selectedIndex: 0
    property bool _cancelled: false
    property var ipcClients: []
    property bool _clientsRepollPending: false
    property var mruAddresses: []
    property string lastActiveAddr: ""

    readonly property var selectedItem: (switcher.selectedIndex >= 0 && switcher.selectedIndex < switcher.items.length)
                                        ? switcher.items[switcher.selectedIndex]
                                        : null

    readonly property int cardWidth: switcher.items.length > 5 ? 216 : 244
    readonly property int cardHeight: switcher.items.length > 5 ? 162 : 178
    readonly property int cardSpacing: 12
    readonly property int gridColumns: Math.max(1, Math.min(Math.max(1, switcher.items.length), Math.min(5, Math.floor((Math.max(640, switcher.width) - 120) / (switcher.cardWidth + switcher.cardSpacing)))))

    readonly property string minWsMapPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/sidr-minimized-ws.tsv"

    FileView {
        id: minWsFile
        path: switcher.minWsMapPath
        watchChanges: true
        printErrors: false
    }

    function triggerClientsPoll() {
        if (clientsPollProc.running) {
            switcher._clientsRepollPending = true;
            return;
        }
        clientsPollProc.running = true;
    }

    Component.onCompleted: {
        if (Hyprland.activeToplevel && Hyprland.activeToplevel.address) {
            switcher.recordMruFocus(Hyprland.activeToplevel.address);
        }
        switcher.triggerClientsPoll();
    }

    Process {
        id: clientsPollProc
        command: ["hyprctl", "clients", "-j"]
        running: false

        onRunningChanged: {
            if (!running && switcher._clientsRepollPending) {
                switcher._clientsRepollPending = false;
                running = true;
            }
        }

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const arr = JSON.parse((text || "").trim() || "[]");
                    if (Array.isArray(arr)) {
                        switcher.ipcClients = arr;
                        switcher.syncMruFromClients(arr);
                        if (switcher.open) {
                            const prevAddr = switcher.selectedItem ? switcher.selectedItem.addr : "";
                            switcher.rebuildItems(true);
                            if (prevAddr !== "") {
                                for (let i = 0; i < switcher.items.length; i++) {
                                    if (switcher.items[i].addr === prevAddr) {
                                        switcher.selectedIndex = i;
                                        break;
                                    }
                                }
                            }
                        }
                    }
                } catch (e) {
                    // Keep last snapshot on transient IPC read error
                }
            }
        }
    }

    Timer {
        id: restoreRefreshTimer
        interval: 180
        repeat: false
        onTriggered: {
            Hyprland.refreshToplevels();
            switcher.triggerClientsPoll();
            Quickshell.execDetached([
                "quickshell", "ipc", "-p",
                (Quickshell.env("HOME") || "") + "/projects/ai-native-shell/shell/shell.qml",
                "call", "shell", "syncWindowState"
            ]);
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!event) return;
            const en = String(event.name || "");
            if (en === "activewindowv2") {
                const rawAddr = String(event.data || "").trim();
                if (rawAddr === "") {
                    switcher.lastActiveAddr = "";
                } else {
                    switcher.recordMruFocus(rawAddr);
                }
                Hyprland.refreshToplevels();
                switcher.triggerClientsPoll();
                return;
            }
            if (en === "closewindow") {
                switcher.removeMruAddr(event.data || "");
                Hyprland.refreshToplevels();
                switcher.triggerClientsPoll();
                return;
            }
            if (en === "openwindow" || en === "movewindow" || en === "changefloatingmode" || en === "minimized" || en.indexOf("tag") >= 0) {
                Hyprland.refreshToplevels();
                switcher.triggerClientsPoll();
                return;
            }
            if (en !== "submap") return;
            const mapName = String(event.data || "").trim();
            if (mapName === "alttab") {
                switcher._cancelled = false;
                if (!switcher.open) {
                    switcher.openBrowse(1);
                }
            } else if (mapName === "alttab_prev") {
                switcher._cancelled = false;
                if (!switcher.open) {
                    switcher.openBrowse(-1);
                }
            } else if (mapName === "alttab_cancel") {
                switcher._cancelled = true;
                switcher.cancel(true);
            } else if (mapName === "" || mapName === "reset") {
                if (switcher._cancelled) {
                    switcher._cancelled = false;
                    switcher.open = false;
                    return;
                }
                if (switcher.open) {
                    switcher.confirm(true);
                }
            }
        }
    }

    function normalizeAddr(raw) {
        if (!raw) return "";
        let s = String(raw).trim().toLowerCase();
        if (s !== "" && !s.startsWith("0x")) s = "0x" + s;
        return s;
    }

    function recordMruFocus(rawAddr) {
        const addr = switcher.normalizeAddr(rawAddr);
        if (addr === "") return;
        switcher.lastActiveAddr = addr;
        if (switcher.mruAddresses.length > 0 && switcher.mruAddresses[0] === addr) {
            return;
        }
        const next = [addr];
        for (let i = 0; i < switcher.mruAddresses.length; i++) {
            if (switcher.mruAddresses[i] !== addr) {
                next.push(switcher.mruAddresses[i]);
            }
        }
        switcher.mruAddresses = next;
    }

    function removeMruAddr(rawAddr) {
        const addr = switcher.normalizeAddr(rawAddr);
        if (addr === "") return;
        switcher.mruAddresses = switcher.mruAddresses.filter(function(a) { return a !== addr; });
        if (switcher.lastActiveAddr === addr) {
            switcher.lastActiveAddr = switcher.mruAddresses.length > 0 ? switcher.mruAddresses[0] : "";
        }
    }

    function syncMruFromClients(list) {
        if (!Array.isArray(list) || list.length === 0) return;
        const sorted = list.slice().sort(function(a, b) {
            const fa = (a && typeof a.focusHistoryID === "number") ? a.focusHistoryID : 999;
            const fb = (b && typeof b.focusHistoryID === "number") ? b.focusHistoryID : 999;
            return fa - fb;
        });
        if (switcher.mruAddresses.length === 0) {
            const init = [];
            for (let i = 0; i < sorted.length; i++) {
                const addr = switcher.normalizeAddr(sorted[i] ? sorted[i].address : "");
                if (addr !== "" && init.indexOf(addr) < 0) init.push(addr);
            }
            switcher.mruAddresses = init;
            if (init.length > 0 && switcher.lastActiveAddr === "") {
                switcher.lastActiveAddr = init[0];
            }
            return;
        }
        const next = switcher.mruAddresses.slice();
        let changed = false;
        for (let i = 0; i < sorted.length; i++) {
            const addr = switcher.normalizeAddr(sorted[i] ? sorted[i].address : "");
            if (addr !== "" && next.indexOf(addr) < 0) {
                next.push(addr);
                changed = true;
            }
        }
        if (changed) switcher.mruAddresses = next;
    }

    function focusRankFor(addr, isCurrentActive, ipcFocusHistoryId) {
        if (isCurrentActive) return -1;
        const mruIdx = switcher.mruAddresses.indexOf(addr);
        if (mruIdx >= 0) return mruIdx;
        const fid = (typeof ipcFocusHistoryId === "number") ? ipcFocusHistoryId : 999;
        return 1000 + fid;
    }

    function normalizeAppId(raw) {
        if (!raw) return "";
        return String(raw).trim().toLowerCase().replace(/\.desktop$/, "");
    }

    function toplevelAppId(tl) {
        if (!tl) return "";
        if (tl.title === "Sidr Settings" || tl.title === "Shell Settings") {
            return "sidr-settings";
        }
        if (tl.title === "Sidr Store") {
            return "sidr-store";
        }
        if (tl.wayland && tl.wayland.appId) {
            return switcher.normalizeAppId(tl.wayland.appId);
        }
        if (tl.lastIpcObject) {
            const cls = tl.lastIpcObject["initialClass"] || tl.lastIpcObject["class"] || "";
            if (cls !== "") return switcher.normalizeAppId(cls);
        }
        return "";
    }

    function lookupDesktopEntry(appId) {
        if (!appId || appId === "") return null;
        return DesktopEntries.byId(appId)
               || DesktopEntries.byId(appId + ".desktop")
               || DesktopEntries.heuristicLookup(appId);
    }

    function workspaceNameFor(tl) {
        if (!tl) return "";
        if (tl.workspace && tl.workspace.name) return String(tl.workspace.name);
        if (tl.lastIpcObject && tl.lastIpcObject.workspace && tl.lastIpcObject.workspace.name) {
            return String(tl.lastIpcObject.workspace.name);
        }
        return "";
    }

    function workspaceIdFor(tl) {
        if (!tl) return 0;
        if (tl.workspace && tl.workspace.id) return tl.workspace.id;
        if (tl.lastIpcObject && tl.lastIpcObject.workspace && tl.lastIpcObject.workspace.id) {
            return tl.lastIpcObject.workspace.id;
        }
        return 0;
    }

    function parseSpecialMinOriginMap() {
        const map = {};
        try {
            minWsFile.reload();
            const txt = String(minWsFile.text() || "");
            const lines = txt.split(/\r?\n/);
            for (let i = 0; i < lines.length; i++) {
                const parts = lines[i].split("\t");
                if (parts.length === 2) {
                    const addr = switcher.normalizeAddr(parts[0]);
                    const ws = parseInt(parts[1], 10);
                    if (addr !== "" && !isNaN(ws)) {
                        map[addr] = ws;
                    }
                }
            }
        } catch (e) {
            // Ignore missing or empty origin map
        }
        return map;
    }

    function rebuildItems(skipPoll) {
        Hyprland.refreshToplevels();
        if (!skipPoll) {
            switcher.triggerClientsPoll();
        }
        const activeWsId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const activeMonId = (Hyprland.focusedMonitor && typeof Hyprland.focusedMonitor.id === "number")
                            ? Hyprland.focusedMonitor.id
                            : -1;
        const activeAddr = (switcher.lastActiveAddr !== "")
                           ? switcher.lastActiveAddr
                           : (Hyprland.activeToplevel ? switcher.normalizeAddr(Hyprland.activeToplevel.address) : "");
        const originWsMap = switcher.parseSpecialMinOriginMap();
        const ipcByAddr = {};
        const ipcList = switcher.ipcClients || [];
        for (let c = 0; c < ipcList.length; c++) {
            const client = ipcList[c];
            if (!client || !client.address) continue;
            ipcByAddr[switcher.normalizeAddr(client.address)] = client;
        }

        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        const visibleList = [];
        const seenAddrs = {};

        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl) continue;
            const tlIpc = tl.lastIpcObject || {};
            const addr = switcher.normalizeAddr(tl.address || tlIpc.address || "");
            const ipc = (addr !== "" && ipcByAddr[addr]) ? ipcByAddr[addr] : tlIpc;
            if (ipc.mapped === false) continue;
            if (addr !== "") seenAddrs[addr] = true;

            const wsName = (ipc.workspace && ipc.workspace.name) ? String(ipc.workspace.name) : switcher.workspaceNameFor(tl);
            const wsId = (ipc.workspace && ipc.workspace.id) ? ipc.workspace.id : switcher.workspaceIdFor(tl);
            const tags = Array.isArray(ipc.tags) ? ipc.tags : [];
            const hasMinTag = tags.indexOf("sidr-minimized") >= 0 || tags.indexOf("sidr-minimized*") >= 0;
            const isSpecialMin = (wsName === "special:minimized");
            const isMin = isSpecialMin || !!ipc.hidden || hasMinTag;

            // Strict active workspace & active monitor isolation (include unmapped special:minimized fallback)
            if (isSpecialMin) {
                if (originWsMap[addr] !== undefined && originWsMap[addr] !== activeWsId) continue;
            } else {
                if (wsName.startsWith("special:") || wsId !== activeWsId) continue;
                if (activeMonId >= 0 && typeof ipc.monitor === "number" && ipc.monitor !== activeMonId) continue;
            }

            const aid = switcher.toplevelAppId(tl);
            if (ipc.acceptsInput === false && aid === "" && !tl.title) continue;

            const entry = switcher.lookupDesktopEntry(aid);
            const isCurrentActive = (!isMin) && ((activeAddr !== "" && addr === activeAddr) || (activeAddr === "" && !!tl.activated));
            const focusId = switcher.focusRankFor(addr, isCurrentActive, ipc.focusHistoryID);

            visibleList.push({
                tl: tl,
                addr: addr,
                waylandHandle: tl.wayland ? tl.wayland : null,
                appId: aid,
                entry: entry,
                displayName: (entry && entry.name) ? entry.name : (aid || "Window"),
                title: tl.title || ipc.title || ((entry && entry.name) ? entry.name : (aid || "Window")),
                wsId: isSpecialMin ? activeWsId : wsId,
                wsName: wsName,
                minimized: isMin,
                isCurrentActive: isCurrentActive,
                focusHistoryID: focusId
            });
        }

        // Merge any minimized/hidden windows from hyprctl clients -j that Hyprland.toplevels omitted
        for (let k = 0; k < ipcList.length; k++) {
            const c = ipcList[k];
            if (!c || c.mapped === false || !c.address) continue;
            const addr = switcher.normalizeAddr(c.address);
            if (addr === "" || seenAddrs[addr]) continue;
            seenAddrs[addr] = true;

            const wsName = (c.workspace && c.workspace.name) ? String(c.workspace.name) : "";
            const wsId = (c.workspace && c.workspace.id) ? c.workspace.id : 0;
            const tags = Array.isArray(c.tags) ? c.tags : [];
            const hasMinTag = tags.indexOf("sidr-minimized") >= 0 || tags.indexOf("sidr-minimized*") >= 0;
            const isSpecialMin = (wsName === "special:minimized");
            const isMin = isSpecialMin || !!c.hidden || hasMinTag;

            if (isSpecialMin) {
                if (originWsMap[addr] !== undefined && originWsMap[addr] !== activeWsId) continue;
            } else {
                if (wsName.startsWith("special:") || wsId !== activeWsId) continue;
                if (activeMonId >= 0 && typeof c.monitor === "number" && c.monitor !== activeMonId) continue;
            }

            const aid = switcher.normalizeAppId(c.initialClass || c.class || "");
            const entry = switcher.lookupDesktopEntry(aid);
            const isCurrentActive = (!isMin) && (activeAddr !== "" && addr === activeAddr);
            const focusId = switcher.focusRankFor(addr, isCurrentActive, c.focusHistoryID);

            visibleList.push({
                tl: null,
                addr: addr,
                waylandHandle: null,
                appId: aid,
                entry: entry,
                displayName: (entry && entry.name) ? entry.name : (aid || "Window"),
                title: c.title || ((entry && entry.name) ? entry.name : (aid || "Window")),
                wsId: isSpecialMin ? activeWsId : wsId,
                wsName: wsName,
                minimized: isMin,
                isCurrentActive: isCurrentActive,
                focusHistoryID: focusId
            });
        }

        visibleList.sort(function(a, b) {
            if (a.isCurrentActive !== b.isCurrentActive) return a.isCurrentActive ? -1 : 1;
            if (a.minimized !== b.minimized) return a.minimized ? 1 : -1;
            return a.focusHistoryID - b.focusHistoryID;
        });

        switcher.items = visibleList;
    }

    // Open preview panel immediately and highlight candidate WITHOUT switching windows yet
    function openBrowse(delta) {
        switcher.rebuildItems();
        const len = switcher.items.length;
        if (len === 0) {
            switcher.open = false;
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.submap(\"reset\")" : "submap reset");
            return;
        }
        if (len === 1) {
            switcher.selectedIndex = 0;
        } else if (delta >= 0) {
            switcher.selectedIndex = 1;
        } else {
            switcher.selectedIndex = len - 1;
        }
        switcher.open = true;
    }

    function openOrStep(delta) {
        if (!switcher.open) {
            switcher.openBrowse(delta);
            return;
        }
        const len = switcher.items.length;
        if (len === 0) {
            switcher.cancel(false);
            return;
        }
        switcher.selectedIndex = ((switcher.selectedIndex + delta) % len + len) % len;
    }

    function stepRow(rowDelta) {
        if (!switcher.open) {
            switcher.openBrowse(rowDelta >= 0 ? 1 : -1);
            return;
        }
        const len = switcher.items.length;
        if (len <= 1) return;
        const cols = switcher.gridColumns;
        const nextIdx = switcher.selectedIndex + (rowDelta * cols);
        if (nextIdx >= 0 && nextIdx < len) {
            switcher.selectedIndex = nextIdx;
        } else {
            switcher.selectedIndex = ((nextIdx % len) + len) % len;
        }
    }

    function startReverse() {
        if (!switcher.open) {
            switcher.openBrowse(-1);
            return;
        }
        const len = switcher.items.length;
        if (len > 0) {
            switcher.selectedIndex = ((switcher.selectedIndex - 1) % len + len) % len;
        }
    }

    function focusRecord(rec) {
        if (!rec) return;
        const tl = rec.tl;
        const addr = rec.addr || switcher.normalizeAddr(tl ? tl.address : "");
        if (addr !== "") {
            const targetWs = rec.wsId || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1);

            // Exit exclusive fullscreen (mode 2) on sibling windows on the same workspace so target appears on top
            const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
            for (let i = 0; i < tls.length; i++) {
                const other = tls[i];
                if (!other || other === tl || !other.lastIpcObject) continue;
                const otherWs = switcher.workspaceIdFor(other);
                const otherFs = other.lastIpcObject.fullscreen || 0;
                if (otherWs === targetWs && otherFs === 2) {
                    const oAddr = switcher.normalizeAddr(other.address || "");
                    if (oAddr !== "") {
                        Hyprland.dispatch(Hyprland.usingLua
                                          ? ("hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\", window = \"address:" + oAddr + "\" })")
                                          : ("fullscreen 0"));
                    }
                }
            }

            if (rec.minimized) {
                if (rec.wsName === "special:minimized" || !Hyprland.usingLua) {
                    Quickshell.execDetached([
                        (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/restore-minimized.sh",
                        "address:" + addr
                    ]);
                } else {
                    const restoreArg = "address:" + addr;
                    Hyprland.dispatch(
                        "function() if hl and hl.plugin and hl.plugin.sidr and hl.plugin.sidr.restore then hl.plugin.sidr.restore('"
                        + restoreArg
                        + "') else hl.dsp.exec_cmd(os.getenv('HOME')..'/.config/hypr/scripts/restore-minimized.sh "
                        + restoreArg
                        + "') end hl.dsp.focus({ window = '" + restoreArg + "' }) hl.dsp.window.alter_zorder({ mode = 'top', window = '" + restoreArg + "' }) end"
                    );
                }
                restoreRefreshTimer.restart();
                return;
            }

            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + addr + "\" })");
                Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", window = \"address:" + addr + "\" })");
            } else {
                Hyprland.dispatch("focuswindow address:" + addr);
                Hyprland.dispatch("alterzorder top,address:" + addr);
            }
        } else if (tl && tl.wayland) {
            tl.wayland.activate();
        }
    }

    function confirm(fromSubmapEvent) {
        const rec = switcher.selectedItem;
        switcher.open = false;
        if (!fromSubmapEvent) {
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.submap(\"reset\")" : "submap reset");
        }
        if (rec) {
            if (rec.addr) {
                switcher.recordMruFocus(rec.addr);
            }
            switcher.focusRecord(rec);
        }
    }

    function cancel(fromSubmapEvent) {
        switcher.open = false;
        if (!fromSubmapEvent) {
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.submap(\"reset\")" : "submap reset");
        }
    }

    visible: switcher.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-switcher"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Item {
        anchors.fill: parent

        // Click outside cancels switcher and leaves original window focused
        MouseArea {
            anchors.fill: parent
            onClicked: switcher.cancel(false)
        }

        StyledRect {
            id: hudCard
            anchors.centerIn: parent
            variant: "popup"
            radius: 22
            implicitWidth: Math.min(Math.max(360, hudCol.implicitWidth + Tokens.spaceLg * 2), switcher.width - 64)
            implicitHeight: Math.min(hudCol.implicitHeight + Tokens.spaceLg * 2, switcher.height - 64)
            scale: switcher.open ? 1.0 : 0.96
            opacity: switcher.open ? 1.0 : 0.0

            Behavior on scale {
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }

            Behavior on opacity {
                NumberAnimation { duration: Tokens.animFast }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                id: hudCol
                anchors.centerIn: parent
                spacing: Tokens.spaceMd

                GridLayout {
                    id: cardGrid
                    Layout.alignment: Qt.AlignHCenter
                    columns: switcher.gridColumns
                    columnSpacing: switcher.cardSpacing
                    rowSpacing: switcher.cardSpacing

                    Repeater {
                        model: switcher.items

                        delegate: Item {
                            id: cardSlot
                            required property var modelData
                            required property int index
                            readonly property bool isSelected: cardSlot.index === switcher.selectedIndex

                            implicitWidth: switcher.cardWidth
                            implicitHeight: switcher.cardHeight
                            scale: cardSlot.isSelected ? 1.03 : 1.0
                            z: cardSlot.isSelected ? 2 : 1

                            Behavior on scale {
                                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
                            }

                            Rectangle {
                                id: tileBg
                                anchors.fill: parent
                                radius: 14
                                color: cardSlot.isSelected
                                       ? "#26ffffff"
                                       : (cardMouse.containsMouse ? "#1affffff" : "#0effffff")
                                border.width: cardSlot.isSelected ? 2 : 1
                                border.color: cardSlot.isSelected ? Tokens.accentMauve : Tokens.rimHighlight
                                opacity: cardSlot.modelData.minimized ? 0.84 : 1.0

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }
                                Behavior on border.color { ColorAnimation { duration: Tokens.animFast } }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 6

                                    // Compact header: app icon + title + MIN indicator
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Item {
                                            implicitWidth: 18
                                            implicitHeight: 18

                                            IconImage {
                                                id: smallIcon
                                                anchors.centerIn: parent
                                                implicitSize: 18
                                                asynchronous: false
                                                source: (cardSlot.modelData.entry && cardSlot.modelData.entry.icon)
                                                        ? Quickshell.iconPath(cardSlot.modelData.entry.icon, "application-x-executable")
                                                        : Quickshell.iconPath(cardSlot.modelData.appId, "application-x-executable")
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                visible: smallIcon.status !== Image.Ready
                                                text: "󰣆"
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 14
                                                color: cardSlot.isSelected ? Tokens.accentMauve : Tokens.text
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: cardSlot.modelData.title
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: cardSlot.isSelected ? Font.Bold : Font.Medium
                                            color: cardSlot.isSelected ? Tokens.text : Tokens.subtext1
                                        }

                                        Rectangle {
                                            visible: cardSlot.modelData.minimized
                                            radius: 6
                                            color: Tokens.yellow
                                            implicitHeight: 16
                                            implicitWidth: minTxt.implicitWidth + 8

                                            Text {
                                                id: minTxt
                                                anchors.centerIn: parent
                                                text: "MIN"
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 9
                                                font.weight: Font.Bold
                                                color: Tokens.warningForeground
                                            }
                                        }
                                    }

                                    // Live Wayland thumbnail preview box
                                    Item {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 10
                                            color: Tokens.base
                                            border.width: 1
                                            border.color: Tokens.rimSubtle

                                            IconImage {
                                                id: largeIcon
                                                anchors.centerIn: parent
                                                implicitSize: 44
                                                asynchronous: false
                                                opacity: cardSlot.modelData.minimized ? 0.90 : 0.72
                                                source: (cardSlot.modelData.entry && cardSlot.modelData.entry.icon)
                                                        ? Quickshell.iconPath(cardSlot.modelData.entry.icon, "application-x-executable")
                                                        : Quickshell.iconPath(cardSlot.modelData.appId, "application-x-executable")
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                visible: largeIcon.status !== Image.Ready
                                                text: "󰣆"
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 32
                                                color: cardSlot.isSelected ? Tokens.accentMauve : Tokens.subtext0
                                            }
                                        }

                                        ScreencopyView {
                                            id: livePreview
                                            anchors.fill: parent
                                            anchors.margins: 1
                                            captureSource: cardSlot.modelData.waylandHandle
                                            live: switcher.open && !cardSlot.modelData.minimized
                                            paintCursor: false
                                            visible: switcher.open && !cardSlot.modelData.minimized && cardSlot.modelData.waylandHandle !== null && livePreview.hasContent
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: cardMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: switcher.selectedIndex = cardSlot.index
                                onClicked: {
                                    switcher.selectedIndex = cardSlot.index;
                                    switcher.confirm(false);
                                }
                            }
                        }
                    }
                }

                // Selected window details + workspace badge footer
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    StyledRect {
                        visible: switcher.selectedItem !== null
                        variant: "pill"
                        implicitHeight: 20
                        implicitWidth: badgeTxt.implicitWidth + Tokens.spaceSm * 2

                        Text {
                            id: badgeTxt
                            anchors.centerIn: parent
                            text: (switcher.selectedItem && switcher.selectedItem.minimized)
                                  ? "MINIMIZED"
                                  : ("WS " + (switcher.selectedItem ? switcher.selectedItem.wsId : 1))
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: (switcher.selectedItem && switcher.selectedItem.minimized) ? Tokens.yellow : Tokens.accentMauve
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: switcher.selectedItem ? switcher.selectedItem.title : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.Medium
                        color: Tokens.text
                    }

                    Text {
                        text: "Tab / Arrows • Release Alt to switch • Esc cancel"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: Tokens.overlay0
                    }
                }
            }
        }
    }
}
