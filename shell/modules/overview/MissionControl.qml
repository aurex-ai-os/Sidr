pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import "../../themes"
import "../../components"

PanelWindow {
    id: overviewWin

    property var configStore: null
    property bool open: false

    signal closeRequested()

    property int activeWsId: 1
    property string initialFocusedAddr: ""
    property int monX: 0
    property int monY: 0
    property int monW: 1920
    property int monH: 1080
    property bool hyprbarsLoaded: false

    property var rawClients: []
    property var rawWorkspaces: []
    property var workspaceStrip: []
    property var workspaceGroups: []
    property var flatCards: []
    property int selectedIndex: 0
    property int firstEmptyWsId: 2

    // Drag-and-drop state (root overlay coordinates)
    property string draggingAddr: ""
    property string draggingTitle: ""
    property string draggingIconSource: ""
    property bool isDraggingCard: false
    property real dragCurX: 0
    property real dragCurY: 0
    property int hoveredDropWs: -1

    visible: overviewWin.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-overview"
    WlrLayershell.keyboardFocus: overviewWin.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function normalizeAddr(addr) {
        if (!addr) return "";
        const s = String(addr).trim().toLowerCase();
        return s.startsWith("0x") ? s : ("0x" + s);
    }

    function normalizeAppId(raw) {
        if (!raw) return "";
        return String(raw).trim().toLowerCase().replace(/\.desktop$/, "");
    }

    function resolveAppIcon(appClass, title) {
        if (title === "Sidr Settings" || title === "Shell Settings") {
            return Quickshell.iconPath("sidr-settings", "preferences-system");
        }
        if (title === "Sidr Store") {
            return Quickshell.iconPath("sidr-store", "system-software-install");
        }
        const norm = overviewWin.normalizeAppId(appClass);
        const entry = norm !== ""
                      ? (DesktopEntries.byId(norm)
                         || DesktopEntries.byId(norm + ".desktop")
                         || DesktopEntries.heuristicLookup(norm))
                      : null;
        if (entry && entry.icon) {
            return Quickshell.iconPath(entry.icon, "application-x-executable");
        }
        if (norm !== "") {
            return Quickshell.iconPath(norm, "application-x-executable");
        }
        return Quickshell.iconPath("application-x-executable", true);
    }

    function show() {
        overviewWin.draggingAddr = "";
        overviewWin.isDraggingCard = false;
        overviewWin.hoveredDropWs = -1;
        overviewWin.selectedIndex = 0;
        overviewWin.open = true;
        overviewWin.refreshOverview();
        Qt.callLater(function() {
            if (overviewWin.open && focusItem) {
                focusItem.forceActiveFocus();
            }
        });
    }

    function hide() {
        overviewWin.draggingAddr = "";
        overviewWin.isDraggingCard = false;
        overviewWin.hoveredDropWs = -1;
        overviewWin.open = false;
        overviewWin.rawClients = [];
        overviewWin.rawWorkspaces = [];
        overviewWin.workspaceStrip = [];
        overviewWin.workspaceGroups = [];
        overviewWin.flatCards = [];
        overviewWin.closeRequested();
    }

    function toggle() {
        if (overviewWin.open) {
            overviewWin.hide();
        } else {
            overviewWin.show();
        }
    }

    function refreshOverview() {
        if (!overviewWin.open) return;
        Hyprland.refreshToplevels();
        if (!stateQueryProc.running) {
            stateQueryProc.running = true;
        }
    }

    function switchWorkspace(wsId) {
        if (!wsId || wsId < 1) return;
        const sameWs = (wsId === overviewWin.activeWsId);
        overviewWin.hide();
        if (!sameWs) {
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsId + " })");
            } else {
                Hyprland.dispatch("workspace " + wsId);
            }
        }
    }

    function activateWindow(addr, wsId) {
        if (!addr) return;
        const cleanAddr = overviewWin.normalizeAddr(addr);
        const sameWs = (!wsId || wsId < 1 || wsId === overviewWin.activeWsId);
        const sameWin = (cleanAddr !== "" && cleanAddr === overviewWin.initialFocusedAddr);
        overviewWin.hide();
        if (!sameWs) {
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsId + " })");
            } else {
                Hyprland.dispatch("workspace " + wsId);
            }
        }
        if (!(sameWs && sameWin)) {
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + cleanAddr + "\" })");
                Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", window = \"address:" + cleanAddr + "\" })");
            } else {
                Hyprland.dispatch("focuswindow address:" + cleanAddr);
                Hyprland.dispatch("alterzorder top,address:" + cleanAddr);
            }
        }
    }

    function closeWindow(addr) {
        if (!addr) return;
        const cleanAddr = overviewWin.normalizeAddr(addr);
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.window.close({ window = \"address:" + cleanAddr + "\" })");
        } else {
            Hyprland.dispatch("closewindow address:" + cleanAddr);
        }
        mutateRefreshTimer.restart();
    }

    function moveWindowToWorkspace(addr, wsId) {
        if (!addr || !wsId || wsId < 1) return;
        const cleanAddr = overviewWin.normalizeAddr(addr);
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.window.move({ workspace = " + wsId + ", silent = true, window = \"address:" + cleanAddr + "\" })");
        } else {
            Hyprland.dispatch("movetoworkspacesilent " + wsId + ",address:" + cleanAddr);
        }
        mutateRefreshTimer.restart();
    }

    function applyLayoutPreset(mode) {
        const clients = overviewWin.rawClients || [];
        const wsTargets = [];
        for (let i = 0; i < clients.length; i++) {
            const c = clients[i];
            if (!c || c.mapped === false || c.hidden) continue;
            const cWsId = (c.workspace && c.workspace.id) ? c.workspace.id : 0;
            const cWsName = (c.workspace && c.workspace.name) ? String(c.workspace.name) : "";
            if (cWsName.startsWith("special:")) continue;
            if (cWsId === overviewWin.activeWsId && c.address) {
                wsTargets.push(c);
            }
        }
        if (wsTargets.length === 0) return;

        const barH = (overviewWin.configStore && overviewWin.configStore.panelHeight)
                     ? overviewWin.configStore.panelHeight
                     : Tokens.panelHeight;
        const isBottomBar = overviewWin.configStore && overviewWin.configStore.barPosition === "bottom";
        const topReserved = isBottomBar ? 12 : (barH + Tokens.panelMarginTop + 10);
        const hyprbarPad = overviewWin.hyprbarsLoaded ? 28 : 0;
        const workX = overviewWin.monX + 20;
        const workY = overviewWin.monY + topReserved + hyprbarPad;
        const workW = Math.max(640, overviewWin.monW - 40);
        const workH = Math.max(420, overviewWin.monH - topReserved - hyprbarPad - 20);

        for (let i = 0; i < wsTargets.length; i++) {
            const win = wsTargets[i];
            const sel = "address:" + overviewWin.normalizeAddr(win.address);
            const fs = win.fullscreen || 0;
            const tags = Array.isArray(win.tags) ? win.tags : [];

            if (fs === 1) {
                Hyprland.dispatch(Hyprland.usingLua
                                  ? ("hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"unset\", window = \"" + sel + "\" })")
                                  : ("fullscreenstate 0 0"));
            } else if (fs === 2) {
                Hyprland.dispatch(Hyprland.usingLua
                                  ? ("hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\", window = \"" + sel + "\" })")
                                  : ("fullscreen 0"));
            }
            if (tags.indexOf("maximized") >= 0) {
                Hyprland.dispatch("hl.dsp.window.tag({ tag = \"-maximized\", window = \"" + sel + "\" })");
            }
            if (tags.indexOf("snapped") >= 0) {
                Hyprland.dispatch("hl.dsp.window.tag({ tag = \"-snapped\", window = \"" + sel + "\" })");
            }
            if (tags.indexOf("compact-bar") >= 0) {
                Hyprland.dispatch("hl.dsp.window.tag({ tag = \"-compact-bar\", window = \"" + sel + "\" })");
            }

            if (mode === "split") {
                if (win.floating) {
                    Hyprland.dispatch(Hyprland.usingLua
                                      ? ("hl.dsp.window.float({ action = \"unset\", window = \"" + sel + "\" })")
                                      : ("settiled " + sel));
                }
            } else if (mode === "centered") {
                if (!win.floating) {
                    Hyprland.dispatch(Hyprland.usingLua
                                      ? ("hl.dsp.window.float({ action = \"set\", window = \"" + sel + "\" })")
                                      : ("setfloating " + sel));
                }
                const targetW = Math.min(1200, workW);
                const targetH = Math.min(760, workH);
                const step = (wsTargets.length > 1) ? (i % 6) : 0;
                const offsetX = Math.round((step - (Math.min(wsTargets.length, 6) - 1) / 2) * 28);
                const offsetY = Math.round((step - (Math.min(wsTargets.length, 6) - 1) / 2) * 20);
                const cx = Math.max(workX, Math.min(workX + workW - targetW, workX + Math.round((workW - targetW) / 2) + offsetX));
                const cy = Math.max(workY, Math.min(workY + workH - targetH, workY + Math.round((workH - targetH) / 2) + offsetY));
                if (Hyprland.usingLua) {
                    Hyprland.dispatch("hl.dsp.window.resize({ x = " + targetW + ", y = " + targetH + ", relative = false, window = \"" + sel + "\" })");
                    Hyprland.dispatch("hl.dsp.window.move({ x = " + cx + ", y = " + cy + ", relative = false, window = \"" + sel + "\" })");
                    Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", window = \"" + sel + "\" })");
                }
            } else if (mode === "cascade") {
                if (!win.floating) {
                    Hyprland.dispatch(Hyprland.usingLua
                                      ? ("hl.dsp.window.float({ action = \"set\", window = \"" + sel + "\" })")
                                      : ("setfloating " + sel));
                }
                const cw = Math.min(1040, Math.max(620, Math.round(workW * 0.64)));
                const ch = Math.min(680, Math.max(420, Math.round(workH * 0.72)));
                const step = i % 7;
                const cx = Math.min(workX + workW - cw, workX + 36 + step * 42);
                const cy = Math.min(workY + workH - ch, workY + 24 + step * 34);
                if (Hyprland.usingLua) {
                    Hyprland.dispatch("hl.dsp.window.resize({ x = " + cw + ", y = " + ch + ", relative = false, window = \"" + sel + "\" })");
                    Hyprland.dispatch("hl.dsp.window.move({ x = " + cx + ", y = " + cy + ", relative = false, window = \"" + sel + "\" })");
                    Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", window = \"" + sel + "\" })");
                }
            }
        }

        mutateRefreshTimer.restart();
    }

    function rebuildLayout() {
        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        const tlMap = {};
        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl) continue;
            const norm = overviewWin.normalizeAddr(tl.address);
            if (norm !== "") {
                tlMap[norm] = tl;
            }
        }

        const wsWindowsMap = {};
        const occupiedIds = {};
        const clients = overviewWin.rawClients || [];
        for (let i = 0; i < clients.length; i++) {
            const c = clients[i];
            if (!c || c.mapped === false || c.hidden) continue;
            const wsObj = c.workspace || {};
            const wsId = wsObj.id || 0;
            const wsName = String(wsObj.name || "");
            if (wsId < 1 || wsName.startsWith("special:")) continue;

            const addr = overviewWin.normalizeAddr(c.address);
            if (addr === "") continue;
            const tl = tlMap[addr] || null;
            const waylandHandle = (tl && tl.wayland) ? tl.wayland : null;
            const cls = c["class"] || c["initialClass"] || "";
            const title = c.title || cls || "Window";
            const sz = Array.isArray(c.size) ? c.size : [960, 600];
            const at = Array.isArray(c.at) ? c.at : [0, 0];

            const cardObj = {
                addr: addr,
                wsId: wsId,
                appClass: cls,
                title: title,
                iconSource: overviewWin.resolveAppIcon(cls, title),
                waylandHandle: waylandHandle,
                winX: Number(at[0] || 0),
                winY: Number(at[1] || 0),
                winW: Math.max(240, Number(sz[0] || 960)),
                winH: Math.max(180, Number(sz[1] || 600)),
                floating: !!c.floating,
                focusHistoryID: Number(c.focusHistoryID || 99)
            };
            if (!wsWindowsMap[wsId]) wsWindowsMap[wsId] = [];
            wsWindowsMap[wsId].push(cardObj);
            occupiedIds[wsId] = true;
        }

        // Build numbered workspace strip (1..5 + any extra occupied workspaces)
        const stripIdsMap = {};
        for (let id = 1; id <= 5; id++) stripIdsMap[id] = true;
        stripIdsMap[overviewWin.activeWsId] = true;
        const rWs = overviewWin.rawWorkspaces || [];
        for (let i = 0; i < rWs.length; i++) {
            const w = rWs[i];
            if (w && w.id >= 1 && (w.windows > 0 || occupiedIds[w.id])) {
                stripIdsMap[w.id] = true;
            }
        }
        const stripIds = Object.keys(stripIdsMap).map(function(k) { return parseInt(k, 10); }).sort(function(a, b) { return a - b; });

        // First empty workspace ID for '+' jump button
        let nextEmpty = 1;
        while (occupiedIds[nextEmpty] || nextEmpty === overviewWin.activeWsId) {
            nextEmpty++;
            if (nextEmpty > 12) {
                nextEmpty = stripIds.length > 0 ? stripIds[stripIds.length - 1] + 1 : 2;
                break;
            }
        }
        overviewWin.firstEmptyWsId = nextEmpty;

        // Pack window cards cleanly without overlap per occupied workspace (active workspace first)
        const groupIds = Object.keys(wsWindowsMap).map(function(k) { return parseInt(k, 10); }).sort(function(a, b) {
            if (a === overviewWin.activeWsId) return -1;
            if (b === overviewWin.activeWsId) return 1;
            return a - b;
        });

        const stageW = Math.max(760, (overviewWin.width > 0 ? overviewWin.width : overviewWin.monW) - 112);
        const multiGroup = groupIds.length > 1;
        const totalStageH = overviewWin.height > 0 ? overviewWin.height : overviewWin.monH;
        const availStageH = Math.max(360, totalStageH - 230);
        const perGroupMaxH = multiGroup ? Math.max(250, Math.floor((availStageH - 40) / Math.min(groupIds.length, 2))) : availStageH;
        const gap = 18;

        const groups = [];
        const groupByWs = {};
        const flat = [];
        let flatCounter = 0;

        for (let g = 0; g < groupIds.length; g++) {
            const wsId = groupIds[g];
            const wins = wsWindowsMap[wsId].slice().sort(function(a, b) {
                return a.focusHistoryID - b.focusHistoryID;
            });
            const n = wins.length;
            const cols = n === 1 ? 1 : (n === 2 ? 2 : (n <= 4 ? 2 : (n <= 6 ? 3 : 4)));
            const rowCount = Math.ceil(n / cols);
            const maxRowH = Math.max(150, Math.floor((perGroupMaxH - 36 - (rowCount - 1) * gap) / rowCount));

            const packedCards = [];
            let curY = 0;

            // Uniform aligned column geometry per group when multi-row, preserving average aspect cleanly
            let avgAsp = 0;
            for (let k = 0; k < n; k++) {
                avgAsp += Math.max(0.88, Math.min(1.95, wins[k].winW / wins[k].winH));
            }
            avgAsp = avgAsp / Math.max(1, n);
            const useUniformGrid = rowCount > 1;
            const singleScaleLimit = (n === 1) ? 0.62 : 0.94;
            const gridRowUsableW = stageW * singleScaleLimit - (cols - 1) * gap;
            const gridCardH = Math.max(145, Math.min(maxRowH, Math.floor(gridRowUsableW / Math.max(0.8, cols * avgAsp))));
            const gridCardW = Math.round(gridCardH * avgAsp);

            for (let r = 0; r < rowCount; r++) {
                const startIdx = r * cols;
                const endIdx = Math.min(n, startIdx + cols);
                const rowWins = wins.slice(startIdx, endIdx);

                let rowH = gridCardH;
                const cardWidths = [];
                let totalRowW = (rowWins.length - 1) * gap;

                if (useUniformGrid) {
                    for (let k = 0; k < rowWins.length; k++) {
                        cardWidths.push(gridCardW);
                        totalRowW += gridCardW;
                    }
                } else {
                    let sumAspect = 0;
                    const aspects = [];
                    for (let k = 0; k < rowWins.length; k++) {
                        const asp = Math.max(0.85, Math.min(1.95, rowWins[k].winW / rowWins[k].winH));
                        aspects.push(asp);
                        sumAspect += asp;
                    }
                    const usableRowW = stageW * singleScaleLimit - (rowWins.length - 1) * gap;
                    rowH = Math.max(145, Math.min(maxRowH, Math.floor(usableRowW / Math.max(0.8, sumAspect))));
                    for (let k = 0; k < rowWins.length; k++) {
                        const cw = Math.round(rowH * aspects[k]);
                        cardWidths.push(cw);
                        totalRowW += cw;
                    }
                }

                let curX = Math.max(0, Math.round((stageW - totalRowW) / 2));
                for (let k = 0; k < rowWins.length; k++) {
                    const card = Object.assign({}, rowWins[k]);
                    card.x = curX;
                    card.y = curY;
                    card.cardW = cardWidths[k];
                    card.cardH = rowH;
                    card.flatIdx = flatCounter++;
                    packedCards.push(card);
                    flat.push(card);
                    curX += cardWidths[k] + gap;
                }
                curY += rowH + gap;
            }

            const grpObj = {
                wsId: wsId,
                active: wsId === overviewWin.activeWsId,
                windowCount: wins.length,
                stageW: stageW,
                stageH: Math.max(160, curY - gap),
                cards: packedCards
            };
            groups.push(grpObj);
            groupByWs[wsId] = grpObj;
        }

        // Build clean non-overlapping Space strip thumbnails directly from packed card geometry
        const stripList = [];
        for (let i = 0; i < stripIds.length; i++) {
            const id = stripIds[i];
            const grp = groupByWs[id];
            const miniRects = [];
            if (grp && grp.cards.length > 0) {
                let minX = grp.stageW, minY = grp.stageH, maxX = 0, maxY = 0;
                for (let j = 0; j < grp.cards.length; j++) {
                    const c = grp.cards[j];
                    if (c.x < minX) minX = c.x;
                    if (c.y < minY) minY = c.y;
                    if (c.x + c.cardW > maxX) maxX = c.x + c.cardW;
                    if (c.y + c.cardH > maxY) maxY = c.y + c.cardH;
                }
                const spanW = Math.max(1, maxX - minX);
                const spanH = Math.max(1, maxY - minY);
                for (let j = 0; j < grp.cards.length; j++) {
                    const c = grp.cards[j];
                    miniRects.push({
                        relX: (c.x - minX) / spanW,
                        relY: (c.y - minY) / spanH,
                        relW: c.cardW / spanW,
                        relH: c.cardH / spanH
                    });
                }
            }
            stripList.push({
                wsId: id,
                active: id === overviewWin.activeWsId,
                windowCount: grp ? grp.windowCount : 0,
                miniRects: miniRects
            });
        }
        overviewWin.workspaceStrip = stripList;

        overviewWin.workspaceGroups = groups;
        overviewWin.flatCards = flat;
        if (flat.length === 0) {
            overviewWin.selectedIndex = 0;
        } else if (overviewWin.selectedIndex >= flat.length) {
            overviewWin.selectedIndex = flat.length - 1;
        }
    }

    onWidthChanged: if (overviewWin.open && overviewWin.rawClients.length > 0) overviewWin.rebuildLayout()
    onHeightChanged: if (overviewWin.open && overviewWin.rawClients.length > 0) overviewWin.rebuildLayout()

    Connections {
        target: Hyprland
        enabled: overviewWin.open
        function onRawEvent(event) {
            const n = event ? event.name : "";
            if (n === "workspace" || n === "workspacev2"
                || n === "openwindow" || n === "closewindow"
                || n === "movewindow" || n === "movewindowv2") {
                mutateRefreshTimer.restart();
            }
        }
    }

    Timer {
        id: mutateRefreshTimer
        interval: 65
        repeat: false
        onTriggered: overviewWin.refreshOverview()
    }

    Process {
        id: stateQueryProc
        command: [
            "sh",
            "-c",
            "hyprctl monitors -j; echo '___SEP___'; hyprctl activeworkspace -j; echo '___SEP___'; hyprctl workspaces -j; echo '___SEP___'; hyprctl clients -j; echo '___SEP___'; hyprctl plugins list; echo '___SEP___'; hyprctl activewindow -j"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const sections = (text || "").split("___SEP___");
                if (sections.length < 4) return;
                try {
                    const mons = JSON.parse(sections[0].trim() || "[]");
                    const actWs = JSON.parse(sections[1].trim() || "{}");
                    const wss = JSON.parse(sections[2].trim() || "[]");
                    const cls = JSON.parse(sections[3].trim() || "[]");
                    const plug = sections.length >= 5 ? sections[4] : "";
                    const actWin = sections.length >= 6 ? JSON.parse(sections[5].trim() || "{}") : {};

                    overviewWin.hyprbarsLoaded = plug.toLowerCase().indexOf("hyprbars") >= 0;
                    overviewWin.initialFocusedAddr = (actWin && actWin.address) ? overviewWin.normalizeAddr(actWin.address) : "";
                    if (actWs && actWs.id >= 1) {
                        overviewWin.activeWsId = actWs.id;
                    }
                    if (Array.isArray(mons) && mons.length > 0) {
                        let targetMon = mons[0];
                        for (let i = 0; i < mons.length; i++) {
                            if (mons[i].focused) {
                                targetMon = mons[i];
                                break;
                            }
                        }
                        overviewWin.monX = Number(targetMon.x || 0);
                        overviewWin.monY = Number(targetMon.y || 0);
                        overviewWin.monW = Math.max(640, Number(targetMon.width || 1920));
                        overviewWin.monH = Math.max(480, Number(targetMon.height || 1080));
                    }
                    overviewWin.rawWorkspaces = Array.isArray(wss) ? wss : [];
                    overviewWin.rawClients = Array.isArray(cls) ? cls : [];
                    overviewWin.rebuildLayout();
                } catch (e) {
                    // Ignore malformed snapshot pulse
                }
            }
        }
    }

    // Active-only overlay tree so ScreencopyView & visuals consume 0 MB / 0% GPU when closed
    Item {
        id: focusItem
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            if (overviewWin.isDraggingCard) {
                overviewWin.draggingAddr = "";
                overviewWin.isDraggingCard = false;
                overviewWin.hoveredDropWs = -1;
            } else {
                overviewWin.hide();
            }
        }

        Keys.onPressed: function(event) {
            if (!overviewWin.open) return;
            const total = overviewWin.flatCards.length;

            if (event.key === Qt.Key_Tab || event.key === Qt.Key_Right || event.key === Qt.Key_Down) {
                event.accepted = true;
                if (total > 0) {
                    overviewWin.selectedIndex = (overviewWin.selectedIndex + 1) % total;
                }
                return;
            }
            if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
                event.accepted = true;
                if (total > 0) {
                    overviewWin.selectedIndex = (overviewWin.selectedIndex - 1 + total) % total;
                }
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                if (total > 0) {
                    const idx = Math.max(0, Math.min(total - 1, overviewWin.selectedIndex));
                    const chosen = overviewWin.flatCards[idx];
                    if (chosen) {
                        overviewWin.activateWindow(chosen.addr, chosen.wsId);
                    }
                }
                return;
            }
            if (event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace) {
                event.accepted = true;
                if (total > 0) {
                    const idx = Math.max(0, Math.min(total - 1, overviewWin.selectedIndex));
                    const chosen = overviewWin.flatCards[idx];
                    if (chosen) {
                        overviewWin.closeWindow(chosen.addr);
                    }
                }
                return;
            }
            if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                event.accepted = true;
                const targetWs = (event.key - Qt.Key_1) + 1;
                if ((event.modifiers & Qt.ShiftModifier) && total > 0) {
                    const idx = Math.max(0, Math.min(total - 1, overviewWin.selectedIndex));
                    const chosen = overviewWin.flatCards[idx];
                    if (chosen) {
                        overviewWin.moveWindowToWorkspace(chosen.addr, targetWs);
                    }
                } else {
                    overviewWin.switchWorkspace(targetWs);
                }
            }
        }

        Loader {
            id: overviewContentLoader
            anchors.fill: parent
            active: overviewWin.open

            sourceComponent: Item {
                id: rootStage
                anchors.fill: parent

                // Dimmed glass backdrop (rgba(10, 12, 16, 0.62) over Hyprland layer blur)
                Rectangle {
                    anchors.fill: parent
                    color: Qt.rgba(10 / 255, 12 / 255, 16 / 255, 0.62)
                }

                // Empty-space click dismisses Mission Control cleanly
                MouseArea {
                    anchors.fill: parent
                    onClicked: overviewWin.hide()
                }

                // 1. TOP WORKSPACE STRIP (Spaces Bar)
                StyledRect {
                    id: stripBar
                    variant: "popup"
                    radius: 18
                    anchors.top: parent.top
                    anchors.topMargin: 24
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitWidth: Math.min(parent.width - 64, stripRow.implicitWidth + Tokens.spaceLg * 2)
                    implicitHeight: 112

                    MouseArea {
                        anchors.fill: parent
                        onClicked: function(mouse) { mouse.accepted = true; }
                    }

                    Row {
                        id: stripRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceMd

                        Repeater {
                            model: overviewWin.workspaceStrip

                            delegate: Item {
                                id: wsSlot
                                required property var modelData
                                readonly property int slotWsId: wsSlot.modelData.wsId
                                readonly property bool isActive: wsSlot.modelData.active
                                readonly property bool isDropTarget: overviewWin.isDraggingCard && overviewWin.hoveredDropWs === wsSlot.slotWsId

                                objectName: "wsDropSlot_" + wsSlot.slotWsId
                                implicitWidth: 152
                                implicitHeight: 88

                                StyledRect {
                                    anchors.fill: parent
                                    variant: "internal"
                                    radius: 12
                                    color: wsSlot.isDropTarget
                                           ? "#44cba6f7"
                                           : (wsSlot.isActive
                                              ? "#2ecba6f7"
                                              : (wsSlotMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed))
                                    border.width: (wsSlot.isDropTarget || wsSlot.isActive) ? 2 : 1
                                    border.color: wsSlot.isDropTarget
                                                  ? Tokens.accentMauve
                                                  : (wsSlot.isActive ? Tokens.accentMauve : Tokens.rimHighlight)
                                    scale: wsSlot.isDropTarget ? 1.05 : 1.0

                                    Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                    // Mini proportional spatial thumbnail of windows on this workspace
                                    Item {
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        anchors.bottomMargin: 24

                                        Repeater {
                                            model: wsSlot.modelData.miniRects

                                            delegate: Rectangle {
                                                required property var modelData
                                                x: Math.round(modelData.relX * parent.width) + 1
                                                y: Math.round(modelData.relY * parent.height) + 1
                                                width: Math.max(8, Math.round(modelData.relW * parent.width) - 2)
                                                height: Math.max(8, Math.round(modelData.relH * parent.height) - 2)
                                                radius: 4
                                                color: wsSlot.isActive ? Tokens.surface1 : Tokens.surface0
                                                border.width: 1
                                                border.color: wsSlot.isActive ? Tokens.accentMauve : Tokens.rimHighlight
                                            }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: wsSlot.modelData.windowCount === 0
                                            text: "Empty"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: Tokens.overlay0
                                        }
                                    }

                                    // Bottom label + window count pill
                                    RowLayout {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        anchors.bottomMargin: 6

                                        Text {
                                            text: "Space " + wsSlot.slotWsId
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: wsSlot.isActive ? Font.Bold : Font.Medium
                                            font.features: ({ "tnum": 1 })
                                            color: wsSlot.isActive ? Tokens.accentMauve : Tokens.text
                                        }

                                        Item { Layout.fillWidth: true }

                                        Rectangle {
                                            visible: wsSlot.modelData.windowCount > 0
                                            implicitWidth: Math.max(18, countLbl.implicitWidth + 8)
                                            implicitHeight: 16
                                            radius: 8
                                            color: wsSlot.isActive ? Tokens.accentMauve : Tokens.surface1

                                            Text {
                                                id: countLbl
                                                anchors.centerIn: parent
                                                text: String(wsSlot.modelData.windowCount)
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 10
                                                font.weight: Font.Bold
                                                font.features: ({ "tnum": 1 })
                                                color: wsSlot.isActive ? Tokens.accentText : Tokens.text
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: wsSlotMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: overviewWin.switchWorkspace(wsSlot.slotWsId)
                                }
                            }
                        }

                        // '+' Jump to empty workspace button (also accepts drops)
                        Rectangle {
                            id: addWsBtn
                            readonly property bool isDropTarget: overviewWin.isDraggingCard && overviewWin.hoveredDropWs === overviewWin.firstEmptyWsId
                            objectName: "wsDropSlot_" + overviewWin.firstEmptyWsId
                            anchors.verticalCenter: parent.verticalCenter
                            implicitWidth: 44
                            implicitHeight: 88
                            radius: 12
                            color: addWsBtn.isDropTarget
                                   ? "#44cba6f7"
                                   : (addWsMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed)
                            border.width: addWsBtn.isDropTarget ? 2 : 1
                            border.color: (addWsBtn.isDropTarget || addWsMouse.containsMouse) ? Tokens.accentMauve : Tokens.rimHighlight
                            scale: addWsBtn.isDropTarget ? 1.05 : 1.0

                            Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                            Column {
                                anchors.centerIn: parent
                                spacing: 2

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "+"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 20
                                    font.weight: Font.Medium
                                    color: addWsMouse.containsMouse ? Tokens.accentMauve : Tokens.text
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: String(overviewWin.firstEmptyWsId)
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.features: ({ "tnum": 1 })
                                    color: Tokens.subtext0
                                }
                            }

                            MouseArea {
                                id: addWsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: overviewWin.switchWorkspace(overviewWin.firstEmptyWsId)
                            }
                        }
                    }
                }

                // 2. LIVE WINDOW OVERVIEW STAGE (Grouped proportionally per workspace)
                Flickable {
                    id: stageFlick
                    anchors.top: stripBar.bottom
                    anchors.topMargin: 22
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: presetsDock.top
                    anchors.bottomMargin: 18
                    clip: true
                    interactive: !overviewWin.isDraggingCard && groupsCol.implicitHeight > stageFlick.height
                    contentWidth: width
                    contentHeight: groupsCol.implicitHeight + 24

                    Text {
                        anchors.centerIn: parent
                        visible: overviewWin.flatCards.length === 0
                        text: "No open windows on active workspaces\nClick a Space above or press Esc to close"
                        horizontalAlignment: Text.AlignHCenter
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeLg
                        color: Tokens.subtext0
                    }

                    Column {
                        id: groupsCol
                        width: parent.width
                        spacing: 26

                        Repeater {
                            model: overviewWin.workspaceGroups

                            delegate: Item {
                                id: wsGroupItem
                                required property var modelData
                                width: groupsCol.width
                                implicitHeight: wsGroupHeader.implicitHeight + 10 + wsGroupItem.modelData.stageH

                                // Group Header Pill ("Workspace N · M windows")
                                Row {
                                    id: wsGroupHeader
                                    anchors.left: groupCanvas.left
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        implicitWidth: groupTagLbl.implicitWidth + 18
                                        implicitHeight: 24
                                        radius: 12
                                        color: wsGroupItem.modelData.active ? Tokens.selection : Tokens.glassRecessed
                                        border.width: 1
                                        border.color: wsGroupItem.modelData.active ? Tokens.accentMauve : Tokens.rimHighlight

                                        Text {
                                            id: groupTagLbl
                                            anchors.centerIn: parent
                                            text: "Workspace " + wsGroupItem.modelData.wsId + " · " + wsGroupItem.modelData.windowCount + (wsGroupItem.modelData.windowCount === 1 ? " window" : " windows")
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            font.features: ({ "tnum": 1 })
                                            color: wsGroupItem.modelData.active ? Tokens.accentMauve : Tokens.subtext1
                                        }
                                    }
                                }

                                // Proportional masonry canvas
                                Item {
                                    id: groupCanvas
                                    anchors.top: wsGroupHeader.bottom
                                    anchors.topMargin: 10
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: wsGroupItem.modelData.stageW
                                    height: wsGroupItem.modelData.stageH

                                    Repeater {
                                        model: wsGroupItem.modelData.cards

                                        delegate: Item {
                                            id: cardFrame
                                            required property var modelData
                                            readonly property bool isSelected: cardFrame.modelData.flatIdx === overviewWin.selectedIndex
                                            readonly property bool isHovered: cardMouse.containsMouse || closeCardMouse.containsMouse
                                            readonly property bool beingDragged: overviewWin.isDraggingCard && overviewWin.draggingAddr === cardFrame.modelData.addr

                                            x: cardFrame.modelData.x
                                            y: cardFrame.modelData.y
                                            width: cardFrame.modelData.cardW
                                            height: cardFrame.modelData.cardH
                                            opacity: cardFrame.beingDragged ? 0.35 : 1.0
                                            scale: (cardFrame.isHovered || cardFrame.isSelected) ? 1.02 : 1.0
                                            z: (cardFrame.isHovered || cardFrame.isSelected) ? 4 : 1

                                            Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
                                            Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }

                                            StyledRect {
                                                anchors.fill: parent
                                                variant: "popup"
                                                radius: 14
                                                color: Tokens.mantle
                                                border.width: (cardFrame.isHovered || cardFrame.isSelected) ? 2 : 1
                                                border.color: (cardFrame.isHovered || cardFrame.isSelected)
                                                              ? Tokens.accentMauve
                                                              : Tokens.rimHighlight

                                                Behavior on border.color { ColorAnimation { duration: Tokens.animFast } }

                                                // Clipped preview area
                                                Item {
                                                    anchors.fill: parent
                                                    anchors.margins: 2
                                                    clip: true

                                                    // Fallback slate backdrop + icon
                                                    Rectangle {
                                                        anchors.fill: parent
                                                        radius: 12
                                                        color: Tokens.base

                                                        IconImage {
                                                            anchors.centerIn: parent
                                                            implicitSize: 48
                                                            asynchronous: false
                                                            source: cardFrame.modelData.iconSource
                                                            opacity: 0.72
                                                        }
                                                    }

                                                    // Live Wayland ScreencopyView thumbnail
                                                    ScreencopyView {
                                                        id: livePreview
                                                        anchors.fill: parent
                                                        captureSource: cardFrame.modelData.waylandHandle
                                                        live: overviewWin.open
                                                        paintCursor: false
                                                        visible: cardFrame.modelData.waylandHandle !== null && livePreview.hasContent
                                                    }

                                                    // Subtle bottom gradient scrim for legible floating badge
                                                    Rectangle {
                                                        anchors.left: parent.left
                                                        anchors.right: parent.right
                                                        anchors.bottom: parent.bottom
                                                        height: 54
                                                        radius: 12
                                                        gradient: Gradient {
                                                            GradientStop { position: 0.0; color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.0) }
                                                            GradientStop { position: 1.0; color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.8) }
                                                        }
                                                    }

                                                    // Bottom-left floating app icon + title badge
                                                    StyledRect {
                                                        variant: "pill"
                                                        radius: 10
                                                        anchors.left: parent.left
                                                        anchors.bottom: parent.bottom
                                                        anchors.margins: 10
                                                        implicitHeight: 28
                                                        implicitWidth: Math.min(parent.width - 20, badgeRow.implicitWidth + 16)
                                                        color: Tokens.glassElevated
                                                        border.width: 1
                                                        border.color: Tokens.rimHighlight

                                                        RowLayout {
                                                            id: badgeRow
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            spacing: 6

                                                            IconImage {
                                                                Layout.preferredWidth: 16
                                                                Layout.preferredHeight: 16
                                                                implicitSize: 16
                                                                asynchronous: false
                                                                source: cardFrame.modelData.iconSource
                                                            }

                                                            Text {
                                                                Layout.fillWidth: true
                                                                elide: Text.ElideRight
                                                                text: cardFrame.modelData.title
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: Tokens.fontSizeXs
                                                                font.weight: Font.Medium
                                                                color: Tokens.text
                                                            }
                                                        }
                                                    }
                                                }

                                                // Card Click & Drag MouseArea
                                                MouseArea {
                                                    id: cardMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    preventStealing: true
                                                    cursorShape: overviewWin.isDraggingCard ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                                                    property real pressX: 0
                                                    property real pressY: 0

                                                    onEntered: overviewWin.selectedIndex = cardFrame.modelData.flatIdx

                                                    onPressed: function(mouse) {
                                                        mouse.accepted = true;
                                                        overviewWin.selectedIndex = cardFrame.modelData.flatIdx;
                                                        pressX = mouse.x;
                                                        pressY = mouse.y;
                                                        overviewWin.draggingAddr = cardFrame.modelData.addr;
                                                        overviewWin.draggingTitle = cardFrame.modelData.title;
                                                        overviewWin.draggingIconSource = cardFrame.modelData.iconSource;
                                                        overviewWin.isDraggingCard = false;
                                                    }

                                                    onPositionChanged: function(mouse) {
                                                        if (!pressed) return;
                                                        const dist = Math.hypot(mouse.x - pressX, mouse.y - pressY);
                                                        if (!overviewWin.isDraggingCard && dist > 10) {
                                                            overviewWin.isDraggingCard = true;
                                                        }
                                                        if (overviewWin.isDraggingCard) {
                                                            const pt = cardMouse.mapToItem(rootStage, mouse.x, mouse.y);
                                                            overviewWin.dragCurX = pt.x;
                                                            overviewWin.dragCurY = pt.y;

                                                            // Hit-test top workspace strip slots (+10px generous edge margin)
                                                            let foundWs = -1;
                                                            for (let i = 0; i < stripRow.children.length; i++) {
                                                                const child = stripRow.children[i];
                                                                if (!child || !child.objectName || !child.objectName.startsWith("wsDropSlot_")) continue;
                                                                const localPt = rootStage.mapToItem(child, pt.x, pt.y);
                                                                if (localPt.x >= -10 && localPt.x <= child.width + 10 && localPt.y >= -12 && localPt.y <= child.height + 14) {
                                                                    foundWs = parseInt(child.objectName.slice("wsDropSlot_".length), 10) || -1;
                                                                    break;
                                                                }
                                                            }
                                                            overviewWin.hoveredDropWs = foundWs;
                                                        }
                                                    }

                                                    onCanceled: {
                                                        overviewWin.draggingAddr = "";
                                                        overviewWin.isDraggingCard = false;
                                                        overviewWin.hoveredDropWs = -1;
                                                    }

                                                    onReleased: function(mouse) {
                                                        mouse.accepted = true;
                                                        if (overviewWin.isDraggingCard) {
                                                            const targetWs = overviewWin.hoveredDropWs;
                                                            const addr = overviewWin.draggingAddr;
                                                            overviewWin.draggingAddr = "";
                                                            overviewWin.isDraggingCard = false;
                                                            overviewWin.hoveredDropWs = -1;
                                                            if (targetWs >= 1 && addr !== "") {
                                                                overviewWin.moveWindowToWorkspace(addr, targetWs);
                                                            }
                                                        } else {
                                                            overviewWin.activateWindow(cardFrame.modelData.addr, cardFrame.modelData.wsId);
                                                        }
                                                    }
                                                }

                                                // Top-right hover close ('×') button
                                                Rectangle {
                                                    id: closeCardBtn
                                                    anchors.top: parent.top
                                                    anchors.right: parent.right
                                                    anchors.margins: 8
                                                    width: 24
                                                    height: 24
                                                    radius: 12
                                                    z: 6
                                                    opacity: (cardFrame.isHovered || cardFrame.isSelected) ? 1.0 : 0.0
                                                    color: closeCardMouse.containsMouse ? Tokens.danger : Tokens.glassElevated
                                                    border.width: 1
                                                    border.color: closeCardMouse.containsMouse ? Tokens.red : Tokens.rimHighlight

                                                    Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }
                                                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                                    MonoIcon {
                                                        anchors.centerIn: parent
                                                        name: "close"
                                                        size: 11
                                                        color: closeCardMouse.containsMouse ? Tokens.accentText : Tokens.text
                                                    }

                                                    MouseArea {
                                                        id: closeCardMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: function(mouse) {
                                                            mouse.accepted = true;
                                                            overviewWin.closeWindow(cardFrame.modelData.addr);
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. ONE-CLICK LAYOUT PRESETS FLOATING BAR
                StyledRect {
                    id: presetsDock
                    variant: "popup"
                    radius: 18
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 24
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitWidth: presetsRow.implicitWidth + Tokens.spaceLg * 2
                    implicitHeight: 48

                    MouseArea {
                        anchors.fill: parent
                        onClicked: function(mouse) { mouse.accepted = true; }
                    }

                    Row {
                        id: presetsRow
                        anchors.centerIn: parent
                        spacing: Tokens.spaceSm

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Workspace " + overviewWin.activeWsId
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            color: Tokens.subtext0
                            rightPadding: Tokens.spaceXs
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 20
                            color: Tokens.rimHighlight
                        }

                        Repeater {
                            model: [
                                { id: "centered", label: "Centered Float", icon: "window" },
                                { id: "split",    label: "Split View",     icon: "launcher" },
                                { id: "cascade",  label: "Cascade",        icon: "fullscreen" }
                            ]

                            delegate: Rectangle {
                                id: presetPill
                                required property var modelData
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: presetInner.implicitWidth + Tokens.spaceMd * 2
                                implicitHeight: 32
                                radius: 12
                                color: presetMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                border.width: 1
                                border.color: presetMouse.containsMouse ? Tokens.accentMauve : "transparent"

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }
                                Behavior on border.color { ColorAnimation { duration: Tokens.animFast } }

                                Row {
                                    id: presetInner
                                    anchors.centerIn: parent
                                    spacing: 6

                                    MonoIcon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: presetPill.modelData.icon
                                        size: 13
                                        color: presetMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: presetPill.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.Medium
                                        color: Tokens.text
                                    }
                                }

                                MouseArea {
                                    id: presetMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: overviewWin.applyLayoutPreset(presetPill.modelData.id)
                                }
                            }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 20
                            color: Tokens.rimHighlight
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Arrows/Tab · Enter · 1–9 · Del"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            font.features: ({ "tnum": 1 })
                            color: Tokens.overlay0
                            leftPadding: Tokens.spaceXs
                        }
                    }
                }

                // Floating Drag Ghost Preview
                StyledRect {
                    id: dragGhost
                    visible: overviewWin.isDraggingCard
                    variant: "popup"
                    radius: 12
                    x: Math.round(overviewWin.dragCurX - width / 2)
                    y: Math.round(overviewWin.dragCurY - 22)
                    implicitWidth: Math.min(240, ghostRow.implicitWidth + 24)
                    implicitHeight: 40
                    z: 20
                    border.width: 2
                    border.color: Tokens.accentMauve

                    RowLayout {
                        id: ghostRow
                        anchors.centerIn: parent
                        width: parent.width - 18
                        spacing: 8

                        IconImage {
                            Layout.preferredWidth: 20
                            Layout.preferredHeight: 20
                            implicitSize: 20
                            asynchronous: false
                            source: overviewWin.draggingIconSource
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: overviewWin.draggingTitle
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                    }
                }
            }
        }
    }
}
