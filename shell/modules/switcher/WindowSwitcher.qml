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
    id: switcher

    property var configStore: null
    property bool open: false
    property var items: []
    property int selectedIndex: 0
    property bool _cancelled: false
    property bool _stepped: false

    readonly property var selectedItem: (switcher.selectedIndex >= 0 && switcher.selectedIndex < switcher.items.length)
                                        ? switcher.items[switcher.selectedIndex]
                                        : null

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!event || event.name !== "submap") return;
            const mapName = String(event.data || "").trim();
            if (mapName === "alttab") {
                switcher._cancelled = false;
                if (!switcher.open) {
                    // First Alt+Tab: instantly switch to previous window
                    switcher.openOrStep(1);
                }
            } else if (mapName === "alttab_cancel") {
                switcher._cancelled = true;
                switcher.cancel(true);
            } else if (mapName === "" || mapName === "reset") {
                if (switcher._cancelled) {
                    switcher._cancelled = false;
                } else if (switcher.open && !switcher._stepped) {
                    // Quick tap Alt+Tab: we opened but never stepped, so focus selected item
                    const rec = switcher.selectedItem;
                    if (rec) {
                        // Ensure focus happens even if previous attempt didn't complete
                        // (in case of race conditions with submap reset)
                        Qt.callLater(function() {
                            switcher.focusRecord(rec);
                        });
                    }
                }
                // Always close the UI on reset
                switcher.open = false;
                switcher._stepped = false;
            }
        }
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

    function rebuildItems() {
        Hyprland.refreshToplevels();
        const activeWsId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        const visibleList = [];

        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl) continue;
            const ipc = tl.lastIpcObject || {};
            if (ipc.mapped === false) continue;

            const wsName = switcher.workspaceNameFor(tl);
            const wsId = switcher.workspaceIdFor(tl);
            const tags = Array.isArray(ipc.tags) ? ipc.tags : [];
            const hasMinTag = tags.indexOf("sidr-minimized") >= 0 || tags.indexOf("sidr-minimized*") >= 0;
            const isMin = (wsName === "special:minimized") || !!ipc.hidden || hasMinTag;
            const onActiveWs = (wsId === activeWsId);
            if (!isMin && (wsName.startsWith("special:") || !onActiveWs)) continue;
            if (isMin && wsName !== "special:minimized" && !onActiveWs) continue;

            const aid = switcher.toplevelAppId(tl);
            const entry = switcher.lookupDesktopEntry(aid);
            const focusId = (typeof ipc.focusHistoryID === "number") ? ipc.focusHistoryID : (tl.activated ? 0 : 999);

            const rec = {
                tl: tl,
                appId: aid,
                entry: entry,
                displayName: (entry && entry.name) ? entry.name : (aid || "Window"),
                title: tl.title || ((entry && entry.name) ? entry.name : (aid || "Window")),
                wsId: isMin && wsName === "special:minimized" ? activeWsId : wsId,
                minimized: isMin,
                focusHistoryID: focusId
            };
            visibleList.push(rec);
        }

        visibleList.sort(function(a, b) {
            if (a.minimized !== b.minimized) return a.minimized ? 1 : -1;
            return a.focusHistoryID - b.focusHistoryID;
        });

        switcher.items = visibleList;
        
        console.log("DEBUG rebuildItems: " + visibleList.length + " items");
        for (let i = 0; i < visibleList.length; i++) {
            console.log("DEBUG rebuildItems: [" + i + "] " + visibleList[i].appId + " (fhID: " + visibleList[i].focusHistoryID + ")");
        }
    }

    function openOrStep(delta) {
        if (!switcher.open) {
            switcher.rebuildItems();
            const len = switcher.items.length;
            if (len === 0) {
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
            const rec = switcher.selectedItem;
            if (rec) {
                // Focus immediately on selection - instant switch
                // The panel will be shown if user keeps Alt pressed
                switcher.focusRecord(rec);
            }
            switcher._stepped = false;
            // Only open the panel if we're in "stepping" mode (Alt held + Tab pressed)
            // For instant switch on quick tap, don't open panel
            return;
        }
        const len = switcher.items.length;
        if (len === 0) {
            switcher.cancel(false);
            return;
        }
        switcher._stepped = true;
        switcher.selectedIndex = ((switcher.selectedIndex + delta) % len + len) % len;
        
        // Open panel when stepping through windows
        switcher.open = true;
        
        // Focus immediately when stepping through windows
        const rec = switcher.selectedItem;
        if (rec) {
            switcher.focusRecord(rec);
        }
    }

    function startReverse() {
        if (!switcher.open) {
            switcher.openOrStep(-1);
            return;
        }
        const len = switcher.items.length;
        if (len > 1 && !switcher._stepped) {
            switcher.selectedIndex = len - 1;
        } else if (len > 0) {
            switcher._stepped = true;
            switcher.selectedIndex = ((switcher.selectedIndex - 1) % len + len) % len;
        }
    }

    function focusRecord(rec) {
        if (!rec || !rec.tl) return;
        const tl = rec.tl;
        let addr = tl.address || "";
        if (addr !== "") {
            if (!addr.startsWith("0x")) {
                addr = "0x" + addr;
            }
            const targetWs = rec.minimized
                             ? (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1)
                             : (rec.wsId || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1));
            // Unset fullscreen/maximized lock on any other window on targetWs so switched window appears on top
            const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
            for (let i = 0; i < tls.length; i++) {
                const other = tls[i];
                if (!other || other === tl || !other.lastIpcObject) continue;
                const otherWs = switcher.workspaceIdFor(other);
                const otherFs = other.lastIpcObject.fullscreen || 0;
                if (otherWs === targetWs && otherFs === 2) {
                    let oAddr = other.address || "";
                    if (oAddr !== "") {
                        if (!oAddr.startsWith("0x")) oAddr = "0x" + oAddr;
                        Hyprland.dispatch("fullscreen 0");
                    }
                }
            }
            if (rec.minimized) {
                Quickshell.execDetached([
                    (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/restore-minimized.sh",
                    "address:" + addr
                ]);
                return;
            }
            // Use simpler dispatch commands that work reliably
            if (Hyprland.usingLua) {
                // Lua version
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + addr + "\" })");
                Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", window = \"address:" + addr + "\" })");
            } else {
                // Standard Hyprland dispatch
                Hyprland.dispatch("focuswindow address:" + addr);
                Hyprland.dispatch("alterzorder top,address:" + addr);
            }
        } else if (tl.wayland) {
            tl.wayland.activate();
        }
    }

    function confirm(fromSubmapEvent) {
        const rec = switcher.selectedItem;
        switcher.open = false;
        switcher._stepped = false;
        if (!fromSubmapEvent) {
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.submap(\"reset\")" : "submap reset");
        }
        if (rec) {
            switcher.focusRecord(rec);
        }
    }

    function cancel(fromSubmapEvent) {
        switcher.open = false;
        switcher._stepped = false;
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

        // Click outside cancels switcher and guarantees submap resets
        MouseArea {
            anchors.fill: parent
            onClicked: switcher.cancel()
        }

        StyledRect {
            id: hudCard
            anchors.centerIn: parent
            variant: "popup"
            radius: 22
            implicitWidth: Math.min(Math.max(320, hudCol.implicitWidth + Tokens.spaceLg * 2), switcher.width - 80)
            implicitHeight: hudCol.implicitHeight + Tokens.spaceLg * 2
            scale: switcher.open ? 1.0 : 0.94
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

                RowLayout {
                    id: iconRow
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 10

                    Repeater {
                        model: switcher.items

                        delegate: Item {
                            id: cardSlot
                            required property var modelData
                            required property int index
                            readonly property bool isSelected: cardSlot.index === switcher.selectedIndex

                            implicitWidth: 84
                            implicitHeight: 92

                            Rectangle {
                                id: tileBg
                                anchors.fill: parent
                                radius: 16
                                color: cardSlot.isSelected
                                       ? "#2cffffff"
                                       : (cardMouse.containsMouse ? Tokens.pillHover : "transparent")
                                border.width: cardSlot.isSelected ? 2 : 1
                                border.color: cardSlot.isSelected ? Tokens.accentMauve : "transparent"
                                opacity: cardSlot.modelData.minimized ? 0.78 : 1.0

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }
                                Behavior on border.color { ColorAnimation { duration: Tokens.animFast } }

                                ColumnLayout {
                                    anchors.centerIn: parent
                                    spacing: 6
                                    width: parent.width - 10

                                    Item {
                                        Layout.alignment: Qt.AlignHCenter
                                        implicitWidth: 46
                                        implicitHeight: 46

                                        IconImage {
                                            id: appIcon
                                            anchors.centerIn: parent
                                            implicitSize: 44
                                            asynchronous: false
                                            source: (cardSlot.modelData.entry && cardSlot.modelData.entry.icon)
                                                    ? Quickshell.iconPath(cardSlot.modelData.entry.icon, "application-x-executable")
                                                    : Quickshell.iconPath(cardSlot.modelData.appId, "application-x-executable")
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: appIcon.status !== Image.Ready
                                            text: "󰣆"
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 28
                                            color: cardSlot.isSelected ? Tokens.accentMauve : Tokens.text
                                        }

                                        Rectangle {
                                            visible: cardSlot.modelData.minimized
                                            width: 14
                                            height: 14
                                            radius: 7
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            color: Tokens.yellow
                                            border.width: 1
                                            border.color: Tokens.base

                                            Text {
                                                anchors.centerIn: parent
                                                text: "−"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 10
                                                font.weight: Font.Bold
                                                color: "#3b2400"
                                            }
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: cardSlot.modelData.displayName
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: cardSlot.isSelected ? Font.Bold : Font.Medium
                                        color: cardSlot.isSelected ? Tokens.text : Tokens.subtext1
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
                                    switcher.confirm();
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
                                  ? "MIN"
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
                        text: "Tab / Shift+Tab"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: Tokens.overlay0
                    }
                }
            }
        }
    }
}
