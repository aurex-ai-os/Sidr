pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../themes"
import "../../components"
import "./cards"

PanelWindow {
    id: widgets

    property var configStore: null
    property var mediaService: null
    property bool hasActiveWindow: false
    property bool snapToGrid: true
    property var layoutMap: ({})
    property bool layoutLoaded: false
    property double _lastSelfWriteMs: 0

    // Widget context menu state
    property bool widgetMenuOpen: false
    property string widgetMenuTargetId: ""
    property real widgetMenuX: 0
    property real widgetMenuY: 0

    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string layoutPath: widgets.homeDir + "/.local/share/sidr/widget-layout.json"
    readonly property string pos: widgets.configStore ? widgets.configStore.desktopClockPosition : "top-left"
    readonly property string timeFmt: widgets.configStore ? widgets.configStore.clockFormat : "HH:mm"
    readonly property bool editMode: widgets.configStore ? widgets.configStore.widgetEditMode : false

    readonly property bool clockEnabled: widgets.configStore ? widgets.configStore.widgetClockEnabled : true
    readonly property bool mediaEnabled: widgets.configStore ? widgets.configStore.widgetMediaEnabled : true
    readonly property bool weatherEnabled: widgets.configStore ? widgets.configStore.widgetWeatherEnabled : true
    readonly property bool scratchpadEnabled: widgets.configStore ? widgets.configStore.widgetScratchpadEnabled : true
    readonly property bool ringsEnabled: widgets.configStore ? widgets.configStore.widgetRingsEnabled : true
    readonly property bool mondClockEnabled: widgets.configStore ? Boolean(widgets.configStore.widgetMondClockEnabled) : false
    readonly property bool mondMediaEnabled: widgets.configStore ? Boolean(widgets.configStore.widgetMondMediaEnabled) : false
    readonly property bool mondWeatherEnabled: widgets.configStore ? Boolean(widgets.configStore.widgetMondWeatherEnabled) : false
    readonly property bool mondTrashEnabled: widgets.configStore ? Boolean(widgets.configStore.widgetMondTrashEnabled) : false
    readonly property bool mondFrameless: (widgets.configStore && widgets.configStore.mondStyleFrameless !== undefined)
                                          ? Boolean(widgets.configStore.mondStyleFrameless)
                                          : true
    readonly property var registeredWidgetIds: [
        "clock", "media", "weather", "scratchpad", "rings",
        "mond_clock", "mond_media", "mond_weather", "mond_trash"
    ]
    readonly property bool anyCardEnabled: widgets.clockEnabled || widgets.mediaEnabled || widgets.weatherEnabled
                                           || widgets.scratchpadEnabled || widgets.ringsEnabled
                                           || widgets.mondClockEnabled || widgets.mondMediaEnabled
                                           || widgets.mondWeatherEnabled || widgets.mondTrashEnabled

    readonly property bool scratchpadFocused: scratchpadLoader.item ? Boolean((scratchpadLoader.item as ScratchpadWidget).editorActiveFocus) : false
    readonly property real targetDimOpacity: (widgets.hasActiveWindow && !widgets.editMode && !widgets.scratchpadFocused) ? 0.80 : 1.0

    visible: (widgets.configStore ? widgets.configStore.showDesktopWidgets : true) && widgets.anyCardEnabled
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // Precise multi-widget mask in normal mode so desktop canvas receives clicks on bare wallpaper
    mask: Region {
        id: rootMask
        Region { id: regClock;       item: clockLoader.active ? clockWrap : null }
        Region { id: regMedia;       item: mediaLoader.active ? mediaWrap : null }
        Region { id: regWeather;     item: weatherLoader.active ? weatherWrap : null }
        Region { id: regScratch;     item: scratchpadLoader.active ? scratchpadWrap : null }
        Region { id: regRings;       item: ringsLoader.active ? ringsWrap : null }
        Region { id: regMondClock;   item: mondClockLoader.active ? mondClockWrap : null }
        Region { id: regMondMedia;   item: mondMediaLoader.active ? mondMediaWrap : null }
        Region { id: regMondWeather; item: mondWeatherLoader.active ? mondWeatherWrap : null }
        Region { id: regMondTrash;   item: mondTrashLoader.active ? mondTrashWrap : null }
        Region { id: regFull;        item: (widgets.editMode || widgets.scratchpadFocused || widgets.widgetMenuOpen) ? dismissBackdrop : null }
        regions: (widgets.editMode || widgets.scratchpadFocused || widgets.widgetMenuOpen)
                 ? [regFull]
                 : [regClock, regMedia, regWeather, regScratch, regRings, regMondClock, regMondMedia, regMondWeather, regMondTrash]
    }

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "ai-native-shell-desktop-widgets"
    WlrLayershell.keyboardFocus: (widgets.editMode || widgets.scratchpadFocused || widgets.widgetMenuOpen)
                                 ? WlrKeyboardFocus.OnDemand
                                 : (widgets.scratchpadEnabled ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

    function defaultAnchorX() {
        const availW = widgets.width > 0 ? widgets.width : 1920;
        if (widgets.pos === "top-right") return Math.max(24, availW - 316 - 32);
        if (widgets.pos === "top-center") return Math.round((availW - 316) / 2);
        return 32;
    }

    function computeDefaultLayout() {
        const ax = widgets.defaultAnchorX();
        const availW = widgets.width > 0 ? widgets.width : 1920;
        const availH = widgets.height > 0 ? widgets.height : 1080;
        return {
            clock:        { x: ax, y: 54,  w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetClockSize : "medium" },
            media:        { x: ax, y: 158, w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetMediaSize : "medium" },
            weather:      { x: ax, y: 312, w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetWeatherSize : "medium" },
            scratchpad:   { x: ax, y: 468, w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetScratchpadSize : "medium" },
            rings:        { x: ax, y: 612, w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetRingsSize : "medium" },
            mond_clock:   { x: Math.max(24, Math.round((availW - 420) / 2)), y: 92, w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetMondClockSize : "medium" },
            mond_media:   { x: Math.max(24, Math.round((availW - 340) / 2)), y: Math.max(260, Math.round(availH * 0.46)), w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetMondMediaSize : "medium" },
            mond_weather: { x: 48, y: Math.max(120, availH - 180), w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetMondWeatherSize : "medium" },
            mond_trash:   { x: Math.max(24, availW - 256 - 48), y: Math.max(120, availH - 180), w: 0, h: 0, size: widgets.configStore ? widgets.configStore.widgetMondTrashSize : "medium" }
        };
    }

    function widgetX(id, fallbackX) {
        const rec = widgets.layoutMap && widgets.layoutMap[id];
        if (rec && typeof rec.x === "number") return rec.x;
        return (typeof fallbackX === "number") ? fallbackX : widgets.defaultAnchorX();
    }

    function widgetY(id, fallbackY) {
        const rec = widgets.layoutMap && widgets.layoutMap[id];
        if (rec && typeof rec.y === "number") return rec.y;
        return fallbackY;
    }

    function widgetW(id) {
        const rec = widgets.layoutMap && widgets.layoutMap[id];
        return (rec && typeof rec.w === "number" && rec.w > 0) ? rec.w : 0;
    }

    function widgetH(id) {
        const rec = widgets.layoutMap && widgets.layoutMap[id];
        return (rec && typeof rec.h === "number" && rec.h > 0) ? rec.h : 0;
    }

    function widgetPreset(id) {
        const rec = widgets.layoutMap && widgets.layoutMap[id];
        if (rec && (rec.size === "compact" || rec.size === "medium" || rec.size === "expanded")) {
            return rec.size;
        }
        if (widgets.configStore) {
            if (id === "clock") return widgets.configStore.widgetClockSize;
            if (id === "media") return widgets.configStore.widgetMediaSize;
            if (id === "weather") return widgets.configStore.widgetWeatherSize;
            if (id === "scratchpad") return widgets.configStore.widgetScratchpadSize;
            if (id === "rings") return widgets.configStore.widgetRingsSize;
            if (id === "mond_clock") return widgets.configStore.widgetMondClockSize;
            if (id === "mond_media") return widgets.configStore.widgetMondMediaSize;
            if (id === "mond_weather") return widgets.configStore.widgetMondWeatherSize;
            if (id === "mond_trash") return widgets.configStore.widgetMondTrashSize;
        }
        return "medium";
    }

    function publishWidgetRects() {
        if (!widgets.configStore) return;
        const list = [];
        const pairs = [
            { en: widgets.clockEnabled, item: clockWrap },
            { en: widgets.mediaEnabled, item: mediaWrap },
            { en: widgets.weatherEnabled, item: weatherWrap },
            { en: widgets.scratchpadEnabled, item: scratchpadWrap },
            { en: widgets.ringsEnabled, item: ringsWrap },
            { en: widgets.mondClockEnabled, item: mondClockWrap },
            { en: widgets.mondMediaEnabled, item: mondMediaWrap },
            { en: widgets.mondWeatherEnabled, item: mondWeatherWrap },
            { en: widgets.mondTrashEnabled, item: mondTrashWrap }
        ];
        if (widgets.configStore.showDesktopWidgets) {
            for (let i = 0; i < pairs.length; i++) {
                if (pairs[i].en && pairs[i].item) {
                    const it = pairs[i].item;
                    list.push({ x: it.x, y: it.y, width: it.width, height: it.height });
                }
            }
        }
        widgets.configStore.desktopWidgetRects = list;
    }

    function applyGeometryCommit(id, nx, ny, nw, nh, preset) {
        const next = Object.assign({}, widgets.layoutMap || {});
        next[id] = { x: Math.round(nx), y: Math.round(ny), w: Math.round(nw), h: Math.round(nh), size: preset };
        widgets.layoutMap = next;
        if (widgets.configStore) {
            widgets.configStore.setWidgetSizePreset(id, preset);
        }
        widgets.saveLayoutDebounced();
        Qt.callLater(widgets.publishWidgetRects);
    }

    function resetToDefaultLayout() {
        widgets.layoutMap = widgets.computeDefaultLayout();
        widgets.saveLayoutNow();
        Qt.callLater(widgets.publishWidgetRects);
    }

    function saveLayoutDebounced() {
        saveLayoutTimer.restart();
    }

    function saveLayoutNow() {
        const payload = JSON.stringify(widgets.layoutMap || widgets.computeDefaultLayout(), null, 2) + "\n";
        widgets._lastSelfWriteMs = Date.now();
        saveLayoutProc.command = [
            "python3", "-c",
            "import os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p), exist_ok=True); tmp=p+'.tmp'; open(tmp,'w',encoding='utf-8').write(sys.argv[2]); os.replace(tmp,p)",
            widgets.layoutPath,
            payload
        ];
        saveLayoutProc.running = false;
        saveLayoutProc.running = true;
    }

    function applyLoadedLayout(rawText) {
        const defs = widgets.computeDefaultLayout();
        if (!rawText || rawText.trim() === "") {
            widgets.layoutMap = defs;
            widgets.layoutLoaded = true;
            Qt.callLater(widgets.publishWidgetRects);
            return;
        }
        try {
            const parsed = JSON.parse(rawText);
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                const merged = {};
                const keys = widgets.registeredWidgetIds;
                for (let i = 0; i < keys.length; i++) {
                    const k = keys[i];
                    const rec = parsed[k];
                    merged[k] = (rec && typeof rec === "object")
                        ? {
                            x: typeof rec.x === "number" ? rec.x : defs[k].x,
                            y: typeof rec.y === "number" ? rec.y : defs[k].y,
                            w: typeof rec.w === "number" ? rec.w : 0,
                            h: typeof rec.h === "number" ? rec.h : 0,
                            size: (rec.size === "compact" || rec.size === "expanded") ? rec.size : defs[k].size
                        }
                        : defs[k];
                }
                widgets.layoutMap = merged;
            } else {
                widgets.layoutMap = defs;
            }
        } catch (e) {
            widgets.layoutMap = defs;
        }
        widgets.layoutLoaded = true;
        Qt.callLater(widgets.publishWidgetRects);
    }

    function openWidgetContextMenu(id, gx, gy) {
        widgets.widgetMenuTargetId = id;
        widgets.widgetMenuX = Math.max(12, Math.min((widgets.width || 1920) - 228, gx));
        widgets.widgetMenuY = Math.max(48, Math.min((widgets.height || 1080) - 340, gy));
        widgets.widgetMenuOpen = true;
    }

    function toggleMondFrameless() {
        if (!widgets.configStore) return;
        widgets.configStore.mondStyleFrameless = !widgets.configStore.mondStyleFrameless;
        widgets.configStore.saveConfig();
    }

    function openWidgetSettings() {
        Quickshell.execDetached([Tokens.repoRoot + "/scripts/open-settings.sh", "background"]);
    }

    function checkActiveWorkspaceWindows() {
        if (!windowCheckProc.running) windowCheckProc.running = true;
    }

    Component.onCompleted: {
        widgets.checkActiveWorkspaceWindows();
        if (!widgets.layoutLoaded) widgets.layoutMap = widgets.computeDefaultLayout();
        Qt.callLater(widgets.publishWidgetRects);
    }

    onWidthChanged: Qt.callLater(widgets.publishWidgetRects)
    onHeightChanged: Qt.callLater(widgets.publishWidgetRects)
    onClockEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onMediaEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onWeatherEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onScratchpadEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onRingsEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onMondClockEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onMondMediaEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onMondWeatherEnabledChanged: Qt.callLater(widgets.publishWidgetRects)
    onMondTrashEnabledChanged: Qt.callLater(widgets.publishWidgetRects)

    Connections {
        target: widgets.configStore
        ignoreUnknownSignals: true

        function onWidgetActionSeqChanged() {
            if (widgets.configStore && widgets.configStore.widgetActionName === "reset") {
                widgets.resetToDefaultLayout();
            }
        }
        function onDesktopClockPositionChanged() {
            if (widgets.layoutLoaded) {
                widgets.resetToDefaultLayout();
            }
        }
        function onWidgetClockSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetMediaSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetWeatherSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetScratchpadSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetRingsSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetMondClockSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetMondMediaSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetMondWeatherSizeChanged() { widgets.publishWidgetRects(); }
        function onWidgetMondTrashSizeChanged() { widgets.publishWidgetRects(); }
        function onShowDesktopWidgetsChanged() { Qt.callLater(widgets.publishWidgetRects); }
    }

    Timer {
        id: saveLayoutTimer
        interval: 180
        repeat: false
        onTriggered: widgets.saveLayoutNow()
    }

    Process {
        id: saveLayoutProc
        command: ["true"]
        running: false
    }

    FileView {
        id: layoutFile
        path: widgets.layoutPath
        preload: true
        watchChanges: true
        printErrors: false
        onLoaded: widgets.applyLoadedLayout(layoutFile.text())
        onLoadFailed: widgets.applyLoadedLayout("")
        onFileChanged: {
            if (Date.now() - widgets._lastSelfWriteMs > 500) layoutFile.reload();
        }
    }

    Process {
        id: windowCheckProc
        command: ["hyprctl", "-j", "clients"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                let active = false;
                try {
                    const wsId = (Hyprland && Hyprland.focusedWorkspace) ? String(Hyprland.focusedWorkspace.id) : "";
                    const clients = JSON.parse(text || "[]");
                    if (Array.isArray(clients) && wsId !== "") {
                        for (let i = 0; i < clients.length; i++) {
                            const c = clients[i];
                            if (!c || !c.mapped || c.hidden) continue;
                            const cWsId = c.workspace ? String(c.workspace.id) : "";
                            const cWsName = (c.workspace && c.workspace.name) ? String(c.workspace.name) : "";
                            if (cWsId === wsId && cWsName.indexOf("special:minimized") !== 0) {
                                active = true;
                                break;
                            }
                        }
                    }
                } catch (e) {
                    active = false;
                }
                widgets.hasActiveWindow = active;
            }
        }
    }

    Timer {
        id: checkDebounce
        interval: 150
        repeat: false
        onTriggered: widgets.checkActiveWorkspaceWindows()
    }

    Connections {
        target: Hyprland
        ignoreUnknownSignals: true
        function onRawEvent(event) {
            const n = event ? String(event.name || "") : "";
            if (n === "movewindow" || n === "movewindowv2" || n === "resizewindow"
                || n === "windowtitle" || n === "windowtitlev2") {
                return;
            }
            if (n === "openwindow" || n === "closewindow"
                || n === "activewindow" || n === "activewindowv2"
                || n === "workspace" || n === "workspacev2"
                || n === "activespecial" || n === "activespecialv2"
                || n === "changefloatingmode" || n === "fullscreen"
                || n === "destroyworkspace" || n === "destroyworkspacev2"
                || n === "focusedmon" || n === "minimized") {
                if ((n === "activewindow" || n === "activewindowv2" || n === "workspace" || n === "workspacev2") && scratchpadLoader.item) {
                    (scratchpadLoader.item as ScratchpadWidget).clearFocus();
                }
                checkDebounce.restart();
            }
        }
    }

    SystemClock {
        id: desktopClock
        precision: SystemClock.Minutes
    }

    // Backdrop active ONLY when Edit Mode, Scratchpad focus, or Widget Menu is active
    MouseArea {
        id: dismissBackdrop
        anchors.fill: parent
        z: 0
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: {
            widgets.widgetMenuOpen = false;
            if (scratchpadLoader.item) (scratchpadLoader.item as ScratchpadWidget).clearFocus();
        }

        Keys.onEscapePressed: {
            widgets.widgetMenuOpen = false;
            if (widgets.configStore) widgets.configStore.widgetEditMode = false;
        }
    }

    // Floating Top Liquid Glass Edit Mode Banner
    StyledRect {
        id: editBanner
        visible: widgets.editMode
        variant: "popup"
        radius: 18
        z: 50
        y: 52
        anchors.horizontalCenter: parent.horizontalCenter
        width: bannerRow.implicitWidth + 24
        height: 40

        RowLayout {
            id: bannerRow
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            MonoIcon {
                name: "sliders"
                size: 15
                color: Tokens.accentMauve
            }

            Text {
                text: "Widget Edit Mode · Drag to move, corner to resize"
                font.family: Tokens.fontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: Tokens.text
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: snapTxt.implicitWidth + 14
                radius: 8
                color: widgets.snapToGrid ? Qt.rgba(0.231, 0.510, 0.965, 0.24) : Tokens.hover
                border.width: 1
                border.color: widgets.snapToGrid ? Tokens.accentBlue : Tokens.rimHighlight

                Text {
                    id: snapTxt
                    anchors.centerIn: parent
                    text: widgets.snapToGrid ? "Grid Snap: On" : "Grid Snap: Off"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: widgets.snapToGrid ? Tokens.accentBlue : Tokens.subtext1
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: widgets.snapToGrid = !widgets.snapToGrid
                }
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: rstTxt.implicitWidth + 14
                radius: 8
                color: Tokens.hover
                border.width: 1
                border.color: Tokens.rimHighlight

                Text {
                    id: rstTxt
                    anchors.centerIn: parent
                    text: "Reset Layout"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.subtext1
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: widgets.resetToDefaultLayout()
                }
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: doneTxt.implicitWidth + 18
                radius: 8
                color: Tokens.accentMauve

                Text {
                    id: doneTxt
                    anchors.centerIn: parent
                    text: "Done"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Tokens.accentText
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (widgets.configStore) widgets.configStore.widgetEditMode = false;
                    }
                }
            }
        }
    }

    Item {
        id: widgetCanvas
        anchors.fill: parent
        z: 10
        opacity: widgets.targetDimOpacity

        Behavior on opacity {
            enabled: !Tokens.reducedMotion
            NumberAnimation {
                duration: Tokens.animNormal
                easing.type: Easing.OutCubic
            }
        }

        // 1. Editorial Clock Widget
        DesktopWidgetWrapper {
            id: clockWrap
            widgetId: "clock"
            title: "Clock"
            visible: clockLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("clock", widgets.defaultAnchorX())
            y: widgets.widgetY("clock", 54)
            sizePreset: widgets.widgetPreset("clock")
            customWidth: widgets.widgetW("clock")
            customHeight: widgets.widgetH("clock")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: clockLoader
                active: widgets.clockEnabled
                width: clockWrap.width
                sourceComponent: Item {
                    id: clockBox
                    width: clockWrap.width
                    implicitHeight: clockCol.implicitHeight
                    readonly property real fontScale: clockWrap.sizePreset === "compact" ? 0.82 : (clockWrap.sizePreset === "expanded" ? 1.18 : 1.0)

                    ColumnLayout {
                        id: clockCol
                        width: parent.width
                        spacing: 0
                        visible: Tokens.reducedMotion

                        Text {
                            Layout.alignment: widgets.pos === "top-right" ? Qt.AlignRight : (widgets.pos === "top-left" ? Qt.AlignLeft : Qt.AlignHCenter)
                            text: Qt.formatDateTime(desktopClock.date, widgets.timeFmt)
                            color: Tokens.text
                            opacity: 0.90
                            font.family: Tokens.fontSans
                            font.pixelSize: Math.round(58 * clockBox.fontScale)
                            font.weight: Font.Bold
                            font.letterSpacing: -1.5
                            font.features: ({ "tnum": 1 })
                        }

                        Text {
                            Layout.alignment: widgets.pos === "top-right" ? Qt.AlignRight : (widgets.pos === "top-left" ? Qt.AlignLeft : Qt.AlignHCenter)
                            text: Qt.formatDateTime(desktopClock.date, "dddd, d MMMM")
                            color: Tokens.subtext1
                            opacity: 0.85
                            font.family: Tokens.fontSans
                            font.pixelSize: Math.round(15 * clockBox.fontScale)
                            font.weight: Font.Medium
                        }
                    }

                    MultiEffect {
                        anchors.fill: clockCol
                        source: clockCol
                        visible: !Tokens.reducedMotion
                        shadowEnabled: true
                        shadowColor: "#b0000000"
                        shadowBlur: 0.45
                        shadowOpacity: 0.55
                        shadowVerticalOffset: 2
                    }
                }
            }
        }

        // 2. Brush Media Widget
        DesktopWidgetWrapper {
            id: mediaWrap
            widgetId: "media"
            title: "Media"
            visible: mediaLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("media", widgets.defaultAnchorX())
            y: widgets.widgetY("media", 158)
            sizePreset: widgets.widgetPreset("media")
            customWidth: widgets.widgetW("media")
            customHeight: widgets.widgetH("media")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: mediaLoader
                active: widgets.mediaEnabled
                width: mediaWrap.width
                sourceComponent: BrushMediaWidget {
                    width: mediaWrap.width
                    desktopCovered: widgets.hasActiveWindow
                    mediaService: widgets.mediaService
                }
            }
        }

        // 3. Weather Widget
        DesktopWidgetWrapper {
            id: weatherWrap
            widgetId: "weather"
            title: "Weather"
            visible: weatherLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("weather", widgets.defaultAnchorX())
            y: widgets.widgetY("weather", 312)
            sizePreset: widgets.widgetPreset("weather")
            customWidth: widgets.widgetW("weather")
            customHeight: widgets.widgetH("weather")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: weatherLoader
                active: widgets.weatherEnabled
                width: weatherWrap.width
                sourceComponent: WeatherWidget {
                    width: weatherWrap.width
                    configStore: widgets.configStore
                }
            }
        }

        // 4. Scratchpad Widget
        DesktopWidgetWrapper {
            id: scratchpadWrap
            widgetId: "scratchpad"
            title: "Scratchpad"
            visible: scratchpadLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("scratchpad", widgets.defaultAnchorX())
            y: widgets.widgetY("scratchpad", 468)
            sizePreset: widgets.widgetPreset("scratchpad")
            customWidth: widgets.widgetW("scratchpad")
            customHeight: widgets.widgetH("scratchpad")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: scratchpadLoader
                active: widgets.scratchpadEnabled
                width: scratchpadWrap.width
                height: scratchpadWrap.customHeight > 0 ? scratchpadWrap.customHeight : 132
                sourceComponent: ScratchpadWidget {
                    width: scratchpadWrap.width
                    height: scratchpadWrap.customHeight > 0 ? scratchpadWrap.customHeight : 132
                }
            }
        }

        // 5. System Monitor Rings Widget
        DesktopWidgetWrapper {
            id: ringsWrap
            widgetId: "rings"
            title: "System Monitor"
            visible: ringsLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("rings", widgets.defaultAnchorX())
            y: widgets.widgetY("rings", 612)
            sizePreset: widgets.widgetPreset("rings")
            customWidth: widgets.widgetW("rings")
            customHeight: widgets.widgetH("rings")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: ringsLoader
                active: widgets.ringsEnabled
                width: ringsWrap.width
                sourceComponent: RingsWidget {
                    width: ringsWrap.width
                    desktopCovered: widgets.hasActiveWindow
                }
            }
        }

        // 6. Mond Day & Clock Widget
        DesktopWidgetWrapper {
            id: mondClockWrap
            widgetId: "mond_clock"
            title: "Mond Clock"
            visible: mondClockLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            frameless: widgets.mondFrameless
            showFramelessToggle: true
            compactWidth: 320
            mediumWidth: 420
            expandedWidth: 520
            defaultHeight: 112
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("mond_clock", Math.max(24, Math.round(((widgets.width > 0 ? widgets.width : 1920) - 420) / 2)))
            y: widgets.widgetY("mond_clock", 92)
            sizePreset: widgets.widgetPreset("mond_clock")
            customWidth: widgets.widgetW("mond_clock")
            customHeight: widgets.widgetH("mond_clock")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onToggleFramelessRequested: widgets.toggleMondFrameless()
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: mondClockLoader
                active: widgets.mondClockEnabled
                width: mondClockWrap.width
                sourceComponent: MondClockWidget {
                    width: mondClockWrap.width
                    configStore: widgets.configStore
                    sizePreset: mondClockWrap.sizePreset
                }
            }
        }

        // 7. Mond Media Player Widget
        DesktopWidgetWrapper {
            id: mondMediaWrap
            widgetId: "mond_media"
            title: "Mond Media"
            visible: mondMediaLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            frameless: widgets.mondFrameless
            showFramelessToggle: true
            compactWidth: 280
            mediumWidth: 340
            expandedWidth: 420
            defaultHeight: 116
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("mond_media", Math.max(24, Math.round(((widgets.width > 0 ? widgets.width : 1920) - 340) / 2)))
            y: widgets.widgetY("mond_media", Math.max(260, Math.round((widgets.height > 0 ? widgets.height : 1080) * 0.46)))
            sizePreset: widgets.widgetPreset("mond_media")
            customWidth: widgets.widgetW("mond_media")
            customHeight: widgets.widgetH("mond_media")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onToggleFramelessRequested: widgets.toggleMondFrameless()
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: mondMediaLoader
                active: widgets.mondMediaEnabled
                width: mondMediaWrap.width
                sourceComponent: MondMediaWidget {
                    width: mondMediaWrap.width
                    configStore: widgets.configStore
                    mediaService: widgets.mediaService
                    sizePreset: mondMediaWrap.sizePreset
                }
            }
        }

        // 8. Mond Weather Widget
        DesktopWidgetWrapper {
            id: mondWeatherWrap
            widgetId: "mond_weather"
            title: "Mond Weather"
            visible: mondWeatherLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            frameless: widgets.mondFrameless
            showFramelessToggle: true
            compactWidth: 220
            mediumWidth: 268
            expandedWidth: 340
            defaultHeight: 72
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("mond_weather", 48)
            y: widgets.widgetY("mond_weather", Math.max(120, (widgets.height > 0 ? widgets.height : 1080) - 180))
            sizePreset: widgets.widgetPreset("mond_weather")
            customWidth: widgets.widgetW("mond_weather")
            customHeight: widgets.widgetH("mond_weather")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onToggleFramelessRequested: widgets.toggleMondFrameless()
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: mondWeatherLoader
                active: widgets.mondWeatherEnabled
                width: mondWeatherWrap.width
                sourceComponent: MondWeatherWidget {
                    width: mondWeatherWrap.width
                    configStore: widgets.configStore
                    sizePreset: mondWeatherWrap.sizePreset
                }
            }
        }

        // 9. Mond Recycle Bin Widget
        DesktopWidgetWrapper {
            id: mondTrashWrap
            widgetId: "mond_trash"
            title: "Mond Trash"
            visible: mondTrashLoader.active
            editMode: widgets.editMode
            snapToGrid: widgets.snapToGrid
            frameless: widgets.mondFrameless
            showFramelessToggle: true
            compactWidth: 210
            mediumWidth: 256
            expandedWidth: 320
            defaultHeight: 74
            boundsWidth: widgets.width > 0 ? widgets.width : 1920
            boundsHeight: widgets.height > 0 ? widgets.height : 1080
            x: widgets.widgetX("mond_trash", Math.max(24, (widgets.width > 0 ? widgets.width : 1920) - 256 - 48))
            y: widgets.widgetY("mond_trash", Math.max(120, (widgets.height > 0 ? widgets.height : 1080) - 180))
            sizePreset: widgets.widgetPreset("mond_trash")
            customWidth: widgets.widgetW("mond_trash")
            customHeight: widgets.widgetH("mond_trash")
            onGeometryCommitted: function(id, nx, ny, nw, nh, p) { widgets.applyGeometryCommit(id, nx, ny, nw, nh, p); }
            onDisableRequested: function(id) { if (widgets.configStore) widgets.configStore.setWidgetEnabled(id, false); }
            onToggleFramelessRequested: widgets.toggleMondFrameless()
            onContextMenuRequested: function(id, gx, gy) { widgets.openWidgetContextMenu(id, gx, gy); }

            Loader {
                id: mondTrashLoader
                active: widgets.mondTrashEnabled
                width: mondTrashWrap.width
                sourceComponent: MondTrashWidget {
                    width: mondTrashWrap.width
                    configStore: widgets.configStore
                    sizePreset: mondTrashWrap.sizePreset
                }
            }
        }
    }

    // Per-Widget Liquid Glass Right-Click Menu
    StyledRect {
        id: widgetCtxMenu
        visible: widgets.widgetMenuOpen
        variant: "popup"
        radius: 14
        z: 60
        x: widgets.widgetMenuX
        y: widgets.widgetMenuY
        width: 220
        height: ctxCol.implicitHeight + 12

        ColumnLayout {
            id: ctxCol
            anchors.fill: parent
            anchors.margins: 6
            spacing: 2

            Repeater {
                model: {
                    const wid = widgets.widgetMenuTargetId;
                    const isMond = wid.indexOf("mond_") === 0;
                    const items = [
                        { id: "edit", label: widgets.editMode ? "Exit Edit Widgets" : "Edit Widgets (Super+Shift+E)" }
                    ];
                    if (isMond) {
                        items.push({ id: "toggle_frameless", label: widgets.mondFrameless ? "Style: Glass Card" : "Style: Frameless" });
                    }
                    if (wid === "mond_trash") {
                        items.push({ id: "open_trash", label: "Open Trash" });
                        items.push({ id: "empty_trash", label: "Empty Trash" });
                    }
                    items.push(
                        { id: "compact",  label: "Size: Compact" },
                        { id: "medium",   label: "Size: Medium" },
                        { id: "expanded", label: "Size: Expanded" },
                        { id: "settings", label: "Desktop Widget Settings…" },
                        { id: "disable",  label: "Hide This Widget" },
                        { id: "reset",    label: "Reset All Widget Positions" }
                    );
                    return items;
                }

                delegate: Rectangle {
                    id: wMenuRow
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: 8
                    color: wMenuMouse.containsMouse ? Tokens.hover : "transparent"

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        text: wMenuRow.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: (wMenuRow.modelData.id === "disable" || wMenuRow.modelData.id === "empty_trash") ? Tokens.red : Tokens.text
                    }

                    MouseArea {
                        id: wMenuMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const act = wMenuRow.modelData.id;
                            const wid = widgets.widgetMenuTargetId;
                            widgets.widgetMenuOpen = false;
                            if (act === "edit") {
                                if (widgets.configStore) widgets.configStore.widgetEditMode = !widgets.configStore.widgetEditMode;
                            } else if (act === "toggle_frameless") {
                                widgets.toggleMondFrameless();
                            } else if (act === "open_trash") {
                                if (mondTrashLoader.item) (mondTrashLoader.item as MondTrashWidget).openTrash();
                            } else if (act === "empty_trash") {
                                if (mondTrashLoader.item) (mondTrashLoader.item as MondTrashWidget).emptyTrash();
                            } else if (act === "compact" || act === "medium" || act === "expanded") {
                                const defs = widgets.computeDefaultLayout();
                                const rec = widgets.layoutMap[wid] || defs[wid] || { x: widgets.defaultAnchorX(), y: 54 };
                                widgets.applyGeometryCommit(wid, rec.x, rec.y, 0, 0, act);
                            } else if (act === "settings") {
                                widgets.openWidgetSettings();
                            } else if (act === "disable") {
                                if (widgets.configStore) widgets.configStore.setWidgetEnabled(wid, false);
                            } else if (act === "reset") {
                                widgets.resetToDefaultLayout();
                            }
                        }
                    }
                }
            }
        }
    }
}
