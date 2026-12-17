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
    id: dock

    property var configStore: null
    property var mediaService: null
    property int windowSyncRevision: 0
    onWindowSyncRevisionChanged: {
        dockRefreshTimer.restart();
        dockPostRefreshTimer.restart();
    }
    property string hoveredAppId: ""
    readonly property var hoveredItem: {
        if (!dock.hoveredAppId || dock.hoveredAppId === "") return null;
        const items = dock.dockItems || [];
        for (let i = 0; i < items.length; i++) {
            if (items[i] && items[i].appId === dock.hoveredAppId) {
                return items[i];
            }
        }
        return null;
    }

    // Plain JSON-safe snapshot so Repeater QVariantMap models never retain raw C++ ToplevelHandle pointers across closes.
    function snapshotWindow(tl) {
        if (!tl) return null;
        const ipc = tl.lastIpcObject;
        return {
            address: String(tl.address || ""),
            title: String(tl.title || ""),
            activated: Boolean(tl.activated),
            workspace: {
                id: dock.workspaceIdFor(tl),
                name: dock.workspaceNameFor(tl)
            },
            lastIpcObject: ipc ? {
                fullscreen: ipc.fullscreen || 0,
                tags: Array.isArray(ipc.tags) ? ipc.tags.slice() : [],
                workspace: ipc.workspace ? { id: ipc.workspace.id || 0, name: String(ipc.workspace.name || "") } : null
            } : null
        };
    }

    function resolveToplevel(winOrSnap) {
        if (!winOrSnap) return null;
        const wantAddr = dock.addressKey(winOrSnap);
        if (wantAddr !== "") {
            const tls = dock.liveToplevels || [];
            for (let i = 0; i < tls.length; i++) {
                if (tls[i] && dock.addressKey(tls[i]) === wantAddr) {
                    return tls[i];
                }
            }
        }
        return winOrSnap;
    }
    property real hoveredSlotX: 0
    property bool menuOpen: false
    property var menuTargetAppId: ""
    property real menuAnchorX: 0
    property bool startupPeek: true
    property bool minimizePeek: false
    property bool revealed: true
    property int _geomTick: 0
    property int _lastMinimizedCount: 0
    property var ipcMinimizedClients: []
    property var ipcNativeMinSet: ({})
    property var ipcSpecialMinSet: ({})
    property var _pendingMinMap: ({})
    property bool _repollPending: false
    property var exeIconMap: ({})

    function lookupExeIcon(appId, titleHint) {
        const keys = [];
        const cleanId = String(appId || "").toLowerCase().replace(/\.exe$/i, "").replace(/[^a-z0-9]+/g, "");
        const cleanTitle = String(titleHint || "").toLowerCase().replace(/[^a-z0-9]+/g, "");
        if (cleanId) keys.push(cleanId);
        if (cleanTitle) keys.push(cleanTitle);
        const map = dock.exeIconMap || {};
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            if (map[k]) return map[k];
            for (const mk in map) {
                if (k.length >= 3 && (mk.indexOf(k) === 0 || k.indexOf(mk) === 0)) {
                    return map[mk];
                }
            }
        }
        return "";
    }

    Process {
        id: exeIconsProc
        command: [
            "python3", "-c",
            "import json,os,pathlib,re;" +
            "h=pathlib.Path.home(); out={};" +
            "icons=h/'.local'/'share'/'sidr'/'icons'; apps=h/'.local'/'share'/'applications';" +
            "\nif icons.is_dir():\n" +
            "  for f in sorted(icons.iterdir(), key=lambda x:x.stat().st_mtime):\n" +
            "    if f.suffix.lower() in ('.png','.ico'):\n" +
            "      k=re.sub(r'-[0-9a-f]{8}$','',f.stem.lower()); k=re.sub(r'[^a-z0-9]+','',k);\n" +
            "      if k: out[k]=str(f)\n" +
            "\nif apps.is_dir():\n" +
            "  for d in apps.glob('sidr-win-*.desktop'):\n" +
            "    ic=''; nm=''\n" +
            "    for ln in d.read_text(errors='ignore').splitlines():\n" +
            "      if ln.startswith('Icon='): ic=ln[5:].strip()\n" +
            "      elif ln.startswith('Exec='):\n" +
            "        m=re.search(r\"([^/'\\\"]+\\.exe)\",ln,re.I)\n" +
            "        if m: nm=re.sub(r'[^a-z0-9]+','',m.group(1).lower().replace('.exe',''))\n" +
            "    if ic and ic.startswith('/') and nm: out[nm]=ic\n" +
            "print(json.dumps(out))"
        ]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && typeof obj === "object") {
                        dock.exeIconMap = obj;
                        dock._geomTick++;
                    }
                } catch (e) {}
            }
        }
    }

    function setOptimisticState(addrKeyStr, stateName) {
        if (!addrKeyStr || addrKeyStr === "") return;
        const next = Object.assign({}, dock._pendingMinMap || {});
        next[addrKeyStr] = { state: stateName, ts: Date.now() };
        dock._pendingMinMap = next;
        dock._geomTick++;
    }

    function pendingStateFor(key) {
        if (!key || !dock._pendingMinMap) return "";
        const rec = dock._pendingMinMap[key];
        if (!rec) return "";
        if ((Date.now() - rec.ts) > 1200) return "";
        return rec.state || "";
    }

    readonly property bool aiPendingApproval: aiIsland.hasPendingApproval
    readonly property int aiPendingApprovalCount: aiIsland.pendingApprovalCount
    readonly property string aiBuddyState: aiIsland.buddyState
    readonly property string aiBuddyTool: aiIsland.buddyTool
    readonly property bool aiPopupOpen: aiIsland.popupVisible

    signal aiScreenAnnotationRequested(var payload)

    function toggleMusicPopup() {
        musicIsland.togglePopup();
    }

    function toggleAiPopup() {
        aiIsland.togglePopup();
    }

    function openAiWithPrompt(promptText) {
        aiIsland.openWithPrompt(promptText);
    }

    function handleAiAgentEvent(rawJson) {
        aiIsland.handleExternalAgentEvent(rawJson);
    }

    readonly property int iconPx: dock.configStore ? dock.configStore.dockIconSize : 32

    function workspaceNameFor(tl) {
        if (!tl) return "";
        if (tl.workspace && tl.workspace.name) return String(tl.workspace.name);
        if (tl.lastIpcObject && tl.lastIpcObject.workspace && tl.lastIpcObject.workspace.name) {
            return String(tl.lastIpcObject.workspace.name);
        }
        return "";
    }

    function addressKey(tl) {
        if (!tl || !tl.address) return "";
        let a = String(tl.address).trim().toLowerCase();
        if (a !== "" && !a.startsWith("0x")) a = "0x" + a;
        return a;
    }

    function hasSidrMinTag(tl) {
        if (!tl || !tl.lastIpcObject) return false;
        const tags = tl.lastIpcObject.tags;
        if (!Array.isArray(tags)) return false;
        for (let i = 0; i < tags.length; i++) {
            const t = String(tags[i] || "");
            if (t === "sidr-minimized" || t === "sidr-minimized*") return true;
        }
        return false;
    }

    function isNativeMinimized(tl) {
        if (!tl) return false;
        const key = dock.addressKey(tl);
        const pending = dock.pendingStateFor(key);
        if (pending === "min") return true;
        if (pending === "vis") return false;
        if (key !== "" && dock.ipcNativeMinSet && dock.ipcNativeMinSet[key]) {
            return true;
        }
        if (!tl.lastIpcObject) return false;
        return dock.hasSidrMinTag(tl);
    }

    function isWindowMinimized(tl) {
        if (!tl) return false;
        const key = dock.addressKey(tl);
        const pending = dock.pendingStateFor(key);
        if (pending === "min") return true;
        if (pending === "vis") return false;
        if (key !== "" && dock.ipcSpecialMinSet && dock.ipcSpecialMinSet[key]) {
            return true;
        }
        return dock.isNativeMinimized(tl) || dock.workspaceNameFor(tl) === "special:minimized";
    }

    readonly property var minimizedWindows: {
        const _tick = dock._geomTick;
        const ipcList = dock.ipcMinimizedClients || [];
        const items = [];
        const seenAddr = {};

        for (let i = 0; i < ipcList.length; i++) {
            const c = ipcList[i];
            if (!c || !c.address) continue;
            const normAddr = String(c.address).toLowerCase();
            if (seenAddr[normAddr]) continue;
            seenAddr[normAddr] = true;
            const aid = dock.normalizeAppId(c.initialClass || c.class || "");
            const entry = dock.lookupDesktopEntry(aid);
            const pseudoTl = {
                address: c.address,
                title: c.title || ((entry && entry.name) ? entry.name : (aid || "Minimized window")),
                workspace: c.workspace || { id: 1, name: "1" },
                lastIpcObject: c
            };
            items.push({
                tl: pseudoTl,
                appId: aid,
                iconName: (entry && entry.icon) ? String(entry.icon) : "",
                displayName: (entry && entry.name) ? entry.name : (aid || "Window"),
                title: pseudoTl.title
            });
        }

        // Also check Hyprland.toplevels as secondary fallback if IPC list hasn't resolved yet
        const tls = dock.liveToplevels || [];
        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl || !dock.isWindowMinimized(tl)) continue;
            let addr = String(tl.address || "").toLowerCase();
            if (addr !== "" && !addr.startsWith("0x")) addr = "0x" + addr;
            if (addr !== "" && seenAddr[addr]) continue;
            if (addr !== "") seenAddr[addr] = true;
            const aid = dock.toplevelAppId(tl);
            const entry = dock.lookupDesktopEntry(aid);
            items.push({
                tl: dock.snapshotWindow(tl),
                appId: aid,
                iconName: (entry && entry.icon) ? String(entry.icon) : "",
                displayName: (entry && entry.name) ? entry.name : (aid || "Window"),
                title: tl.title || ((entry && entry.name) ? entry.name : (aid || "Minimized window"))
            });
        }
        return items;
    }

    readonly property int minimizedCount: dock.minimizedWindows.length

    onMinimizedCountChanged: {
        if (dock.minimizedCount > dock._lastMinimizedCount) {
            dock.minimizePeek = true;
            minimizePeekTimer.restart();
        }
        dock._lastMinimizedCount = dock.minimizedCount;
    }

    readonly property bool autoHide: dock.configStore ? dock.configStore.dockDodgeWindows : true
    readonly property bool dodgeActive: {
        // Re-evaluate whenever toplevels, active workspace, or move/float events fire
        const _tick = dock._geomTick;
        const activeWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const tls = dock.liveToplevels || [];
        const monX = dock.screen ? dock.screen.x : 0;
        const monY = dock.screen ? dock.screen.y : 0;
        const monW = dock.screen ? dock.screen.width : 1920;
        const monH = dock.screen ? dock.screen.height : 1080;
        const dockW = Math.max(180, dockCard.width);
        const dockRight = monX + (monW + dockW) / 2 + (aiIsland.enabled ? (aiIsland.islandWidth + 14) : 0);
        const dockLeft = monX + (monW - dockW) / 2 - (musicIsland.enabled ? (musicIsland.islandWidth + 14) : 0);
        const dockTop = monY + monH - 76;
        const dockBottom = monY + monH;

        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl) continue;
            const wsId = dock.workspaceIdFor(tl);
            if (wsId !== activeWs) continue;
            const ipc = tl.lastIpcObject;
            if (!ipc) continue;
            if (ipc.hidden || ipc.mapped === false) continue;
            if (ipc.fullscreen && ipc.fullscreen > 0) return true;
            if (ipc.at && ipc.at.length >= 2 && ipc.size && ipc.size.length >= 2) {
                const wx1 = ipc.at[0];
                const wy1 = ipc.at[1];
                const wx2 = wx1 + ipc.size[0];
                const wy2 = wy1 + ipc.size[1];
                const horizOverlap = wx1 < dockRight && wx2 > dockLeft;
                const vertOverlap = wy1 < dockBottom && wy2 > dockTop;
                if (horizOverlap && vertOverlap) return true;
            }
        }
        return false;
    }

    readonly property bool shouldShow: !dock.autoHide
                                       || !dock.dodgeActive
                                       || dock.startupPeek
                                       || dock.minimizePeek
                                       || edgeHover.hovered
                                       || dockHover.hovered
                                       || musicIsland.hovered
                                       || musicIsland.popupVisible
                                       || aiIsland.hovered
                                       || aiIsland.popupVisible
                                       || aiIsland.hasPendingApproval
                                       || dock.menuOpen
                                       || dock.hoveredItem !== null

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            const n = event ? event.name : "";
            if (n === "movewindow" || n === "movewindowv2" || n === "changefloatingmode"
                || n === "fullscreen" || n === "openwindow" || n === "closewindow"
                || n === "workspace" || n === "workspacev2"
                || n === "activewindow" || n === "activewindowv2"
                || n === "activespecial" || n === "activespecialv2"
                || n === "createworkspace" || n === "createworkspacev2"
                || n === "destroyworkspace" || n === "destroyworkspacev2"
                || n === "minimized" || n.indexOf("tag") >= 0) {
                dockRefreshTimer.restart();
                dockPostRefreshTimer.restart();
            }
        }
    }

    function triggerClientsPoll() {
        if (dockClientsPoll.running) {
            dock._repollPending = true;
        } else {
            dockClientsPoll.running = true;
        }
    }

    Timer {
        id: dockRefreshTimer
        interval: 45
        repeat: false
        onTriggered: {
            dock.triggerClientsPoll();
            dock._geomTick++;
        }
    }

    // Secondary tick after async j/clients IPC completes so minimizedWindows & dodgeActive always update
    Timer {
        id: dockPostRefreshTimer
        interval: 160
        repeat: false
        onTriggered: {
            dock.triggerClientsPoll();
            dock._geomTick++;
        }
    }

    // Post-animation settle tick (~380ms Genie duration) so final hidden/restored state always syncs
    Timer {
        id: dockSettleRefreshTimer
        interval: 410
        repeat: false
        onTriggered: {
            dock.triggerClientsPoll();
            dock._geomTick++;
        }
    }

    Process {
        id: dockClientsPoll
        command: ["hyprctl", "clients", "-j"]
        running: true

        onRunningChanged: {
            if (!running && dock._repollPending) {
                dock._repollPending = false;
                running = true;
            }
        }

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const arr = JSON.parse(text.trim() || "[]");
                    const mins = [];
                    const nativeSet = {};
                    const specialSet = {};
                    if (Array.isArray(arr)) {
                        for (let i = 0; i < arr.length; i++) {
                            const c = arr[i];
                            if (!c || c.mapped === false || !c.address) continue;
                            let normAddr = String(c.address).trim().toLowerCase();
                            if (normAddr !== "" && !normAddr.startsWith("0x")) normAddr = "0x" + normAddr;
                            const tags = Array.isArray(c.tags) ? c.tags : [];
                            const wsName = (c.workspace && c.workspace.name) ? String(c.workspace.name) : "";
                            const isNativeMin = (tags.indexOf("sidr-minimized") >= 0 || tags.indexOf("sidr-minimized*") >= 0);
                            const isSpecialMin = (wsName === "special:minimized");
                            if (isNativeMin) {
                                nativeSet[normAddr] = true;
                                mins.push(c);
                            } else if (isSpecialMin) {
                                specialSet[normAddr] = true;
                                mins.push(c);
                            }
                        }
                    }
                    dock.ipcNativeMinSet = nativeSet;
                    dock.ipcSpecialMinSet = specialSet;
                    dock.ipcMinimizedClients = mins;

                    // Prune settled optimistic overrides once real IPC matches or timeout expires
                    const nowTs = Date.now();
                    const curPend = dock._pendingMinMap || {};
                    const nextPend = {};
                    for (const pk in curPend) {
                        const rec = curPend[pk];
                        if (!rec || (nowTs - rec.ts) > 1200) continue;
                        const realMin = !!(nativeSet[pk] || specialSet[pk]);
                        if ((rec.state === "min" && realMin) || (rec.state === "vis" && !realMin)) {
                            continue;
                        }
                        if ((nowTs - rec.ts) < 500) {
                            nextPend[pk] = rec;
                        }
                    }
                    dock._pendingMinMap = nextPend;
                    dock._geomTick++;
                } catch (e) {
                    // keep previous minimized list on transient IPC error
                }
            }
        }
    }

    onShouldShowChanged: {
        if (dock.shouldShow) {
            hideTimer.stop();
            dock.revealed = true;
        } else {
            hideTimer.restart();
        }
    }

    onRevealedChanged: {
        if (!dock.revealed) {
            dock.hoveredAppId = "";
        }
    }

    Timer {
        id: startupTimer
        interval: 1600
        running: true
        repeat: false
        onTriggered: dock.startupPeek = false
    }

    Timer {
        id: minimizePeekTimer
        interval: 3500
        running: false
        repeat: false
        onTriggered: dock.minimizePeek = false
    }

    Timer {
        id: hideTimer
        interval: Tokens.reducedMotion ? 0 : 480
        repeat: false
        onTriggered: {
            if (!dock.shouldShow) {
                dock.revealed = false;
            }
        }
    }

    readonly property var pinnedList: dock.configStore ? dock.configStore.pinnedApps : ["kitty", "zen", "org.kde.dolphin", "btop"]
    readonly property var liveToplevels: Hyprland.toplevels ? Hyprland.toplevels.values : []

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
            return dock.normalizeAppId(tl.wayland.appId);
        }
        if (tl.lastIpcObject) {
            const cls = tl.lastIpcObject["initialClass"] || tl.lastIpcObject["class"] || "";
            if (cls !== "") return dock.normalizeAppId(cls);
        }
        return "";
    }

    function lookupDesktopEntry(appId) {
        if (!appId || appId === "") return null;
        const direct = DesktopEntries.byId(appId)
                       || DesktopEntries.byId(appId + ".desktop")
                       || DesktopEntries.heuristicLookup(appId);
        if (direct) return direct;
        if (appId.indexOf(".") >= 0) {
            const shortId = appId.split(".").pop();
            if (shortId && shortId !== "") {
                return DesktopEntries.byId(shortId)
                       || DesktopEntries.byId(shortId + ".desktop")
                       || DesktopEntries.heuristicLookup(shortId);
            }
        }
        return null;
    }

    function dockScreenPointForItem(slotItem) {
        const scrX = dock.screen ? dock.screen.x : 0;
        const scrY = dock.screen ? dock.screen.y : 0;
        const scrW = dock.screen ? dock.screen.width : 1920;
        const scrH = dock.screen ? dock.screen.height : 1080;
        const cardW = Math.max(120, dockCard.width || dockCard.implicitWidth || 260);
        const cardH = Math.max(40, dockCard.height || dockCard.implicitHeight || (dock.iconPx + 24));
        const iconCenterY = Math.round(scrY + scrH - 8 - cardH * 0.5 - 4);
        if (!slotItem) {
            return {
                x: Math.round(scrX + scrW * 0.5),
                y: Math.max(scrY + 24, Math.min(scrY + scrH - 32, iconCenterY))
            };
        }
        // Compute in un-translated dockCard space so auto-hide Translate{y} never shifts coordinates below the dock
        const inCard = slotItem.mapToItem(dockCard, slotItem.width * 0.5, (dock.iconPx + 8) * 0.5);
        const gx = Math.round(scrX + (scrW - cardW) * 0.5 + inCard.x);
        const gy = Math.round(scrY + scrH - 8 - cardH + inCard.y);
        return {
            x: Math.max(scrX + 24, Math.min(scrX + scrW - 24, gx)),
            y: Math.max(scrY + 24, Math.min(scrY + scrH - 32, gy))
        };
    }

    function targetPointForSpec(spec) {
        hideTimer.stop();
        dock.minimizePeek = true;
        dock.revealed = true;
        minimizePeekTimer.restart();

        const parts = String(spec || "").split("|");
        let wantAddr = String(parts[0] || "").trim().toLowerCase();
        if (wantAddr !== "" && !wantAddr.startsWith("0x")) wantAddr = "0x" + wantAddr;
        const wantAid = dock.normalizeAppId(parts[1] || "");
        const wantTail = (wantAid.indexOf(".") >= 0) ? wantAid.split(".").pop() : wantAid;

        // 1. Prefer matching the app icon in the main Dock row so minimize & restore align to the same icon
        if (wantAid !== "" && typeof appRepeater !== "undefined") {
            let tailMatch = null;
            for (let j = 0; j < appRepeater.count; j++) {
                const slot = appRepeater.itemAt(j);
                if (!slot || !slot.modelData) continue;
                const slotAid = String(slot.modelData.appId || "");
                if (slotAid === wantAid) {
                    const pt = dock.dockScreenPointForItem(slot);
                    return pt.x + "," + pt.y;
                }
                const slotTail = (slotAid.indexOf(".") >= 0) ? slotAid.split(".").pop() : slotAid;
                if (!tailMatch && wantTail !== "" && slotTail === wantTail) {
                    tailMatch = slot;
                }
            }
            if (tailMatch) {
                const pt = dock.dockScreenPointForItem(tailMatch);
                return pt.x + "," + pt.y;
            }
        }

        // 2. Fallback: match exact window address across main Dock slots
        if (wantAddr !== "" && typeof appRepeater !== "undefined") {
            for (let i = 0; i < appRepeater.count; i++) {
                const slot = appRepeater.itemAt(i);
                if (!slot || !slot.modelData) continue;
                const wins = slot.modelData.windows || [];
                for (let w = 0; w < wins.length; w++) {
                    if (dock.addressKey(wins[w]) === wantAddr) {
                        const pt = dock.dockScreenPointForItem(slot);
                        return pt.x + "," + pt.y;
                    }
                }
            }
        }

        const fb = dock.dockScreenPointForItem(null);
        return fb.x + "," + fb.y;
    }

    function focusWindow(winRef, dockPt) {
        const tl = dock.resolveToplevel(winRef);
        if (!tl) return;
        let addr = tl.address || "";
        if (addr !== "") {
            if (!addr.startsWith("0x")) {
                addr = "0x" + addr;
            }
            const isSpecialMin = (dock.workspaceNameFor(tl) === "special:minimized");
            const isNativeMin = !isSpecialMin && dock.isNativeMinimized(tl);
            const wasMinimized = dock.isWindowMinimized(tl);
            const normKey = dock.addressKey(tl);
            const targetWs = isNativeMin
                             ? (dock.workspaceIdFor(tl) || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1))
                             : (wasMinimized
                                ? (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1)
                                : (dock.workspaceIdFor(tl) || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1)));
            const ipcObj = tl.lastIpcObject;
            const hasMaxTag = ipcObj && Array.isArray(ipcObj.tags) && ipcObj.tags.indexOf("maximized") >= 0;

            // Exit fullscreen/maximized lock on any other window blocking this workspace so target overlaps on top
            const tls = dock.liveToplevels || [];
            for (let i = 0; i < tls.length; i++) {
                const other = tls[i];
                if (!other || other === tl || !other.lastIpcObject) continue;
                const otherWs = dock.workspaceIdFor(other);
                const otherFs = other.lastIpcObject.fullscreen || 0;
                if (otherWs === targetWs && otherFs === 2) {
                    let oAddr = other.address || "";
                    if (oAddr !== "") {
                        if (!oAddr.startsWith("0x")) oAddr = "0x" + oAddr;
                        if (Hyprland.usingLua) {
                            Hyprland.dispatch("hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\", window = \"address:" + oAddr + "\" })");
                        } else {
                            Hyprland.dispatch("fullscreen 0");
                        }
                    }
                }
            }

            if (isNativeMin) {
                dock.setOptimisticState(normKey, "vis");
                const pt = dockPt || dock.dockScreenPointForItem(null);
                const restoreArg = "address:" + addr + "," + pt.x + "," + pt.y;
                if (Hyprland.usingLua) {
                    Hyprland.dispatch("function() if hl and hl.plugin and hl.plugin.sidr and hl.plugin.sidr.restore then hl.plugin.sidr.restore('" + restoreArg + "') else hl.dsp.exec_cmd(os.getenv('HOME')..'/.config/hypr/scripts/restore-minimized.sh " + restoreArg + "') end hl.dsp.focus({ window = 'address:" + addr + "' }) hl.dsp.window.alter_zorder({ mode = 'top', window = 'address:" + addr + "' }) end");
                } else {
                    Quickshell.execDetached([(Quickshell.env("HOME") || "") + "/.config/hypr/scripts/restore-minimized.sh", restoreArg]);
                }
                if (hasMaxTag) {
                    Quickshell.execDetached([(Quickshell.env("HOME") || "") + "/.config/hypr/scripts/toggle-maximize.sh", "--snap", "address:" + addr]);
                }
                Hyprland.refreshToplevels();
                dockRefreshTimer.restart();
                dockPostRefreshTimer.restart();
                dockSettleRefreshTimer.restart();
                return;
            }
            if (wasMinimized) {
                dock.setOptimisticState(normKey, "vis");
                if (Hyprland.usingLua) {
                    Hyprland.dispatch("hl.dsp.window.move({ workspace = " + targetWs + ", window = \"address:" + addr + "\" })");
                } else {
                    Hyprland.dispatch("movetoworkspace " + targetWs + ",address:" + addr);
                }
            }
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + addr + "\" })");
                Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", window = \"address:" + addr + "\" })");
            } else {
                Hyprland.dispatch("focuswindow address:" + addr);
                Hyprland.dispatch("alterzorder top,address:" + addr);
            }
            if (wasMinimized && hasMaxTag) {
                Quickshell.execDetached([(Quickshell.env("HOME") || "") + "/.config/hypr/scripts/toggle-maximize.sh", "--snap", "address:" + addr]);
            }
            Hyprland.refreshToplevels();
            dockRefreshTimer.restart();
            dockPostRefreshTimer.restart();
        } else if (tl.wayland) {
            tl.wayland.activate();
        }
    }

    function minimizeWindow(winRef, dockPt) {
        const tl = dock.resolveToplevel(winRef);
        if (!tl) return;
        let addr = tl.address || "";
        if (addr === "") return;
        if (!addr.startsWith("0x")) {
            addr = "0x" + addr;
        }
        const normKey = dock.addressKey(tl);
        dock.setOptimisticState(normKey, "min");
        const pt = dockPt || dock.dockScreenPointForItem(null);
        const minArg = "address:" + addr + "," + pt.x + "," + pt.y;
        if (Hyprland.usingLua) {
            const fsMode = (tl.lastIpcObject && tl.lastIpcObject.fullscreen) ? tl.lastIpcObject.fullscreen : 0;
            if (fsMode > 0) {
                Hyprland.dispatch("hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"unset\", window = \"address:" + addr + "\" })");
                Hyprland.dispatch("hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\", window = \"address:" + addr + "\" })");
            }
            Hyprland.dispatch("function() if hl and hl.plugin and hl.plugin.sidr and hl.plugin.sidr.minimize then return hl.plugin.sidr.minimize('" + minArg + "') end hl.dsp.exec_cmd(os.getenv('HOME')..'/.config/hypr/scripts/minimize-active.sh " + minArg + "') end");
        } else {
            Quickshell.execDetached([
                (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/minimize-active.sh",
                minArg
            ]);
        }
        dockRefreshTimer.restart();
        dockPostRefreshTimer.restart();
        dockSettleRefreshTimer.restart();
    }

    function launchApp(appId, entry) {
        const resolvedEntry = entry || dock.lookupDesktopEntry(appId);
        if (resolvedEntry) {
            resolvedEntry.execute();
        } else if (appId === "btop") {
            Quickshell.execDetached(["kitty", "-e", "btop"]);
        } else if (appId !== "") {
            Quickshell.execDetached([appId]);
        }
    }

    function closeWindow(winRef) {
        const tl = dock.resolveToplevel(winRef);
        if (!tl) return;
        let addr = tl.address || "";
        if (addr !== "") {
            if (!addr.startsWith("0x")) addr = "0x" + addr;
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.window.close({ window = \"address:" + addr + "\" })");
            } else {
                Hyprland.dispatch("closewindow address:" + addr);
            }
            dockRefreshTimer.restart();
            dockPostRefreshTimer.restart();
        } else if (tl.wayland) {
            tl.wayland.close();
        } else {
            dock.focusWindow(tl);
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.window.close()" : "killactive");
        }
    }

    function toggleFloatingForApp(itemData) {
        if (!itemData || !itemData.windows || itemData.windows.length === 0) return;
        const activeAddr = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : "";
        let target = itemData.windows[0];
        for (let i = 0; i < itemData.windows.length; i++) {
            if (itemData.windows[i].address === activeAddr) {
                target = itemData.windows[i];
                break;
            }
        }
        dock.focusWindow(target);
        Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.window.float({ action = \"toggle\" })" : "togglefloating");
    }

    function togglePin(appId) {
        if (!dock.configStore || !appId) return;
        const norm = dock.normalizeAppId(appId);
        const current = dock.pinnedList.slice();
        const idx = current.indexOf(norm);
        if (idx >= 0) {
            current.splice(idx, 1);
        } else {
            current.push(norm);
        }
        dock.configStore.setPinnedApps(current);
    }

    function handleLeftClick(itemData, dockPt) {
        if (!itemData) return;
        const visWins = itemData.visibleWindows || [];
        const minWins = itemData.minimizedWindows || [];
        const allWins = visWins.concat(minWins);
        if (allWins.length === 0) {
            dock.launchApp(itemData.appId, itemData.entry);
            return;
        }
        if (visWins.length === 0 && minWins.length > 0) {
            dock.focusWindow(minWins[0], dockPt);
            return;
        }
        const activeKey = Hyprland.activeToplevel ? dock.addressKey(Hyprland.activeToplevel) : "";
        const activeWsId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        if (visWins.length === 1 && minWins.length === 0) {
            const winKey = dock.addressKey(visWins[0]);
            const isFocused = (activeKey !== "" && winKey !== "")
                ? (winKey === activeKey)
                : (Boolean(visWins[0].activated) && dock.workspaceIdFor(visWins[0]) === activeWsId);
            if (isFocused) {
                dock.minimizeWindow(visWins[0], dockPt);
            } else {
                dock.focusWindow(visWins[0], dockPt);
            }
            return;
        }
        // Multiple windows (visible and/or minimized): focus an open window if unfocused, else cycle through open & minimized windows
        let curIdx = -1;
        for (let i = 0; i < visWins.length; i++) {
            const wKey = dock.addressKey(visWins[i]);
            if ((activeKey !== "" && wKey === activeKey) || (activeKey === "" && visWins[i].activated && dock.workspaceIdFor(visWins[i]) === activeWsId)) {
                curIdx = i;
                break;
            }
        }
        if (curIdx < 0) {
            dock.focusWindow(visWins[0], dockPt);
            return;
        }
        const nextIdx = (curIdx + 1) % allWins.length;
        dock.focusWindow(allWins[nextIdx], dockPt);
    }

    function workspaceIdFor(tl) {
        if (!tl) return 0;
        if (tl.workspace && tl.workspace.id) return tl.workspace.id;
        if (tl.lastIpcObject && tl.lastIpcObject.workspace && tl.lastIpcObject.workspace.id) {
            return tl.lastIpcObject.workspace.id;
        }
        return 0;
    }

    // Unified grouped dock items: pinned apps first, then remaining running apps
    readonly property var dockItems: {
        const _tick = dock._geomTick;
        const grouped = {};
        const order = [];
        const pins = dock.pinnedList || [];
        const pinSet = {};

        for (let i = 0; i < pins.length; i++) {
            const pid = dock.normalizeAppId(pins[i]);
            if (pid === "" || grouped[pid]) continue;
            pinSet[pid] = true;
            const entry = dock.lookupDesktopEntry(pid);
            grouped[pid] = {
                appId: pid,
                isPinned: true,
                iconName: (entry && entry.icon) ? String(entry.icon) : "",
                displayName: (entry && entry.name) ? entry.name : pid,
                windows: [],
                visibleWindows: [],
                minimizedWindows: [],
                hasActive: false
            };
            order.push(pid);
        }

        const activeKey = Hyprland.activeToplevel ? dock.addressKey(Hyprland.activeToplevel) : "";
        const tls = dock.liveToplevels || [];
        for (let j = 0; j < tls.length; j++) {
            const tl = tls[j];
            if (!tl) continue;
            const aid = dock.toplevelAppId(tl);
            if (!aid) continue;

            if (!grouped[aid]) {
                const entry = dock.lookupDesktopEntry(aid);
                let ic = (entry && entry.icon) ? String(entry.icon) : "";
                if (ic === "" || aid.endsWith(".exe")) {
                    const exeIc = dock.lookupExeIcon(aid, tl.title || "");
                    if (exeIc !== "") ic = exeIc;
                    else if (!exeIconsProc.running && aid.endsWith(".exe")) exeIconsProc.running = true;
                }
                grouped[aid] = {
                    appId: aid,
                    isPinned: !!pinSet[aid],
                    iconName: ic,
                    displayName: (entry && entry.name) ? entry.name : aid,
                    windows: [],
                    visibleWindows: [],
                    minimizedWindows: [],
                    hasActive: false
                };
                order.push(aid);
            }
            const winSnap = dock.snapshotWindow(tl);
            if (!winSnap) continue;
            grouped[aid].windows.push(winSnap);
            if (dock.isWindowMinimized(tl)) {
                grouped[aid].minimizedWindows.push(winSnap);
            } else {
                grouped[aid].visibleWindows.push(winSnap);
                if (tl.activated || (activeKey !== "" && dock.addressKey(tl) === activeKey)) {
                    grouped[aid].hasActive = true;
                }
            }
        }

        const result = [];
        // Merge native hidden & unpinned minimized windows (from hyprctl clients -j) into grouped app icons
        const minList = dock.minimizedWindows || [];
        for (let m = 0; m < minList.length; m++) {
            const mRec = minList[m];
            let mAddr = String((mRec.tl && mRec.tl.address) || "").toLowerCase();
            if (mAddr !== "" && !mAddr.startsWith("0x")) mAddr = "0x" + mAddr;
            const mAid = mRec.appId || (mAddr !== "" ? ("win-" + mAddr) : "");
            if (!mAid) continue;
            if (!grouped[mAid]) {
                let minIc = mRec.iconName || "";
                if (minIc === "" || mAid.endsWith(".exe")) {
                    const exeMinIc = dock.lookupExeIcon(mAid, mRec.displayName || "");
                    if (exeMinIc !== "") minIc = exeMinIc;
                }
                grouped[mAid] = {
                    appId: mAid,
                    isPinned: !!pinSet[mAid],
                    iconName: minIc,
                    displayName: mRec.displayName || mAid,
                    windows: [],
                    visibleWindows: [],
                    minimizedWindows: [],
                    hasActive: false
                };
                order.push(mAid);
            }
            let alreadyTracked = false;
            for (let ex = 0; ex < grouped[mAid].minimizedWindows.length; ex++) {
                let exAddr = String(grouped[mAid].minimizedWindows[ex].address || "").toLowerCase();
                if (exAddr !== "" && !exAddr.startsWith("0x")) exAddr = "0x" + exAddr;
                if (exAddr === mAddr && mAddr !== "") {
                    alreadyTracked = true;
                    break;
                }
            }
            if (!alreadyTracked) {
                grouped[mAid].windows.push(mRec.tl);
                grouped[mAid].minimizedWindows.push(mRec.tl);
            }
        }

        for (let k = 0; k < order.length; k++) {
            result.push(grouped[order[k]]);
        }
        return result;
    }

    readonly property var menuItem: {
        if (!dock.menuOpen || dock.menuTargetAppId === "") return null;
        for (let i = 0; i < dock.dockItems.length; i++) {
            if (dock.dockItems[i].appId === dock.menuTargetAppId) {
                return dock.dockItems[i];
            }
        }
        return null;
    }

    readonly property bool isRicelinMode: dock.configStore ? (dock.configStore.barStyle === "ricelin") : false
    visible: (dock.configStore ? dock.configStore.dockEnabled : true) && !dock.isRicelinMode
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: Math.max(260, dockCard.implicitWidth + 40)
    implicitHeight: dock.iconPx + 58

    anchors {
        bottom: true
    }

    margins {
        bottom: 0
    }

    mask: Region {
        item: dock.revealed ? dockHitArea : edgeHotspot
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-dock"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Thin bottom-edge hover zone active when the dock is dodging an overlapping window
    Item {
        id: edgeHotspot
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(220, dockCard.width + 24)
        height: 6

        HoverHandler {
            id: edgeHover
        }

        Row {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 2
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 5
            opacity: (dock.autoHide && dock.dodgeActive && !dock.revealed) ? 0.85 : 0.0

            Behavior on opacity {
                NumberAnimation { duration: Tokens.animFast }
            }

            Rectangle {
                width: 48
                height: 3
                radius: 1.5
                color: Tokens.overlay0
                opacity: 0.65
            }

            Rectangle {
                visible: dock.minimizedCount > 0
                width: 6
                height: 6
                radius: 3
                color: Tokens.yellow
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    Item {
        id: dockHitArea
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: dockCard.width + 24
        height: dock.iconPx + 56

        HoverHandler {
            id: dockHover
        }

        StyledRect {
            id: dockCard
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            variant: "bar"
            radius: 17
            implicitHeight: dock.iconPx + 24
            implicitWidth: dockRow.implicitWidth + 20
            opacity: dock.revealed ? 1.0 : 0.0
            scale: dock.revealed ? 1.0 : 0.94

            transform: Translate {
                y: dock.revealed ? 0 : (dock.iconPx + 54)

                Behavior on y {
                    NumberAnimation {
                        duration: Tokens.reducedMotion ? 0 : (dock.minimizePeek ? 130 : 280)
                        easing.type: dock.revealed ? Easing.OutExpo : Easing.InCubic
                    }
                }
            }

            Behavior on scale {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 240
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on opacity {
                NumberAnimation { duration: Tokens.reducedMotion ? 0 : 180 }
            }

        RowLayout {
            id: dockRow
            anchors.centerIn: parent
            spacing: 6

            Repeater {
                id: appRepeater
                model: dock.dockItems

                delegate: Item {
                    id: appSlot
                    required property var modelData
                    readonly property int winCount: appSlot.modelData.visibleWindows.length
                    readonly property int minWinCount: appSlot.modelData.minimizedWindows.length
                    readonly property bool isRunning: winCount > 0 || minWinCount > 0
                    readonly property bool isActive: appSlot.modelData.hasActive

                    implicitWidth: dock.iconPx + 12
                    implicitHeight: dock.iconPx + 16

                    Rectangle {
                        id: iconTile
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: appMouse.containsMouse ? 0 : 2
                        width: dock.iconPx + 8
                        height: dock.iconPx + 8
                        radius: 12
                        color: appMouse.containsMouse
                               ? Tokens.pillHover
                               : (appSlot.isActive ? "#18ffffff" : "transparent")
                        scale: (!Tokens.reducedMotion && appMouse.containsMouse) ? 1.12 : 1.0

                        Behavior on anchors.topMargin {
                            NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
                        }

                        Behavior on scale {
                            NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
                        }

                        Behavior on color {
                            ColorAnimation { duration: Tokens.animFast }
                        }

                        IconImage {
                            id: appIcon
                            anchors.centerIn: parent
                            implicitSize: dock.iconPx
                            asynchronous: false
                            visible: !(appSlot.modelData.iconName && String(appSlot.modelData.iconName).startsWith("/"))
                            source: (appSlot.modelData.iconName && appSlot.modelData.iconName !== "" && !String(appSlot.modelData.iconName).startsWith("/"))
                                    ? Quickshell.iconPath(appSlot.modelData.iconName, "application-x-executable")
                                    : Quickshell.iconPath(appSlot.modelData.appId, "application-x-executable")
                        }

                        Image {
                            id: appFileIcon
                            anchors.centerIn: parent
                            width: dock.iconPx
                            height: dock.iconPx
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            visible: !!(appSlot.modelData.iconName && String(appSlot.modelData.iconName).startsWith("/"))
                            source: (appSlot.modelData.iconName && String(appSlot.modelData.iconName).startsWith("/"))
                                    ? ("file://" + appSlot.modelData.iconName)
                                    : ""
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: (appFileIcon.visible ? (appFileIcon.status !== Image.Ready) : (appIcon.status !== Image.Ready))
                            text: "󰣆"
                            font.family: Tokens.fontMono
                            font.pixelSize: 24
                            color: appSlot.isActive ? Tokens.accentMauve : Tokens.text
                        }
                    }

                    // Non-color state cues underneath icon: active pill OR up to 3 running dots (amber if all minimized)
                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        spacing: 3
                        visible: appSlot.isRunning

                        Rectangle {
                            visible: appSlot.isActive && appSlot.winCount === 1
                            width: 12
                            height: 3
                            radius: 1.5
                            color: Tokens.accentMauve
                        }

                        Rectangle {
                            visible: appSlot.minWinCount > 0
                            width: 5
                            height: 3
                            radius: 1.5
                            color: Tokens.yellow
                        }

                        Repeater {
                            model: (appSlot.isActive && appSlot.winCount === 1) ? 0 : Math.min(3, appSlot.winCount)
                            delegate: Rectangle {
                                width: appSlot.isActive ? 6 : 4
                                height: 3
                                radius: 1.5
                                color: appSlot.isActive ? Tokens.accentMauve : Tokens.subtext0
                            }
                        }
                    }

                    MouseArea {
                        id: appMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor

                        onEntered: {
                            dock.hoveredAppId = appSlot.modelData.appId || "";
                            const mapped = appSlot.mapToItem(dockCard, appSlot.width / 2, 0);
                            dock.hoveredSlotX = mapped.x;
                        }
                        onExited: {
                            if (dock.hoveredAppId === appSlot.modelData.appId) {
                                dock.hoveredAppId = "";
                            }
                        }
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.RightButton) {
                                dock.hoveredAppId = "";
                                dock.menuTargetAppId = appSlot.modelData.appId;
                                const mapped = appSlot.mapToItem(dockCard, appSlot.width / 2, 0);
                                dock.menuAnchorX = mapped.x;
                                dock.menuOpen = true;
                            } else {
                                dock.menuOpen = false;
                                dock.handleLeftClick(appSlot.modelData, dock.dockScreenPointForItem(appSlot));
                            }
                        }
                    }
                }
            }
        }
        }
    }

    // Hover Tooltip Window above the Dock
    PanelWindow {
        id: tooltipWin

        visible: !dock.isRicelinMode && dock.revealed && dock.hoveredItem !== null && !dock.menuOpen
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        implicitHeight: tooltipCard.implicitHeight

        anchors {
            bottom: true
            left: true
            right: true
        }

        margins {
            bottom: 72
        }

        mask: Region {}

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-dock-tooltip"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        StyledRect {
            id: tooltipCard
            variant: "popup"
            implicitHeight: tipCol.implicitHeight + Tokens.spaceSm * 2
            implicitWidth: Math.min(320, tipCol.implicitWidth + Tokens.spaceMd * 2)
            x: {
                const dockLeft = (tooltipWin.width - dockCard.width) / 2;
                const desired = dockLeft + dock.hoveredSlotX - tooltipCard.width / 2;
                return Math.max(Tokens.spaceLg, Math.min(tooltipWin.width - tooltipCard.width - Tokens.spaceLg, desired));
            }
            opacity: (dock.hoveredItem !== null && !dock.menuOpen) ? 1.0 : 0.0
            scale: (dock.hoveredItem !== null && !dock.menuOpen) ? 1.0 : 0.95

            Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }
            Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

            ColumnLayout {
                id: tipCol
                anchors.centerIn: parent
                spacing: 2

                RowLayout {
                    spacing: Tokens.spaceSm

                    Text {
                        text: dock.hoveredItem ? dock.hoveredItem.displayName : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.Bold
                        color: Tokens.text
                    }

                    StyledRect {
                        readonly property int wsId: (dock.hoveredItem && dock.hoveredItem.visibleWindows.length > 0)
                                                    ? dock.workspaceIdFor(dock.hoveredItem.visibleWindows[0])
                                                    : 0
                        readonly property bool onlyMinimized: dock.hoveredItem !== null && dock.hoveredItem.visibleWindows.length === 0 && dock.hoveredItem.minimizedWindows.length > 0
                        visible: onlyMinimized || wsId > 0
                        variant: "pill"
                        implicitHeight: 18
                        implicitWidth: wsBadgeText.implicitWidth + Tokens.spaceSm

                        Text {
                            id: wsBadgeText
                            anchors.centerIn: parent
                            text: parent.onlyMinimized ? "MIN" : ("WS " + parent.wsId)
                            font.family: Tokens.fontMono
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: parent.onlyMinimized ? Tokens.yellow : Tokens.accentMauve
                        }
                    }
                }

                Text {
                    Layout.maximumWidth: 280
                    elide: Text.ElideRight
                    text: {
                        if (!dock.hoveredItem) return "";
                        if (dock.hoveredItem.visibleWindows.length === 0 && dock.hoveredItem.minimizedWindows.length > 0) {
                            const mw = dock.hoveredItem.minimizedWindows[0];
                            return (mw && mw.title ? (mw.title + " · ") : "") + "Minimized · Click to restore";
                        }
                        if (dock.hoveredItem.visibleWindows.length === 0) return "Click to launch";
                        const w = dock.hoveredItem.visibleWindows[0];
                        const extra = dock.hoveredItem.visibleWindows.length > 1
                                      ? (" (+" + (dock.hoveredItem.visibleWindows.length - 1) + " more)")
                                      : "";
                        return (w.title || dock.hoveredItem.displayName) + extra;
                    }
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext0
                }
            }
        }
    }

    // Right-Click App Options Menu Overlay
    PanelWindow {
        id: menuWin

        visible: !dock.isRicelinMode && dock.menuOpen && dock.menuItem !== null
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-dock-menu"
        WlrLayershell.keyboardFocus: dock.menuOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                Qt.callLater(function() { menuRoot.forceActiveFocus(); });
            }
        }

        Item {
            id: menuRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                dock.menuOpen = false;
            }

            MouseArea {
                anchors.fill: parent
                onClicked: dock.menuOpen = false
            }

            StyledRect {
                id: menuCard
                variant: "popup"
                width: 268
                implicitHeight: menuCol.implicitHeight + Tokens.spaceMd * 2
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 74
                x: {
                    const dockLeft = (parent.width - dockCard.width) / 2;
                    const desired = dockLeft + dock.menuAnchorX - width / 2;
                    return Math.max(Tokens.spaceLg, Math.min(parent.width - width - Tokens.spaceLg, desired));
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: function(mouse) { mouse.accepted = true; }
                }

                ColumnLayout {
                    id: menuCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceMd
                    spacing: Tokens.spaceXs

                    // Header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        Text {
                            text: dock.menuItem ? dock.menuItem.displayName : ""
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.Bold
                            color: Tokens.accentMauve
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: dock.menuItem ? (dock.menuItem.windows.length + " open") : ""
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.subtext0
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: Tokens.surface1
                    }

                    // New Window / Launch
                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 32
                        variant: "internal"
                        hovered: launchOptMouse.containsMouse

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceSm

                            Text {
                                text: "󰐕"
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.green
                            }
                            Text {
                                text: (dock.menuItem && dock.menuItem.windows.length > 0) ? "New Window" : "Launch"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: Tokens.text
                            }
                            Item { Layout.fillWidth: true }
                        }

                        MouseArea {
                            id: launchOptMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (dock.menuItem) {
                                    dock.launchApp(dock.menuItem.appId, null);
                                }
                                dock.menuOpen = false;
                            }
                        }
                    }

                    // Open Windows List (jump to specific window + workspace)
                    Repeater {
                        model: dock.menuItem ? dock.menuItem.windows : []

                        delegate: StyledRect {
                            id: winMenuRow
                            required property var modelData
                            readonly property int wsId: dock.workspaceIdFor(winMenuRow.modelData)
                            readonly property bool isMin: dock.isWindowMinimized(winMenuRow.modelData)

                            Layout.fillWidth: true
                            implicitHeight: 30
                            variant: "pill"
                            hovered: winJumpMouse.containsMouse

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Tokens.spaceSm
                                anchors.rightMargin: Tokens.spaceSm
                                spacing: Tokens.spaceSm

                                Text {
                                    visible: winMenuRow.isMin || winMenuRow.wsId > 0
                                    text: winMenuRow.isMin ? "MIN" : ("WS" + winMenuRow.wsId)
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    color: winMenuRow.isMin ? Tokens.yellow : Tokens.accentBlue
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: winMenuRow.modelData ? (winMenuRow.modelData.title || "Window") : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.text
                                }
                            }

                            MouseArea {
                                id: winJumpMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    dock.focusWindow(winMenuRow.modelData);
                                    dock.menuOpen = false;
                                }
                            }
                        }
                    }

                    // Toggle Floating
                    StyledRect {
                        visible: dock.menuItem && dock.menuItem.windows.length > 0
                        Layout.fillWidth: true
                        implicitHeight: 32
                        variant: "internal"
                        hovered: floatOptMouse.containsMouse

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceSm

                            Text {
                                text: "󰒄"
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.accentLavender
                            }
                            Text {
                                text: "Toggle Floating"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: Tokens.text
                            }
                            Item { Layout.fillWidth: true }
                        }

                        MouseArea {
                            id: floatOptMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dock.toggleFloatingForApp(dock.menuItem);
                                dock.menuOpen = false;
                            }
                        }
                    }

                    // Pin / Unpin
                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 32
                        variant: "internal"
                        hovered: pinOptMouse.containsMouse

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceSm

                            Text {
                                text: (dock.menuItem && dock.menuItem.isPinned) ? "󰐄" : "󰐃"
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.accentMauve
                            }
                            Text {
                                text: (dock.menuItem && dock.menuItem.isPinned) ? "Unpin from Dock" : "Pin to Dock"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: Tokens.text
                            }
                            Item { Layout.fillWidth: true }
                        }

                        MouseArea {
                            id: pinOptMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (dock.menuItem) {
                                    dock.togglePin(dock.menuItem.appId);
                                }
                                dock.menuOpen = false;
                            }
                        }
                    }

                    // Close Window / Close All
                    StyledRect {
                        visible: dock.menuItem && dock.menuItem.windows.length > 0
                        Layout.fillWidth: true
                        implicitHeight: 32
                        variant: "internal"
                        hovered: closeOptMouse.containsMouse

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceSm

                            Text {
                                text: "󰅖"
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.red
                            }
                            Text {
                                text: (dock.menuItem && dock.menuItem.windows.length > 1)
                                      ? ("Close All (" + dock.menuItem.windows.length + ")")
                                      : "Close Window"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: Tokens.red
                            }
                            Item { Layout.fillWidth: true }
                        }

                        MouseArea {
                            id: closeOptMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (dock.menuItem) {
                                    const wins = dock.menuItem.windows.slice();
                                    for (let i = 0; i < wins.length; i++) {
                                        dock.closeWindow(wins[i]);
                                    }
                                }
                                dock.menuOpen = false;
                            }
                        }
                    }
                }
            }
        }
    }

    DockMusicIsland {
        id: musicIsland
        screen: dock.screen
        configStore: dock.configStore
        mediaService: dock.mediaService
        revealed: dock.revealed
        iconPx: dock.iconPx
        dockCardWidth: dockCard.width
    }

    AiDockPill {
        id: aiIsland
        screen: dock.screen
        configStore: dock.configStore
        revealed: dock.revealed
        iconPx: dock.iconPx
        dockCardWidth: dockCard.width
        onScreenAnnotationRequested: function(payload) {
            dock.aiScreenAnnotationRequested(payload);
        }
    }
}
