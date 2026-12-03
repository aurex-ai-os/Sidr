pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "../../themes"
import "../../components"
import "../launcher"

PanelWindow {
    id: canvas

    property var configStore: null

    signal wallpaperSettingsRequested()
    signal aiSendRequested(string promptText)

    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string desktopDir: canvas.homeDir + "/Desktop"
    readonly property string layoutPath: canvas.homeDir + "/.local/share/sidr/desktop-layout.json"
    readonly property string scriptsDir: canvas.homeDir + "/.config/hypr/scripts"
    readonly property string hybridRunBin: canvas.homeDir + "/projects/ai-native-shell/bin/hybrid-run"

    readonly property bool iconsVisible: canvas.configStore ? canvas.configStore.showDesktopIcons : true
    readonly property int iconPx: canvas.configStore ? canvas.configStore.desktopIconSize : 56
    readonly property int gridSpacing: canvas.configStore ? canvas.configStore.desktopGridSpacing : 24
    readonly property bool useStacks: canvas.configStore ? canvas.configStore.desktopUseStacks : false
    readonly property bool showItemInfo: canvas.configStore ? canvas.configStore.desktopShowItemInfo : true
    readonly property string sortBy: canvas.configStore ? canvas.configStore.desktopSortBy : "none"
    readonly property var widgetRects: canvas.configStore ? canvas.configStore.desktopWidgetRects : []

    readonly property int cellW: canvas.iconPx + 42
    readonly property int cellH: canvas.iconPx + (canvas.showItemInfo ? 54 : 36)

    property var rawDesktopItems: []
    property var displayItems: []
    property var positionsMap: ({})
    property var tagsMap: ({})
    property var stackCollapsedMap: ({})
    property var selectedNames: []
    property string primarySelectedName: ""
    property bool layoutLoaded: false
    property double _lastSelfWriteMs: 0

    // Interactive states
    property string renamingName: ""
    property bool menuOpen: false
    property string menuMode: "wallpaper" // "wallpaper" | "icon" | "drop"
    property real menuX: 0
    property real menuY: 0
    property var menuTargetItem: null
    property var dropTargetItem: null
    property var pendingDropSources: []
    property real pendingDropX: 0
    property real pendingDropY: 0

    property bool viewOptionsOpen: false
    property bool getInfoOpen: false
    property var infoTargetItem: null

    property bool quickLookOpen: false
    property var quickLookItem: null
    property var quickLookData: null
    property bool quickLookLoading: false

    property bool showMarquee: false
    property real marqueeStartX: 0
    property real marqueeStartY: 0
    property real marqueeCurrX: 0
    property real marqueeCurrY: 0

    property bool rightDraggingIcon: false
    property real rightDragX: 0
    property real rightDragY: 0

    readonly property bool needsFocus: canvas.selectedNames.length > 0 || canvas.renamingName !== "" || canvas.menuOpen || canvas.quickLookOpen || canvas.viewOptionsOpen || canvas.getInfoOpen

    visible: true
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "ai-native-shell-desktop"
    WlrLayershell.keyboardFocus: canvas.needsFocus ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    function tagColorHex(tagId) {
        if (tagId === "red") return "#EF4444";
        if (tagId === "orange") return "#F97316";
        if (tagId === "yellow") return "#EAB308";
        if (tagId === "green") return "#22C55E";
        if (tagId === "blue") return "#3B82F6";
        if (tagId === "purple") return "#A855F7";
        if (tagId === "gray") return "#94A3B8";
        return "";
    }

    function intersectsWidgets(rx, ry, rw, rh) {
        const rects = canvas.widgetRects || [];
        const pad = 14;
        for (let i = 0; i < rects.length; i++) {
            const w = rects[i];
            if (!w || w.width <= 0 || w.height <= 0) continue;
            if (rx < (w.x + w.width + pad) && (rx + rw) > (w.x - pad)
                && ry < (w.y + w.height + pad) && (ry + rh) > (w.y - pad)) {
                return true;
            }
        }
        return false;
    }

    function clampPos(px, py) {
        const availW = canvas.width > 0 ? canvas.width : 1920;
        const availH = canvas.height > 0 ? canvas.height : 1080;
        const nx = Math.max(16, Math.min(availW - canvas.cellW - 16, Math.round(px)));
        const ny = Math.max(48, Math.min(availH - canvas.cellH - 76, Math.round(py)));
        return { x: nx, y: ny };
    }

    function computeRightToLeftGridSlots(count, preserveFreeform) {
        const availW = canvas.width > 0 ? canvas.width : 1920;
        const availH = canvas.height > 0 ? canvas.height : 1080;
        const stepX = canvas.cellW + canvas.gridSpacing;
        const stepY = canvas.cellH + Math.max(10, Math.round(canvas.gridSpacing * 0.7));
        const maxCols = Math.max(1, Math.floor((availW - 48) / stepX));
        const maxRows = Math.max(1, Math.floor((availH - 128) / stepY));

        const slots = [];
        const occupied = [];

        // Reserve existing non-overlapping manual positions if freeform sort === "none"
        for (let col = 0; col < maxCols; col++) {
            const gx = availW - 28 - canvas.cellW - col * stepX;
            if (gx < 16) break;
            for (let row = 0; row < maxRows; row++) {
                const gy = 52 + row * stepY;
                if (gy + canvas.cellH > availH - 76) break;
                if (!canvas.intersectsWidgets(gx, gy, canvas.cellW, canvas.cellH)) {
                    slots.push({ x: gx, y: gy });
                }
            }
        }
        if (slots.length === 0) {
            slots.push({ x: availW - canvas.cellW - 28, y: 52 });
        }
        return slots;
    }

    function rebuildDisplayItems() {
        const base = (canvas.rawDesktopItems || []).slice();
        if (!canvas.iconsVisible) {
            canvas.displayItems = [];
            return;
        }

        // Apply sorting
        const mode = canvas.sortBy || "none";
        if (mode === "name" || canvas.useStacks) {
            base.sort(function(a, b) {
                if (a.isDir !== b.isDir) return a.isDir ? -1 : 1;
                return (a.displayName || a.name).toLowerCase().localeCompare((b.displayName || b.name).toLowerCase());
            });
        } else if (mode === "kind") {
            base.sort(function(a, b) {
                const kCmp = (a.stackCategory || "").localeCompare(b.stackCategory || "");
                return kCmp !== 0 ? kCmp : (a.displayName || a.name).toLowerCase().localeCompare((b.displayName || b.name).toLowerCase());
            });
        } else if (mode === "modified") {
            base.sort(function(a, b) { return (b.mtime || 0) - (a.mtime || 0); });
        } else if (mode === "size") {
            base.sort(function(a, b) { return (b.sizeBytes || 0) - (a.sizeBytes || 0); });
        }

        let arranged = [];
        if (canvas.useStacks) {
            const catOrder = ["Folders", "Apps & EXEs", "Images", "Documents", "Archives", "Other"];
            const buckets = {};
            for (let i = 0; i < base.length; i++) {
                const it = base[i];
                const cat = it.stackCategory || "Other";
                if (!buckets[cat]) buckets[cat] = [];
                buckets[cat].push(it);
            }
            for (let c = 0; c < catOrder.length; c++) {
                const catName = catOrder[c];
                const grp = buckets[catName];
                if (!grp || grp.length === 0) continue;
                const isCollapsed = canvas.stackCollapsedMap[catName] !== false;
                if (grp.length > 1 && isCollapsed) {
                    const topIt = grp[0];
                    arranged.push({
                        name: "__stack__" + catName,
                        displayName: catName + " (" + grp.length + ")",
                        path: topIt.path,
                        isDir: false,
                        isDesktop: false,
                        isStack: true,
                        stackCategory: catName,
                        stackCount: grp.length,
                        isImage: topIt.isImage,
                        iconPath: topIt.iconPath,
                        iconName: topIt.iconName,
                        ext: topIt.ext,
                        kindLabel: "Stack · " + grp.length + " items",
                        sizeBytes: 0,
                        sizeStr: grp.length + " items",
                        mtime: topIt.mtime,
                        mtimeStr: ""
                    });
                } else {
                    if (grp.length > 1) {
                        arranged.push({
                            name: "__stack_hdr__" + catName,
                            displayName: "▾ " + catName,
                            path: grp[0].path,
                            isDir: false,
                            isDesktop: false,
                            isStack: true,
                            isStackExpandedHeader: true,
                            stackCategory: catName,
                            stackCount: grp.length,
                            isImage: false,
                            iconPath: "",
                            iconName: "folder",
                            ext: "",
                            kindLabel: "Collapse Stack",
                            sizeBytes: 0,
                            sizeStr: "Collapse",
                            mtime: 0,
                            mtimeStr: ""
                        });
                    }
                    for (let k = 0; k < grp.length; k++) {
                        arranged.push(grp[k]);
                    }
                }
            }
        } else {
            arranged = base;
        }

        const slots = canvas.computeRightToLeftGridSlots(arranged.length, mode === "none");
        const out = [];
        const usedRects = [];
        let slotIdx = 0;

        function collides(x1, y1, list) {
            for (let q = 0; q < list.length; q++) {
                const r = list[q];
                if (Math.abs(x1 - r.x) < canvas.cellW * 0.65 && Math.abs(y1 - r.y) < canvas.cellH * 0.65) {
                    return true;
                }
            }
            return canvas.intersectsWidgets(x1, y1, canvas.cellW, canvas.cellH);
        }

        for (let idx = 0; idx < arranged.length; idx++) {
            const item = Object.assign({}, arranged[idx]);
            const saved = (!canvas.useStacks && mode === "none" && canvas.positionsMap) ? canvas.positionsMap[item.name] : null;
            let px = 0;
            let py = 0;
            if (saved && typeof saved.x === "number" && typeof saved.y === "number") {
                const cp = canvas.clampPos(saved.x, saved.y);
                px = cp.x;
                py = cp.y;
            } else {
                while (slotIdx < slots.length && collides(slots[slotIdx].x, slots[slotIdx].y, usedRects)) {
                    slotIdx++;
                }
                const s = slotIdx < slots.length ? slots[slotIdx] : slots[idx % slots.length];
                px = s.x;
                py = s.y;
                slotIdx++;
            }
            usedRects.push({ x: px, y: py });
            item.x = px;
            item.y = py;
            item.tag = canvas.tagsMap ? (canvas.tagsMap[item.name] || "") : "";
            out.push(item);
        }
        canvas.displayItems = out;
    }

    function snapAllIconsToGrid() {
        const nextPos = {};
        if (canvas.configStore) {
            canvas.configStore.desktopSortBy = canvas.sortBy === "none" ? "name" : canvas.sortBy;
        }
        canvas.positionsMap = nextPos;
        canvas.rebuildDisplayItems();
        // Capture clean gridded coordinates into positionsMap and return sort to freeform
        const snapPos = {};
        for (let i = 0; i < canvas.displayItems.length; i++) {
            const it = canvas.displayItems[i];
            if (!it.isStack) snapPos[it.name] = { x: it.x, y: it.y };
        }
        canvas.positionsMap = snapPos;
        if (canvas.configStore) {
            canvas.configStore.desktopSortBy = "none";
            canvas.configStore.scheduleSave();
        }
        canvas.saveLayoutDebounced();
    }

    function saveLayoutDebounced() {
        saveLayoutTimer.restart();
    }

    function saveLayoutNow() {
        const payload = JSON.stringify({
            positions: canvas.positionsMap || {},
            tags: canvas.tagsMap || {},
            stacksCollapsed: canvas.stackCollapsedMap || {}
        }, null, 2) + "\n";
        canvas._lastSelfWriteMs = Date.now();
        saveLayoutProc.command = [
            "python3", "-c",
            "import os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p), exist_ok=True); tmp=p+'.tmp'; open(tmp,'w',encoding='utf-8').write(sys.argv[2]); os.replace(tmp,p)",
            canvas.layoutPath,
            payload
        ];
        saveLayoutProc.running = false;
        saveLayoutProc.running = true;
    }

    function applyLoadedLayout(rawText) {
        if (!rawText || rawText.trim() === "") {
            canvas.layoutLoaded = true;
            canvas.rebuildDisplayItems();
            return;
        }
        try {
            const p = JSON.parse(rawText);
            if (p && typeof p === "object") {
                canvas.positionsMap = (p.positions && typeof p.positions === "object") ? p.positions : {};
                canvas.tagsMap = (p.tags && typeof p.tags === "object") ? p.tags : {};
                canvas.stackCollapsedMap = (p.stacksCollapsed && typeof p.stacksCollapsed === "object") ? p.stacksCollapsed : {};
            }
        } catch (e) {}
        canvas.layoutLoaded = true;
        canvas.rebuildDisplayItems();
    }

    function refreshDesktopMetadata() {
        if (scanProc.running) {
            rescanTimer.restart();
            return;
        }
        scanProc.running = true;
    }

    function itemAtPoint(px, py, excludeNames) {
        for (let i = canvas.displayItems.length - 1; i >= 0; i--) {
            const it = canvas.displayItems[i];
            if (excludeNames && excludeNames.indexOf(it.name) >= 0) continue;
            if (px >= it.x && px <= it.x + canvas.cellW && py >= it.y && py <= it.y + canvas.cellH) {
                return it;
            }
        }
        return null;
    }

    function openItem(item) {
        if (!item) return;
        if (item.isStack) {
            const next = Object.assign({}, canvas.stackCollapsedMap || {});
            const currentlyCollapsed = next[item.stackCategory] !== false;
            next[item.stackCategory] = !currentlyCollapsed;
            canvas.stackCollapsedMap = next;
            canvas.saveLayoutDebounced();
            canvas.rebuildDisplayItems();
            return;
        }
        if (item.isDesktop) {
            Quickshell.execDetached(["gio", "launch", item.path]);
        } else if (String(item.ext || "").toLowerCase() === "exe") {
            Quickshell.execDetached([
                "sh", "-c",
                "if [ -x \"$1\" ]; then exec \"$1\" \"$2\"; else exec hybrid-run \"$2\"; fi",
                "sidr-desktop-exe",
                canvas.hybridRunBin,
                item.path
            ]);
        } else {
            Quickshell.execDetached(["xdg-open", item.path]);
        }
    }

    function triggerQuickLook(item) {
        if (!item || item.isStack) return;
        canvas.quickLookItem = {
            kind: "file",
            title: item.displayName || item.name,
            path: item.path,
            ext: item.ext || (item.isDir ? "folder" : "file"),
            badge: item.kindLabel || "File"
        };
        canvas.quickLookOpen = true;
        canvas.quickLookLoading = true;
        qlProc.command = ["python3", canvas.scriptsDir + "/spotlight-search.py", "--preview", item.path];
        qlProc.running = false;
        qlProc.running = true;
    }

    function trashSelected() {
        const names = canvas.selectedNames || [];
        if (names.length === 0) return;
        const paths = [];
        for (let i = 0; i < canvas.displayItems.length; i++) {
            const it = canvas.displayItems[i];
            if (!it.isStack && names.indexOf(it.name) >= 0) paths.push(it.path);
        }
        if (paths.length === 0) return;
        const cmd = ["gio", "trash"].concat(paths);
        Quickshell.execDetached(cmd);
        canvas.selectedNames = [];
        canvas.primarySelectedName = "";
        Qt.callLater(function() { rescanTimer.restart(); });
    }

    function commitRename(item, newNameRaw) {
        canvas.renamingName = "";
        if (!item || item.isStack) return;
        const newName = String(newNameRaw || "").trim();
        if (newName === "" || newName === item.name || newName.indexOf("/") >= 0) return;
        const newPath = canvas.desktopDir + "/" + newName;
        // Preserve custom desktop coordinates across rename
        const nextPos = Object.assign({}, canvas.positionsMap || {});
        if (nextPos[item.name]) {
            nextPos[newName] = nextPos[item.name];
            delete nextPos[item.name];
            canvas.positionsMap = nextPos;
            canvas.saveLayoutDebounced();
        }
        opProc.command = ["mv", "-n", item.path, newPath];
        opProc.running = false;
        opProc.running = true;
    }

    function handleMenuAction(actionId, extra) {
        const target = canvas.menuTargetItem;
        if (actionId === "new_folder") {
            opProc.command = [
                "python3", "-c",
                "import pathlib,sys; d=pathlib.Path(sys.argv[1]); d.mkdir(parents=True,exist_ok=True); n=0\nwhile True:\n  cand=d/('Untitled Folder' if n==0 else f'Untitled Folder {n+1}')\n  if not cand.exists(): cand.mkdir(); break\n  n+=1",
                canvas.desktopDir
            ];
            opProc.running = true;
        } else if (actionId === "new_note") {
            opProc.command = [
                "python3", "-c",
                "import pathlib,sys; d=pathlib.Path(sys.argv[1]); d.mkdir(parents=True,exist_ok=True); n=0\nwhile True:\n  cand=d/('Note.txt' if n==0 else f'Note {n+1}.txt')\n  if not cand.exists(): cand.write_text('',encoding='utf-8'); break\n  n+=1",
                canvas.desktopDir
            ];
            opProc.running = true;
        } else if (actionId === "wallpaper") {
            canvas.wallpaperSettingsRequested();
        } else if (actionId === "edit_widgets") {
            if (canvas.configStore) canvas.configStore.widgetEditMode = !canvas.configStore.widgetEditMode;
        } else if (actionId === "use_stacks") {
            if (canvas.configStore) {
                canvas.configStore.desktopUseStacks = !canvas.configStore.desktopUseStacks;
                canvas.configStore.scheduleSave();
            }
        } else if (actionId === "sort_by") {
            if (canvas.configStore) {
                canvas.configStore.desktopSortBy = extra || "none";
                canvas.configStore.scheduleSave();
            }
        } else if (actionId === "snap_grid") {
            canvas.snapAllIconsToGrid();
        } else if (actionId === "view_options") {
            canvas.viewOptionsOpen = true;
        } else if (actionId === "open" && target) {
            canvas.openItem(target);
        } else if (actionId === "open_with" && target) {
            Quickshell.execDetached(["sh", "-c", "command -v kdialog >/dev/null && kdialog --getopenurl \"$1\" || xdg-open \"$1\"", "ow", target.path]);
        } else if (actionId === "get_info" && target) {
            canvas.infoTargetItem = target;
            canvas.getInfoOpen = true;
        } else if (actionId === "rename" && target) {
            canvas.renamingName = target.name;
        } else if (actionId === "duplicate" && target) {
            opProc.command = [
                "python3", "-c",
                "import pathlib,shutil,sys; p=pathlib.Path(sys.argv[1]); n=1\nwhile True:\n  cand=p.with_name(f'{p.stem} copy'+(f' {n}' if n>1 else '')+p.suffix)\n  if not cand.exists():\n    shutil.copytree(p,cand) if p.is_dir() else shutil.copy2(p,cand)\n    break\n  n+=1",
                target.path
            ];
            opProc.running = true;
        } else if (actionId === "compress" && target) {
            opProc.command = [
                "python3", "-c",
                "import pathlib,shutil,sys; p=pathlib.Path(sys.argv[1]); out=p.with_suffix('.zip'); base=str(p.with_suffix(''))\nshutil.make_archive(base, 'zip', root_dir=str(p.parent), base_dir=p.name)",
                target.path
            ];
            opProc.running = true;
        } else if (actionId === "copy_path" && target) {
            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "cp-path", target.path]);
        } else if (actionId === "copy_file" && target) {
            Quickshell.execDetached(["sh", "-c", "printf 'file://%s\n' \"$1\" | wl-copy --type text/uri-list", "cp-uri", target.path]);
        } else if (actionId === "open_terminal" && target) {
            const dir = target.isDir ? target.path : canvas.desktopDir;
            Quickshell.execDetached(["kitty", "--directory", dir]);
        } else if (actionId === "send_ai" && target) {
            canvas.aiSendRequested("Help me inspect or organize desktop item: " + target.path);
        } else if (actionId === "trash" && target) {
            if (canvas.selectedNames.indexOf(target.name) < 0) canvas.selectedNames = [target.name];
            canvas.trashSelected();
        } else if (actionId === "drop_open_with" && canvas.dropTargetItem && canvas.pendingDropSources.length > 0) {
            const app = canvas.dropTargetItem;
            const srcPath = canvas.pendingDropSources[0].path;
            if (app.isDesktop) {
                Quickshell.execDetached(["gio", "launch", app.path, srcPath]);
            } else if (app.ext === "exe") {
                Quickshell.execDetached([
                    "sh", "-c",
                    "if [ -x \"$1\" ]; then exec \"$1\" \"$2\" \"$3\"; else exec hybrid-run \"$2\" \"$3\"; fi",
                    "sidr-drop-exe",
                    canvas.hybridRunBin,
                    app.path,
                    srcPath
                ]);
            }
        } else if ((actionId === "drop_move" || actionId === "drop_copy" || actionId === "drop_alias") && canvas.pendingDropSources.length > 0) {
            const destDir = (canvas.dropTargetItem && canvas.dropTargetItem.isDir) ? canvas.dropTargetItem.path : canvas.desktopDir;
            if (destDir === canvas.desktopDir && actionId === "drop_move") {
                const nextPos = Object.assign({}, canvas.positionsMap || {});
                for (let k = 0; k < canvas.pendingDropSources.length; k++) {
                    const src = canvas.pendingDropSources[k];
                    const cp = canvas.clampPos(canvas.pendingDropX + k * 14, canvas.pendingDropY + k * 14);
                    nextPos[src.name] = cp;
                }
                canvas.positionsMap = nextPos;
                canvas.saveLayoutDebounced();
                canvas.rebuildDisplayItems();
                return;
            }
            const srcPaths = [];
            for (let k = 0; k < canvas.pendingDropSources.length; k++) srcPaths.push(canvas.pendingDropSources[k].path);
            opProc.command = [
                "python3", "-c",
                "import pathlib,shutil,sys; mode=sys.argv[1]; dst=pathlib.Path(sys.argv[2]); srcs=[pathlib.Path(s) for s in sys.argv[3:]]\nfor s in srcs:\n  tgt=dst/s.name\n  if tgt==s and mode=='copy': tgt=dst/(s.stem+' copy'+s.suffix)\n  elif tgt==s and mode=='alias': tgt=dst/(s.stem+' alias'+s.suffix)\n  if mode=='move': shutil.move(str(s), str(tgt))\n  elif mode=='copy': shutil.copytree(s,tgt) if s.is_dir() else shutil.copy2(s,tgt)\n  elif mode=='alias': tgt.symlink_to(s)",
                actionId.replace("drop_", ""),
                destDir
            ].concat(srcPaths);
            opProc.running = true;
        }
    }

    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", canvas.desktopDir]);
        canvas.refreshDesktopMetadata();
    }

    onWidthChanged: canvas.rebuildDisplayItems()
    onHeightChanged: canvas.rebuildDisplayItems()
    onIconsVisibleChanged: canvas.rebuildDisplayItems()
    onIconPxChanged: canvas.rebuildDisplayItems()
    onGridSpacingChanged: canvas.rebuildDisplayItems()
    onUseStacksChanged: canvas.rebuildDisplayItems()
    onShowItemInfoChanged: canvas.rebuildDisplayItems()
    onSortByChanged: canvas.rebuildDisplayItems()
    onWidgetRectsChanged: Qt.callLater(canvas.rebuildDisplayItems)

    Connections {
        target: canvas.configStore
        ignoreUnknownSignals: true
        function onDesktopActionSeqChanged() {
            if (canvas.configStore && canvas.configStore.desktopActionName === "reset") {
                canvas.positionsMap = {};
                canvas.tagsMap = {};
                canvas.stackCollapsedMap = {};
                canvas.saveLayoutNow();
                canvas.rebuildDisplayItems();
            }
        }
    }

    FolderListModel {
        id: folderWatcher
        folder: "file://" + canvas.desktopDir
        showDirs: true
        showFiles: true
        showHidden: false
        showDotAndDotDot: false
        onCountChanged: rescanTimer.restart()
        onStatusChanged: {
            if (status === FolderListModel.Ready) rescanTimer.restart();
        }
    }

    Timer {
        id: rescanTimer
        interval: 90
        repeat: false
        onTriggered: canvas.refreshDesktopMetadata()
    }

    Timer {
        id: saveLayoutTimer
        interval: 200
        repeat: false
        onTriggered: canvas.saveLayoutNow()
    }

    Process {
        id: saveLayoutProc
        command: ["true"]
        running: false
    }

    Process {
        id: opProc
        command: ["true"]
        running: false
        onExited: rescanTimer.restart()
    }

    Process {
        id: qlProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                canvas.quickLookLoading = false;
                try {
                    canvas.quickLookData = JSON.parse((text || "").trim() || "{}");
                } catch (e) {
                    canvas.quickLookData = { ok: false, error: "Preview failed" };
                }
            }
        }
    }

    Process {
        id: scanProc
        command: [
            "python3", "-c",
            "import datetime,hashlib,json,os,pathlib,re,sys;" +
            "d=pathlib.Path(sys.argv[1]); h=pathlib.Path.home(); icons=h/'.local'/'share'/'sidr'/'icons'; d.mkdir(parents=True,exist_ok=True);" +
            "img_ext={'.png','.jpg','.jpeg','.webp','.gif','.svg','.bmp'}; doc_ext={'.pdf','.txt','.md','.doc','.docx','.odt','.rtf','.csv','.xlsx'}; arc_ext={'.zip','.tar','.gz','.xz','.zst','.7z','.rar'};" +
            "out=[]\n" +
            "def hsz(n):\n" +
            "  v=float(n)\n" +
            "  for u in ('B','KB','MB','GB'):\n" +
            "    if v<1024 or u=='GB': return f'{int(v)} {u}' if u=='B' else f'{v:.1f} {u}'\n" +
            "    v/=1024\n" +
            "  return f'{n} B'\n" +
            "for entry in sorted(d.iterdir(), key=lambda p:p.name.lower()):\n" +
            "  if entry.name.startswith('.'): continue\n" +
            "  try: st=entry.stat()\n" +
            "  except OSError: continue\n" +
            "  is_dir=entry.is_dir(); ext='' if is_dir else entry.suffix.lower(); ext_s=ext.lstrip('.');\n" +
            "  is_desk=(not is_dir and ext=='.desktop'); disp=entry.name; ic=''; k_lbl=('Folder' if is_dir else (ext_s.upper()+' File' if ext_s else 'File'))\n" +
            "  if is_desk:\n" +
            "    for ln in entry.read_text(errors='ignore').splitlines():\n" +
            "      if ln.startswith('Name='): disp=ln[5:].strip()\n" +
            "      elif ln.startswith('Icon='): ic=ln[5:].strip()\n" +
            "    k_lbl='Application Shortcut'\n" +
            "  elif ext=='.exe':\n" +
            "    dig=hashlib.sha1(str(entry).encode()).hexdigest()[:8]; k_lbl='Windows App (.exe)'\n" +
            "    if icons.is_dir():\n" +
            "      for p in icons.glob(f'*-{dig}.*'): ic=str(p); break\n" +
            "  is_img=(not is_dir and ext in img_ext)\n" +
            "  cat='Folders' if is_dir else ('Images' if is_img else ('Apps & EXEs' if (is_desk or ext=='.exe' or ext=='.appimage') else ('Documents' if ext in doc_ext else ('Archives' if ext in arc_ext else 'Other'))))\n" +
            "  sz_s=(f'{sum(1 for _ in entry.iterdir())} items' if is_dir else hsz(st.st_size))\n" +
            "  mt_s=datetime.datetime.fromtimestamp(st.st_mtime).strftime('%Y-%m-%d %H:%M')\n" +
            "  out.append({'name':entry.name,'displayName':disp,'path':str(entry),'isDir':is_dir,'isDesktop':is_desk,'isImage':is_img,'iconPath':ic,'iconName':('folder' if is_dir else ('window' if ext=='.exe' else ('launcher' if is_desk else 'image' if is_img else 'search'))),'ext':ext_s,'kindLabel':k_lbl,'stackCategory':cat,'sizeBytes':0 if is_dir else st.st_size,'sizeStr':sz_s,'mtime':st.st_mtime,'mtimeStr':mt_s})\n" +
            "print(json.dumps(out))",
            canvas.desktopDir
        ]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const arr = JSON.parse((text || "").trim() || "[]");
                    if (Array.isArray(arr)) {
                        canvas.rawDesktopItems = arr;
                        canvas.rebuildDisplayItems();
                    }
                } catch (e) {}
            }
        }
    }

    FileView {
        id: layoutFile
        path: canvas.layoutPath
        preload: true
        watchChanges: true
        printErrors: false
        onLoaded: canvas.applyLoadedLayout(layoutFile.text())
        onLoadFailed: canvas.applyLoadedLayout("")
        onFileChanged: {
            if (Date.now() - canvas._lastSelfWriteMs > 500) layoutFile.reload();
        }
    }

    // Main Interactive Wallpaper Backdrop (Selection, Marquee Left+Right, External Drops, Menus)
    MouseArea {
        id: wallpaperMouse
        anchors.fill: parent
        z: 1
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property real pressX: 0
        property real pressY: 0
        property int pressBtn: Qt.NoButton
        property bool movedFar: false

        onPressed: function(mouse) {
            canvas.menuOpen = false;
            canvas.viewOptionsOpen = false;
            canvas.getInfoOpen = false;
            canvas.renamingName = "";
            if (!(mouse.modifiers & Qt.ControlModifier)) {
                canvas.selectedNames = [];
                canvas.primarySelectedName = "";
            }
            wallpaperMouse.pressX = mouse.x;
            wallpaperMouse.pressY = mouse.y;
            wallpaperMouse.pressBtn = mouse.button;
            wallpaperMouse.movedFar = false;
            canvas.marqueeStartX = mouse.x;
            canvas.marqueeStartY = mouse.y;
            canvas.marqueeCurrX = mouse.x;
            canvas.marqueeCurrY = mouse.y;
            wallpaperMouse.forceActiveFocus();
        }

        onPositionChanged: function(mouse) {
            if (wallpaperMouse.pressBtn === Qt.NoButton) return;
            const dist = Math.hypot(mouse.x - wallpaperMouse.pressX, mouse.y - wallpaperMouse.pressY);
            if (dist > 6) {
                wallpaperMouse.movedFar = true;
                canvas.showMarquee = true;
                canvas.marqueeCurrX = mouse.x;
                canvas.marqueeCurrY = mouse.y;
                const x0 = Math.min(canvas.marqueeStartX, canvas.marqueeCurrX);
                const y0 = Math.min(canvas.marqueeStartY, canvas.marqueeCurrY);
                const x1 = Math.max(canvas.marqueeStartX, canvas.marqueeCurrX);
                const y1 = Math.max(canvas.marqueeStartY, canvas.marqueeCurrY);
                const sel = [];
                for (let i = 0; i < canvas.displayItems.length; i++) {
                    const it = canvas.displayItems[i];
                    if (it.x < x1 && (it.x + canvas.cellW) > x0 && it.y < y1 && (it.y + canvas.cellH) > y0) {
                        sel.push(it.name);
                    }
                }
                canvas.selectedNames = sel;
                canvas.primarySelectedName = sel.length > 0 ? sel[0] : "";
            }
        }

        onReleased: function(mouse) {
            const wasRightNoDrag = (mouse.button === Qt.RightButton && !wallpaperMouse.movedFar);
            canvas.showMarquee = false;
            wallpaperMouse.pressBtn = Qt.NoButton;
            if (wasRightNoDrag) {
                canvas.menuMode = "wallpaper";
                canvas.menuTargetItem = null;
                canvas.menuX = Math.max(12, Math.min((canvas.width || 1920) - 252, mouse.x));
                canvas.menuY = Math.max(48, Math.min((canvas.height || 1080) - 320, mouse.y));
                canvas.menuOpen = true;
            }
        }

        Keys.onPressed: function(event) {
            if (canvas.renamingName !== "") return;
            if (event.key === Qt.Key_Escape) {
                canvas.menuOpen = false;
                canvas.viewOptionsOpen = false;
                canvas.getInfoOpen = false;
                canvas.quickLookOpen = false;
                canvas.selectedNames = [];
                if (canvas.configStore && canvas.configStore.widgetEditMode) {
                    canvas.configStore.widgetEditMode = false;
                }
                event.accepted = true;
            } else if (event.key === Qt.Key_Space && canvas.primarySelectedName !== "") {
                const it = canvas.displayItems.find(function(x) { return x.name === canvas.primarySelectedName; });
                if (it) canvas.triggerQuickLook(it);
                event.accepted = true;
            } else if ((event.key === Qt.Key_F2 || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && canvas.primarySelectedName !== "") {
                canvas.renamingName = canvas.primarySelectedName;
                event.accepted = true;
            } else if (event.key === Qt.Key_Delete && canvas.selectedNames.length > 0) {
                canvas.trashSelected();
                event.accepted = true;
            }
        }
    }

    // External drag-and-drop onto Desktop (e.g. from Dolphin/browser)
    DropArea {
        anchors.fill: parent
        z: 0
        onDropped: function(drop) {
            if (!drop.hasUrls || !drop.urls || drop.urls.length === 0) return;
            const sources = [];
            for (let i = 0; i < drop.urls.length; i++) {
                const raw = String(drop.urls[i] || "");
                const clean = raw.startsWith("file://") ? decodeURIComponent(raw.slice(7)) : raw;
                if (clean !== "") sources.push(clean);
            }
            if (sources.length === 0) return;
            opProc.command = [
                "python3", "-c",
                "import pathlib,shutil,sys; dst=pathlib.Path(sys.argv[1]); srcs=[pathlib.Path(s) for s in sys.argv[2:]]\nfor s in srcs:\n  if not s.exists(): continue\n  tgt=dst/s.name\n  if tgt.exists(): tgt=dst/(s.stem+' copy'+s.suffix)\n  shutil.copytree(s,tgt) if s.is_dir() else shutil.copy2(s,tgt)",
                canvas.desktopDir
            ].concat(sources);
            opProc.running = true;
        }
    }

    // Desktop Icons Repeater
    Repeater {
        model: canvas.displayItems

        delegate: Item {
            id: iconTile
            required property var modelData
            readonly property bool isSel: canvas.selectedNames.indexOf(iconTile.modelData.name) >= 0
            readonly property bool isRenaming: canvas.renamingName === iconTile.modelData.name
            readonly property string tagHex: canvas.tagColorHex(iconTile.modelData.tag || "")

            x: iconTile.modelData.x
            y: iconTile.modelData.y
            width: canvas.cellW
            height: canvas.cellH
            z: isSel ? 15 : 10

            Behavior on x {
                enabled: !Tokens.reducedMotion && !iconMouse.pressed
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }
            Behavior on y {
                enabled: !Tokens.reducedMotion && !iconMouse.pressed
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }

            Rectangle {
                anchors.fill: parent
                radius: 14
                color: iconTile.isSel
                       ? Qt.rgba(0.231, 0.510, 0.965, 0.28)
                       : (iconMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
                border.width: iconTile.isSel ? 1.5 : (iconMouse.containsMouse ? 1 : 0)
                border.color: iconTile.isSel ? Tokens.accentBlue : Tokens.rimHighlight
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 6
                spacing: 4

                // Icon / Live Image Thumbnail / Stack Pile
                Item {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: canvas.iconPx
                    Layout.preferredHeight: canvas.iconPx

                    // Back card illusion for collapsed Stack
                    Rectangle {
                        visible: !!iconTile.modelData.isStack && !iconTile.modelData.isStackExpandedHeader
                        anchors.centerIn: parent
                        anchors.horizontalCenterOffset: 4
                        anchors.verticalCenterOffset: -4
                        width: canvas.iconPx - 6
                        height: canvas.iconPx - 6
                        radius: 10
                        color: Qt.rgba(1, 1, 1, 0.16)
                        border.width: 1
                        border.color: Tokens.rimHighlight
                    }

                    // Live image thumbnail
                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        clip: true
                        visible: !!iconTile.modelData.isImage
                        color: Tokens.crust
                        border.width: 1
                        border.color: Tokens.rimHighlight

                        Image {
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: 128
                            sourceSize.height: 128
                            source: iconTile.modelData.isImage ? ("file://" + iconTile.modelData.path) : ""
                        }
                    }

                    // Extracted PNG/ICO app icon or XDG themed icon
                    Image {
                        anchors.centerIn: parent
                        width: canvas.iconPx - 4
                        height: canvas.iconPx - 4
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        visible: !iconTile.modelData.isImage && !!iconTile.modelData.iconPath && String(iconTile.modelData.iconPath).startsWith("/")
                        source: (iconTile.modelData.iconPath && String(iconTile.modelData.iconPath).startsWith("/")) ? ("file://" + iconTile.modelData.iconPath) : ""
                    }

                    IconImage {
                        id: desktopThemedIcon
                        anchors.centerIn: parent
                        implicitSize: canvas.iconPx - 4
                        visible: !iconTile.modelData.isImage && !!iconTile.modelData.iconPath && !String(iconTile.modelData.iconPath).startsWith("/")
                        source: (iconTile.modelData.iconPath && !String(iconTile.modelData.iconPath).startsWith("/"))
                                ? Quickshell.iconPath(iconTile.modelData.iconPath, "application-x-executable")
                                : ""
                    }

                    // Fallback Liquid Glass vector glyph
                    StyledRect {
                        anchors.centerIn: parent
                        width: canvas.iconPx - 6
                        height: canvas.iconPx - 6
                        radius: 12
                        variant: "recessed"
                        visible: !iconTile.modelData.isImage && (!iconTile.modelData.iconPath || (desktopThemedIcon.visible && desktopThemedIcon.status === Image.Null))

                        MonoIcon {
                            anchors.centerIn: parent
                            name: iconTile.modelData.iconName || (iconTile.modelData.isDir ? "folder" : "search")
                            size: Math.round(canvas.iconPx * 0.48)
                            color: iconTile.modelData.isDir ? Tokens.accentBlue : Tokens.accentMauve
                        }
                    }

                    // Stack item count pill
                    Rectangle {
                        visible: !!iconTile.modelData.isStack && !iconTile.modelData.isStackExpandedHeader
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        implicitWidth: Math.max(18, stCnt.implicitWidth + 8)
                        height: 16
                        radius: 8
                        color: Tokens.accentMauve

                        Text {
                            id: stCnt
                            anchors.centerIn: parent
                            text: String(iconTile.modelData.stackCount || "")
                            font.family: Tokens.fontMono
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: Tokens.accentText
                        }
                    }
                }

                // Label + Tag Dot OR Inline Rename Box
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    visible: !iconTile.isRenaming

                    Rectangle {
                        visible: iconTile.tagHex !== ""
                        implicitWidth: 7
                        implicitHeight: 7
                        radius: 3.5
                        color: iconTile.tagHex !== "" ? iconTile.tagHex : "transparent"
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: iconTile.modelData.displayName || iconTile.modelData.name || ""
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: "#F4F6FB"
                        style: Text.Outline
                        styleColor: "#99000000"
                        maximumLineCount: 2
                        wrapMode: Text.WrapAnywhere
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: iconTile.isRenaming
                    Layout.fillWidth: true
                    implicitHeight: 22
                    radius: 6
                    color: Tokens.base
                    border.width: 1.5
                    border.color: Tokens.accentBlue

                    TextInput {
                        id: renameInput
                        anchors.fill: parent
                        anchors.leftMargin: 4
                        anchors.rightMargin: 4
                        verticalAlignment: Text.AlignVCenter
                        horizontalAlignment: Text.AlignHCenter
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.text
                        selectByMouse: true
                        clip: true

                        onVisibleChanged: {
                            if (visible) {
                                text = iconTile.modelData.name || "";
                                forceActiveFocus();
                                const dot = text.lastIndexOf(".");
                                if (!iconTile.modelData.isDir && dot > 0) select(0, dot);
                                else selectAll();
                            }
                        }
                        Keys.onReturnPressed: canvas.commitRename(iconTile.modelData, text)
                        Keys.onEnterPressed: canvas.commitRename(iconTile.modelData, text)
                        Keys.onEscapePressed: canvas.renamingName = ""
                        onActiveFocusChanged: {
                            if (!activeFocus && iconTile.isRenaming) canvas.commitRename(iconTile.modelData, text);
                        }
                    }
                }

                Text {
                    visible: canvas.showItemInfo && !iconTile.isRenaming
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: iconTile.modelData.sizeStr || ""
                    font.family: Tokens.fontMono
                    font.pixelSize: 9
                    color: Tokens.subtext0
                    elide: Text.ElideRight
                }
            }

            MouseArea {
                id: iconMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                visible: !iconTile.isRenaming
                cursorShape: Qt.PointingHandCursor
                property real startGlobalX: 0
                property real startGlobalY: 0
                property real origX: 0
                property real origY: 0
                property bool dragMoved: false
                property int btnPressed: Qt.NoButton
                property var origMulti: ({})

                onPressed: function(mouse) {
                    canvas.menuOpen = false;
                    canvas.viewOptionsOpen = false;
                    canvas.getInfoOpen = false;
                    const gp = iconTile.mapToItem(null, mouse.x, mouse.y);
                    iconMouse.startGlobalX = gp.x;
                    iconMouse.startGlobalY = gp.y;
                    iconMouse.origX = iconTile.x;
                    iconMouse.origY = iconTile.y;
                    iconMouse.dragMoved = false;
                    iconMouse.btnPressed = mouse.button;

                    if (mouse.button === Qt.LeftButton && (mouse.modifiers & Qt.ControlModifier)) {
                        const cur = canvas.selectedNames.slice();
                        const idx = cur.indexOf(iconTile.modelData.name);
                        if (idx >= 0) cur.splice(idx, 1);
                        else cur.push(iconTile.modelData.name);
                        canvas.selectedNames = cur;
                    } else if (canvas.selectedNames.indexOf(iconTile.modelData.name) < 0) {
                        canvas.selectedNames = [iconTile.modelData.name];
                    }
                    canvas.primarySelectedName = iconTile.modelData.name;
                    const snap = {};
                    for (let i = 0; i < canvas.displayItems.length; i++) {
                        const it = canvas.displayItems[i];
                        if (canvas.selectedNames.indexOf(it.name) >= 0) snap[it.name] = { x: it.x, y: it.y };
                    }
                    iconMouse.origMulti = snap;
                    wallpaperMouse.forceActiveFocus();
                }

                onPositionChanged: function(mouse) {
                    if (iconMouse.btnPressed === Qt.NoButton) return;
                    const gp = iconTile.mapToItem(null, mouse.x, mouse.y);
                    const dx = gp.x - iconMouse.startGlobalX;
                    const dy = gp.y - iconMouse.startGlobalY;
                    if (Math.hypot(dx, dy) > 6) {
                        iconMouse.dragMoved = true;
                        if (iconMouse.btnPressed === Qt.LeftButton && !iconTile.modelData.isStack) {
                            const nextPos = Object.assign({}, canvas.positionsMap || {});
                            for (const nm in iconMouse.origMulti) {
                                const cp = canvas.clampPos(iconMouse.origMulti[nm].x + dx, iconMouse.origMulti[nm].y + dy);
                                nextPos[nm] = cp;
                            }
                            canvas.positionsMap = nextPos;
                            if (canvas.configStore && canvas.configStore.desktopSortBy !== "none") {
                                canvas.configStore.desktopSortBy = "none";
                            }
                            canvas.rebuildDisplayItems();
                        } else if (iconMouse.btnPressed === Qt.RightButton && !iconTile.modelData.isStack) {
                            canvas.rightDraggingIcon = true;
                            canvas.rightDragX = gp.x;
                            canvas.rightDragY = gp.y;
                        }
                    }
                }

                onReleased: function(mouse) {
                    const gp = iconTile.mapToItem(null, mouse.x, mouse.y);
                    const wasRight = (iconMouse.btnPressed === Qt.RightButton);
                    const moved = iconMouse.dragMoved;
                    iconMouse.btnPressed = Qt.NoButton;
                    canvas.rightDraggingIcon = false;

                    if (moved && !wasRight && !iconTile.modelData.isStack) {
                        canvas.saveLayoutDebounced();
                    } else if (wasRight && !moved && !iconTile.modelData.isStack) {
                        canvas.menuMode = "icon";
                        canvas.menuTargetItem = iconTile.modelData;
                        canvas.menuX = Math.max(12, Math.min((canvas.width || 1920) - 252, gp.x));
                        canvas.menuY = Math.max(48, Math.min((canvas.height || 1080) - 390, gp.y));
                        canvas.menuOpen = true;
                    } else if (wasRight && moved && !iconTile.modelData.isStack) {
                        const dragSources = [];
                        for (let i = 0; i < canvas.displayItems.length; i++) {
                            const d = canvas.displayItems[i];
                            if (!d.isStack && canvas.selectedNames.indexOf(d.name) >= 0) dragSources.push(d);
                        }
                        if (dragSources.length === 0) dragSources.push(iconTile.modelData);
                        canvas.pendingDropSources = dragSources;
                        canvas.pendingDropX = gp.x - canvas.cellW * 0.5;
                        canvas.pendingDropY = gp.y - canvas.cellH * 0.5;
                        canvas.dropTargetItem = canvas.itemAtPoint(gp.x, gp.y, canvas.selectedNames);
                        canvas.menuMode = "drop";
                        canvas.menuX = Math.max(12, Math.min((canvas.width || 1920) - 252, gp.x));
                        canvas.menuY = Math.max(48, Math.min((canvas.height || 1080) - 200, gp.y));
                        canvas.menuOpen = true;
                    }
                }

                onDoubleClicked: function(mouse) {
                    if (mouse.button === Qt.LeftButton) {
                        canvas.openItem(iconTile.modelData);
                    }
                }
            }
        }
    }

    // Marquee Rubber-Band Selection Box (Left + Right Drag)
    Rectangle {
        visible: canvas.showMarquee
        z: 40
        x: Math.min(canvas.marqueeStartX, canvas.marqueeCurrX)
        y: Math.min(canvas.marqueeStartY, canvas.marqueeCurrY)
        width: Math.abs(canvas.marqueeCurrX - canvas.marqueeStartX)
        height: Math.abs(canvas.marqueeCurrY - canvas.marqueeStartY)
        radius: 6
        color: Qt.rgba(0.231, 0.510, 0.965, 0.18)
        border.width: 1.5
        border.color: Tokens.accentBlue
    }

    // Right-click Drag Ghost Indicator
    StyledRect {
        visible: canvas.rightDraggingIcon
        variant: "popup"
        radius: 10
        z: 85
        x: canvas.rightDragX + 12
        y: canvas.rightDragY + 12
        width: dragHintTxt.implicitWidth + 18
        height: 28

        Text {
            id: dragHintTxt
            anchors.centerIn: parent
            text: "Drop for Move / Copy / Alias…"
            font.family: Tokens.fontSans
            font.pixelSize: 11
            color: Tokens.accentBlue
        }
    }

    // Context Menus, View Options & Get Info Modals
    DesktopContextMenu {
        visible: canvas.menuOpen
        x: canvas.menuX
        y: canvas.menuY
        mode: canvas.menuMode
        targetItem: canvas.menuTargetItem
        dropTargetItem: canvas.dropTargetItem
        useStacks: canvas.useStacks
        sortBy: canvas.sortBy
        editWidgetsActive: canvas.configStore ? canvas.configStore.widgetEditMode : false
        activeTag: canvas.menuTargetItem ? (canvas.tagsMap[canvas.menuTargetItem.name] || "") : ""
        onActionTriggered: function(act, extra) { canvas.handleMenuAction(act, extra); }
        onTagSelected: function(tagId) {
            if (!canvas.menuTargetItem) return;
            const next = Object.assign({}, canvas.tagsMap || {});
            if (tagId === "") delete next[canvas.menuTargetItem.name];
            else next[canvas.menuTargetItem.name] = tagId;
            canvas.tagsMap = next;
            canvas.saveLayoutDebounced();
            canvas.rebuildDisplayItems();
        }
        onCloseRequested: canvas.menuOpen = false
    }

    DesktopViewOptions {
        visible: canvas.viewOptionsOpen
        anchors.centerIn: parent
        configStore: canvas.configStore
        onSnapToGridRequested: canvas.snapAllIconsToGrid()
        onCloseRequested: canvas.viewOptionsOpen = false
    }

    DesktopInfoModal {
        visible: canvas.getInfoOpen
        anchors.centerIn: parent
        itemData: canvas.infoTargetItem
        onOpenRequested: function(it) { canvas.openItem(it); }
        onCopyPathRequested: function(p) { Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "cp", p]); }
        onCloseRequested: canvas.getInfoOpen = false
    }

    // Desktop Space Quick Look Preview (Reuses Launcher QuickLookPane.qml)
    QuickLookPane {
        visible: canvas.quickLookOpen
        z: 98
        anchors.centerIn: parent
        width: 520
        height: 460
        activeItem: canvas.quickLookItem
        previewData: canvas.quickLookData
        loading: canvas.quickLookLoading
        onOpenRequested: function(it) {
            canvas.quickLookOpen = false;
            if (it && it.path) {
                const full = canvas.displayItems.find(function(x) { return x.path === it.path; });
                if (full) canvas.openItem(full);
            }
        }
        onRevealRequested: function(fp) {
            canvas.quickLookOpen = false;
            Quickshell.execDetached(["dolphin", "--select", fp]);
        }
        onCopyRequested: function(it) {
            if (it && it.path) Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "cp", it.path]);
        }
        onCloseRequested: canvas.quickLookOpen = false
    }
}
