pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "../../themes"
import "../../components"

PanelWindow {
    id: launcher

    property bool open: false
    property int selectedIndex: 0
    property string query: ""
    property var clipboardItems: []
    property var keybindItems: []

    readonly property string activeMode: {
        const q = launcher.query.replace(/^\s+/, "");
        const ql = q.toLowerCase();
        if (ql.startsWith("@") || ql.startsWith("ai:") || ql.startsWith("/ai")) return "ai";
        if (q.startsWith(">")) return "shell";
        if (q.startsWith(":")) return "clipboard";
        if (q.startsWith("<")) return "keybinds";
        return "apps";
    }

    readonly property string modeQuery: {
        const q = launcher.query.replace(/^\s+/, "");
        if (launcher.activeMode === "shell" || launcher.activeMode === "clipboard" || launcher.activeMode === "keybinds") {
            return q.slice(1).trim().toLowerCase();
        }
        return q.trim().toLowerCase();
    }

    function isSidrApp(entry) {
        if (!entry) return false;
        const id = (entry.id || "").toLowerCase();
        const name = (entry.name || "").toLowerCase();
        return id === "sidr-settings" || id === "sidr-settings.desktop" || name === "sidr settings";
    }

    function appMatchScore(entry, q) {
        const name = (entry.name || "").toLowerCase();
        if (q.length >= 2 && launcher.isSidrApp(entry)) return -1;
        if (name === q) return 0;
        if (name.startsWith(q)) return 1;
        const words = name.split(/[\s\-_]+/);
        for (let i = 0; i < words.length; i++) {
            if (words[i].startsWith(q)) return 2;
        }
        if (name.includes(q)) return 3;
        return 4;
    }

    readonly property var filteredApps: {
        if (launcher.activeMode !== "apps") return [];
        const raw = DesktopEntries.applications ? DesktopEntries.applications.values : [];
        const q = launcher.modeQuery;
        const matches = [];

        for (let i = 0; i < raw.length; i++) {
            const entry = raw[i];
            if (!entry || entry.noDisplay) continue;

            const id = (entry.id || "").toLowerCase();
            const name = (entry.name || "").toLowerCase();
            const generic = (entry.genericName || "").toLowerCase();
            const comment = (entry.comment || "").toLowerCase();
            const keywords = Array.isArray(entry.keywords) ? entry.keywords.join(" ").toLowerCase() : "";

            if (q === "" || name.includes(q) || generic.includes(q) || comment.includes(q) || keywords.includes(q) || id.includes(q)) {
                matches.push(entry);
            }
        }

        matches.sort(function(a, b) {
            if (q !== "") {
                const sa = launcher.appMatchScore(a, q);
                const sb = launcher.appMatchScore(b, q);
                if (sa !== sb) return sa - sb;
            }
            const an = (a.name || "").toLowerCase();
            const bn = (b.name || "").toLowerCase();
            return an.localeCompare(bn);
        });

        return matches;
    }

    readonly property var filteredClipboard: {
        if (launcher.activeMode !== "clipboard") return [];
        const q = launcher.modeQuery;
        if (q === "") return launcher.clipboardItems;
        return launcher.clipboardItems.filter(function(item) {
            const hay = (item.searchText !== undefined ? item.searchText : item.preview || "").toLowerCase();
            return hay.includes(q);
        });
    }

    readonly property var filteredKeybinds: {
        if (launcher.activeMode !== "keybinds") return [];
        const q = launcher.modeQuery;
        if (q === "") return launcher.keybindItems;
        return launcher.keybindItems.filter(function(item) {
            return item.keys.toLowerCase().includes(q) || item.desc.toLowerCase().includes(q);
        });
    }

    readonly property int currentListCount: {
        if (launcher.activeMode === "apps") return launcher.filteredApps.length;
        if (launcher.activeMode === "clipboard") return launcher.filteredClipboard.length;
        if (launcher.activeMode === "keybinds") return launcher.filteredKeybinds.length;
        return 0;
    }

    function parseKeybindsLua(rawText) {
        if (!rawText) return [];
        const lines = rawText.split("\n");
        const parsed = [];
        let mainMod = "SUPER";

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i].trim();
            const modMatch = line.match(/^local\s+mainMod\s*=\s*"([^"]+)"/);
            if (modMatch) {
                mainMod = modMatch[1];
                continue;
            }
            if (!line.startsWith("hl.bind(")) continue;

            // Extract key expression before first comma and optional desc = "..."
            const descMatch = line.match(/desc\s*=\s*"([^"]+)"/);
            const keyPartMatch = line.match(/^hl\.bind\(([^,]+),/);
            if (!keyPartMatch) continue;

            let keys = keyPartMatch[1].trim();
            keys = keys.replace(/mainMod\s*\.\.\s*"/g, mainMod).replace(/"/g, "");
            keys = keys.replace(/\bcomma\b/g, ",").replace(/\bslash\b/g, "/").replace(/\bbackslash\b/g, "\\").replace(/SUPER \+ Super_L/g, "SUPER (tap)");
            const desc = descMatch ? descMatch[1] : "Hyprland action";
            parsed.push({ keys: keys, desc: desc });
        }
        return parsed;
    }

    function setPrefixMode(prefix) {
        launcher.query = prefix;
        searchField.text = prefix;
        launcher.selectedIndex = 0;
        if (prefix === ":" && !clipListProc.running) {
            clipListProc.running = true;
        } else if (prefix === "<") {
            keybindsFile.reload();
        }
        Qt.callLater(function() {
            searchField.forceActiveFocus();
            searchField.cursorPosition = searchField.text.length;
        });
    }

    function showWithQuery(initialQuery) {
        const textVal = initialQuery || "";
        launcher.query = textVal;
        searchField.text = textVal;
        launcher.selectedIndex = 0;
        launcher.open = true;
        if (textVal.startsWith(":")) {
            clipListProc.running = true;
        } else if (textVal.startsWith("<")) {
            keybindsFile.reload();
        }
        Qt.callLater(function() {
            searchField.forceActiveFocus();
            searchField.cursorPosition = searchField.text.length;
        });
    }

    function show() {
        launcher.showWithQuery("");
    }

    function hide() {
        launcher.open = false;
    }

    function toggle() {
        if (launcher.open) launcher.hide(); else launcher.show();
    }

    function activateSelected() {
        if (launcher.activeMode === "ai") {
            console.log("[ai-native-shell] AI Command Center is planned for Phase 5.");
            return;
        }
        if (launcher.activeMode === "shell") {
            const cmd = launcher.query.replace(/^\s+/, "").slice(1).trim();
            if (cmd !== "") {
                Quickshell.execDetached(["sh", "-c", cmd]);
                launcher.hide();
            }
            return;
        }
        if (launcher.activeMode === "clipboard") {
            const list = launcher.filteredClipboard;
            if (list.length === 0) return;
            const idx = Math.max(0, Math.min(launcher.selectedIndex, list.length - 1));
            const entry = list[idx];
            if (entry.kind === "video" && entry.videoPath) {
                Quickshell.execDetached([
                    "sh", "-c",
                    "wl-copy --type \"$2\" < \"$1\"",
                    "cliphist-video-copy",
                    entry.videoPath,
                    entry.mimeType || "video/mp4"
                ]);
            } else {
                Quickshell.execDetached([
                    "sh", "-c",
                    "printf '%s\\n' \"$1\" | cliphist decode | wl-copy",
                    "cliphist-copy",
                    entry.raw
                ]);
            }
            launcher.hide();
            return;
        }
        if (launcher.activeMode === "keybinds") {
            return;
        }

        const apps = launcher.filteredApps;
        if (apps.length === 0) return;
        const idx = Math.max(0, Math.min(launcher.selectedIndex, apps.length - 1));
        const entry = apps[idx];
        if (entry) {
            entry.execute();
            launcher.hide();
        }
    }

    onActiveModeChanged: {
        if (launcher.activeMode === "clipboard" && !clipListProc.running) {
            clipListProc.running = true;
        } else if (launcher.activeMode === "keybinds" && launcher.keybindItems.length === 0) {
            keybindsFile.reload();
        }
    }

    Process {
        id: clipListProc
        command: ["python3", (Quickshell.env("HOME") || "") + "/.config/hypr/scripts/clip-media-index.py"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                let parsed = [];
                try {
                    const raw = (text || "").trim();
                    parsed = raw !== "" ? JSON.parse(raw) : [];
                } catch (e) {
                    parsed = [];
                }
                launcher.clipboardItems = Array.isArray(parsed) ? parsed : [];
            }
        }
    }

    FileView {
        id: keybindsFile
        path: (Quickshell.env("HOME") || "") + "/.config/hypr/lua/keybinds.lua"
        preload: true
        printErrors: false
        onLoaded: launcher.keybindItems = launcher.parseKeybindsLua(keybindsFile.text())
    }

    visible: launcher.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-launcher"
    WlrLayershell.keyboardFocus: launcher.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Rectangle {
        anchors.fill: parent
        color: "#7311111b"
        opacity: launcher.open ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: Tokens.animFast }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: launcher.hide()
        }

        StyledRect {
            id: card
            width: Math.min(640, parent.width - Tokens.spaceXl * 2)
            height: 490
            anchors.centerIn: parent
            variant: "popup"
            scale: launcher.open ? 1.0 : 0.97

            Behavior on scale {
                NumberAnimation { duration: Tokens.animFast }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceSm

                // Prefix Mode Switcher Pills
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceXs

                    Repeater {
                        model: [
                            { mode: "apps",      prefix: "",    label: "Apps" },
                            { mode: "shell",     prefix: "> ",  label: "> Shell" },
                            { mode: "clipboard", prefix: ":",   label: ": Clip" },
                            { mode: "keybinds",  prefix: "<",   label: "< Binds" },
                            { mode: "ai",        prefix: "ai: ", label: "@ AI" }
                        ]

                        delegate: StyledRect {
                            id: modePill
                            required property var modelData
                            readonly property bool selected: launcher.activeMode === modePill.modelData.mode
                            implicitHeight: 26
                            implicitWidth: modeLabel.implicitWidth + Tokens.spaceMd
                            variant: modePill.selected ? "focus" : "internal"
                            active: modePill.selected
                            hovered: modeMouse.containsMouse

                            Text {
                                id: modeLabel
                                anchors.centerIn: parent
                                text: modePill.modelData.label
                                font.family: Tokens.fontMono
                                font.pixelSize: 11
                                font.weight: modePill.selected ? Font.Bold : Font.Medium
                                color: modePill.selected ? Tokens.accentText : Tokens.subtext1
                            }

                            MouseArea {
                                id: modeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: launcher.setPrefixMode(modePill.modelData.prefix)
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // Search bar
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 44
                    variant: "internal"
                    border.color: searchField.activeFocus ? Tokens.accentMauve : Tokens.surface1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceMd
                        anchors.rightMargin: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        Text {
                            text: {
                                if (launcher.activeMode === "ai") return "󰚩";
                                if (launcher.activeMode === "shell") return "󰆍";
                                if (launcher.activeMode === "clipboard") return "󰅌";
                                if (launcher.activeMode === "keybinds") return "󰌌";
                                return "󰍉";
                            }
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeLg
                            color: Tokens.accentMauve
                        }

                        TextField {
                            id: searchField
                            Layout.fillWidth: true
                            color: Tokens.text
                            placeholderText: "Apps, > shell, : clipboard, < keybinds, @ or ai: AI..."
                            placeholderTextColor: Tokens.overlay0
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            selectedTextColor: Tokens.crust
                            selectionColor: Tokens.accentMauve
                            background: Item {}

                            onTextChanged: {
                                launcher.query = text;
                                launcher.selectedIndex = 0;
                            }

                            Keys.onUpPressed: function(event) {
                                event.accepted = true;
                                const count = launcher.currentListCount;
                                if (count > 0) {
                                    launcher.selectedIndex = (launcher.selectedIndex - 1 + count) % count;
                                    if (launcher.activeMode === "apps") appList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                    if (launcher.activeMode === "clipboard") clipList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                    if (launcher.activeMode === "keybinds") bindList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                }
                            }

                            Keys.onDownPressed: function(event) {
                                event.accepted = true;
                                const count = launcher.currentListCount;
                                if (count > 0) {
                                    launcher.selectedIndex = (launcher.selectedIndex + 1) % count;
                                    if (launcher.activeMode === "apps") appList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                    if (launcher.activeMode === "clipboard") clipList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                    if (launcher.activeMode === "keybinds") bindList.positionViewAtIndex(launcher.selectedIndex, ListView.Contain);
                                }
                            }

                            Keys.onReturnPressed: function(event) {
                                event.accepted = true;
                                launcher.activateSelected();
                            }

                            Keys.onEnterPressed: function(event) {
                                event.accepted = true;
                                launcher.activateSelected();
                            }

                            Keys.onEscapePressed: function(event) {
                                event.accepted = true;
                                launcher.hide();
                            }
                        }

                        Text {
                            text: {
                                if (launcher.activeMode === "ai") return "Phase 5";
                                if (launcher.activeMode === "shell") return "Exec";
                                return launcher.currentListCount + " items";
                            }
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.subtext0
                        }
                    }
                }

                // AI Mode Preview
                StyledRect {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: launcher.activeMode === "ai"
                    variant: "internal"
                    border.color: Tokens.accentMauve

                    ColumnLayout {
                        anchors.centerIn: parent
                        width: parent.width - Tokens.spaceXl * 2
                        spacing: Tokens.spaceSm

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "󰚩  AI Command Center (coming in Phase 5)"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeLg
                            font.weight: Font.Bold
                            color: Tokens.accentMauve
                        }

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: "Commands prefixed with '@' or 'ai:' will route through the local-first 4-tier permission policy engine once Phase 5 is enabled."
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.subtext1
                        }
                    }
                }

                // Shell Command Mode Preview
                StyledRect {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: launcher.activeMode === "shell"
                    variant: "internal"

                    ColumnLayout {
                        anchors.centerIn: parent
                        width: parent.width - Tokens.spaceXl * 2
                        spacing: Tokens.spaceSm

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "󰆍  Execute Shell Command"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeLg
                            font.weight: Font.Bold
                            color: Tokens.accentBlue
                        }

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideMiddle
                            text: {
                                const cmd = launcher.query.replace(/^\s+/, "").slice(1).trim();
                                return cmd !== "" ? ("$ " + cmd) : "Type a command after '>' and press Enter";
                            }
                            font.family: Tokens.fontMono
                            font.pixelSize: Tokens.fontSizeMd
                            color: Tokens.text
                        }
                    }
                }

                // Applications List
                ListView {
                    id: appList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: launcher.activeMode === "apps"
                    clip: true
                    spacing: Tokens.spaceXs
                    model: launcher.filteredApps
                    currentIndex: launcher.selectedIndex

                    delegate: Rectangle {
                        id: rowItem
                        required property var modelData
                        required property int index
                        readonly property bool isSelected: rowItem.index === launcher.selectedIndex

                        width: appList.width
                        height: 46
                        radius: Tokens.radiusMd
                        color: rowItem.isSelected ? Tokens.surface0 : (rowMouse.containsMouse ? "#66313244" : "transparent")
                        border.width: rowItem.isSelected ? 1 : 0
                        border.color: Tokens.accentMauve

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceMd

                            Rectangle {
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: 24
                                radius: 2
                                visible: rowItem.isSelected
                                color: Tokens.accentMauve
                            }

                            Item {
                                implicitWidth: 28
                                implicitHeight: 28

                                IconImage {
                                    id: appIcon
                                    anchors.fill: parent
                                    implicitSize: 28
                                    asynchronous: false
                                    source: (rowItem.modelData && rowItem.modelData.icon)
                                            ? Quickshell.iconPath(rowItem.modelData.icon, "application-x-executable")
                                            : Quickshell.iconPath("application-x-executable", true)
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: appIcon.status !== Image.Ready
                                    text: "󰣆"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 20
                                    color: Tokens.subtext0
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: rowItem.modelData ? (rowItem.modelData.name || "") : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeMd
                                    font.weight: rowItem.isSelected ? Font.Bold : Font.Medium
                                    color: rowItem.isSelected ? Tokens.accentMauve : Tokens.text
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    visible: text !== ""
                                    text: rowItem.modelData ? (rowItem.modelData.genericName || rowItem.modelData.comment || "") : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: launcher.selectedIndex = rowItem.index
                            onClicked: {
                                launcher.selectedIndex = rowItem.index;
                                launcher.activateSelected();
                            }
                        }
                    }
                }

                // Clipboard History List
                ListView {
                    id: clipList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: launcher.activeMode === "clipboard"
                    clip: true
                    spacing: Tokens.spaceXs
                    model: launcher.filteredClipboard
                    currentIndex: launcher.selectedIndex

                    delegate: Rectangle {
                        id: clipRow
                        required property var modelData
                        required property int index
                        readonly property bool isSelected: clipRow.index === launcher.selectedIndex
                        readonly property string itemKind: clipRow.modelData.kind || "text"
                        readonly property bool isVideo: itemKind === "video" || itemKind === "file-video"
                        readonly property bool isMedia: itemKind === "image" || itemKind === "file-image" || isVideo

                        width: clipList.width
                        height: clipRow.isMedia ? 76 : 40
                        radius: Tokens.radiusMd
                        color: clipRow.isSelected ? Tokens.surface0 : (clipMouse.containsMouse ? "#66313244" : "transparent")
                        border.width: clipRow.isSelected ? 1 : 0
                        border.color: Tokens.accentMauve

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: clipRow.isMedia ? Tokens.spaceSm : Tokens.spaceMd
                            anchors.rightMargin: Tokens.spaceMd
                            spacing: Tokens.spaceSm

                            // Visual Thumbnail Card for Images & Videos
                            ClippingRectangle {
                                visible: clipRow.isMedia
                                Layout.preferredWidth: 96
                                Layout.preferredHeight: 58
                                Layout.alignment: Qt.AlignVCenter
                                radius: Tokens.radiusSm
                                color: "#141620"
                                border.width: 1
                                border.color: clipRow.isSelected ? Tokens.accentMauve : Tokens.rimHighlight

                                Image {
                                    id: clipThumb
                                    anchors.fill: parent
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                    sourceSize.width: 240
                                    sourceSize.height: 160
                                    visible: clipRow.isMedia && (clipRow.modelData.thumbPath || "") !== ""
                                    source: (clipRow.isMedia && clipRow.modelData.thumbPath)
                                            ? ("file://" + clipRow.modelData.thumbPath)
                                            : ""
                                }

                                MonoIcon {
                                    anchors.centerIn: parent
                                    visible: !clipThumb.visible || clipThumb.status !== Image.Ready
                                    name: clipRow.isVideo ? "video" : "image"
                                    size: 20
                                    color: Tokens.subtext0
                                }

                                // Centered play overlay on video entries
                                Rectangle {
                                    visible: clipRow.isVideo
                                    anchors.centerIn: parent
                                    width: 26
                                    height: 26
                                    radius: 13
                                    color: "#cc11121b"
                                    border.width: 1
                                    border.color: "#88ffffff"

                                    MonoIcon {
                                        anchors.centerIn: parent
                                        name: "play"
                                        size: 11
                                        color: Tokens.text
                                    }
                                }

                                // Subtle media type tag in bottom-right of thumbnail
                                Rectangle {
                                    visible: clipRow.isMedia
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.margins: 4
                                    height: 14
                                    width: typeTagTxt.implicitWidth + 8
                                    radius: 4
                                    color: "#cc11121b"

                                    Text {
                                        id: typeTagTxt
                                        anchors.centerIn: parent
                                        text: clipRow.isVideo ? "VIDEO" : "IMG"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 8
                                        font.weight: Font.Bold
                                        color: clipRow.isVideo ? Tokens.accentBlue : Tokens.accentMauve
                                    }
                                }
                            }

                            Text {
                                visible: !clipRow.isMedia
                                text: "󰅌"
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeSm
                                color: clipRow.isSelected ? Tokens.accentMauve : Tokens.subtext0
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: clipRow.isMedia ? 4 : 0

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: clipRow.modelData.preview || ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    font.weight: clipRow.isMedia ? Font.DemiBold : Font.Normal
                                    color: Tokens.text
                                }

                                RowLayout {
                                    visible: clipRow.isMedia && (clipRow.modelData.meta || "") !== ""
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        radius: 6
                                        implicitHeight: 18
                                        implicitWidth: metaTxt.implicitWidth + 12
                                        color: clipRow.isVideo ? "#2689b4fa" : "#26cba6f7"

                                        Text {
                                            id: metaTxt
                                            anchors.centerIn: parent
                                            text: clipRow.modelData.meta || ""
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: clipRow.isVideo ? Tokens.accentBlue : Tokens.accentMauve
                                        }
                                    }

                                    Text {
                                        visible: clipRow.isSelected
                                        text: clipRow.isVideo ? "Enter to copy video" : "Enter to copy image"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        color: Tokens.subtext0
                                    }
                                }
                            }
                        }

                        MouseArea {
                            id: clipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: launcher.selectedIndex = clipRow.index
                            onClicked: {
                                launcher.selectedIndex = clipRow.index;
                                launcher.activateSelected();
                            }
                        }
                    }
                }

                // Hyprland Keybinds Cheat Sheet
                ListView {
                    id: bindList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: launcher.activeMode === "keybinds"
                    clip: true
                    spacing: Tokens.spaceXs
                    model: launcher.filteredKeybinds
                    currentIndex: launcher.selectedIndex

                    delegate: Rectangle {
                        id: bindRow
                        required property var modelData
                        required property int index
                        readonly property bool isSelected: bindRow.index === launcher.selectedIndex

                        width: bindList.width
                        height: 36
                        radius: Tokens.radiusMd
                        color: bindRow.isSelected ? Tokens.surface0 : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceMd
                            anchors.rightMargin: Tokens.spaceMd
                            spacing: Tokens.spaceMd

                            StyledRect {
                                variant: "pill"
                                implicitHeight: 24
                                implicitWidth: bindKeysText.implicitWidth + Tokens.spaceMd

                                Text {
                                    id: bindKeysText
                                    anchors.centerIn: parent
                                    text: bindRow.modelData.keys
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    color: Tokens.accentMauve
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: bindRow.modelData.desc
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.text
                            }
                        }
                    }
                }

                // Footer Hints
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "↑↓ Navigate   ↵ Execute / Copy   Esc Close"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.overlay0
                    }
                    Item { Layout.fillWidth: true }
                }
            }
        }
    }
}
