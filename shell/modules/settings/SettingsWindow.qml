pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"
import "./components"

PanelWindow {
    id: win

    property var configStore: null
    property bool open: false
    property string activeTab: "quick"
    property string searchQuery: ""
    property var wallpapers: []
    property var videoWallpapers: []
    property bool mpvpaperInstalled: true
    property bool hyprbarsLoaded: false
    property bool resetConfirmPending: false

    signal wifiRequested()

    readonly property var categories: [
        { id: "quick",      label: "Quick",         icon: "sparkles" },
        { id: "general",    label: "General",       icon: "settings" },
        { id: "bar",        label: "Bar",           icon: "fullscreen" },
        { id: "background", label: "Background",    icon: "image" },
        { id: "themes",     label: "Themes",        icon: "palette" },
        { id: "interface",  label: "Interface",     icon: "sliders" },
        { id: "ai",         label: "Services & AI", icon: "cpu" },
        { id: "advanced",   label: "Advanced",      icon: "lock" },
        { id: "about",      label: "About",         icon: "info" }
    ]

    readonly property bool searching: win.searchQuery.trim() !== ""

    function matchesSearch(tabId, keywords) {
        const q = win.searchQuery.trim().toLowerCase();
        if (q === "") return win.activeTab === tabId;
        return keywords.toLowerCase().indexOf(q) >= 0;
    }

    function show() {
        win.resetConfirmPending = false;
        win.open = true;
        if (!wpScanProc.running && win.wallpapers.length === 0) {
            wpScanProc.running = true;
        }
        if (!videoScanProc.running && win.videoWallpapers.length === 0) {
            videoScanProc.running = true;
        }
        if (!mpvpaperCheckProc.running) {
            mpvpaperCheckProc.running = true;
        }
        if (!pluginCheckProc.running) {
            pluginCheckProc.running = true;
        }
        Qt.callLater(function() {
            searchInput.forceActiveFocus();
        });
    }

    function showTab(tabId) {
        if (tabId && tabId !== "") {
            win.searchQuery = "";
            win.activeTab = tabId;
        }
        win.show();
    }

    function hide() {
        win.open = false;
        win.resetConfirmPending = false;
    }

    function toggle() {
        if (win.open) win.hide(); else win.show();
    }

    Process {
        id: wpScanProc
        command: [
            "sh",
            "-c",
            "find /usr/share/wallpapers \"$HOME/Pictures\" -maxdepth 5 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | grep -v '/screenshot' | head -n 24"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const list = [];
                for (let i = 0; i < lines.length; i++) {
                    const p = lines[i].trim();
                    if (p !== "") {
                        const slash = p.lastIndexOf("/");
                        const base = slash >= 0 ? p.slice(slash + 1) : p;
                        list.push({ path: p, name: base });
                    }
                }
                win.wallpapers = list;
            }
        }
    }

    Process {
        id: pluginCheckProc
        command: ["hyprctl", "plugins", "list"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                win.hyprbarsLoaded = text.toLowerCase().indexOf("hyprbars") >= 0;
            }
        }
    }

    Process {
        id: videoScanProc
        command: [
            "sh",
            "-c",
            "find \"$HOME/Videos\" \"$HOME/Pictures/Wallpapers\" /usr/share/wallpapers -maxdepth 5 -type f \\( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.gif' \\) 2>/dev/null | head -n 24"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const list = [];
                for (let i = 0; i < lines.length; i++) {
                    const p = lines[i].trim();
                    if (p !== "") {
                        const slash = p.lastIndexOf("/");
                        const base = slash >= 0 ? p.slice(slash + 1) : p;
                        list.push({ path: p, name: base });
                    }
                }
                win.videoWallpapers = list;
            }
        }
    }

    Process {
        id: mpvpaperCheckProc
        command: ["sh", "-c", "command -v mpvpaper >/dev/null 2>&1 && echo 1 || echo 0"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                win.mpvpaperInstalled = text.trim() === "1";
            }
        }
    }

    visible: win.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-settings"
    WlrLayershell.keyboardFocus: win.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: rootFocus
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            if (win.searchQuery !== "") {
                win.searchQuery = "";
            } else {
                win.hide();
            }
        }

        Rectangle {
            anchors.fill: parent
            color: "#55090910"

            MouseArea {
                anchors.fill: parent
                onClicked: win.hide()
            }
        }

        StyledRect {
            id: windowCard
            width: Math.min(920, parent.width - Tokens.spaceXl * 2)
            height: Math.min(640, parent.height - Tokens.spaceXl * 3)
            anchors.centerIn: parent
            variant: "popup"
            radius: 20
            opacity: win.open ? 1.0 : 0.0
            scale: win.open ? 1.0 : 0.97

            Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }
            Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd

                // Top Header + Search Bar
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceMd

                    RowLayout {
                        spacing: Tokens.spaceSm

                        MonoIcon {
                            name: "settings"
                            size: 18
                            color: Tokens.accentMauve
                        }

                        Text {
                            text: "Settings"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeLg
                            font.weight: Font.Bold
                            color: Tokens.text
                        }
                    }

                    // Search Filter Input
                    StyledRect {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 360
                        implicitHeight: 34
                        variant: "internal"
                        radius: 12
                        border.width: 1
                        border.color: searchInput.activeFocus ? Tokens.accentMauve : Tokens.rimHighlight

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceXs

                            MonoIcon {
                                name: "search"
                                size: 14
                                color: Tokens.subtext0
                            }

                            TextField {
                                id: searchInput
                                Layout.fillWidth: true
                                placeholderText: "Search settings..."
                                text: win.searchQuery
                                onTextChanged: win.searchQuery = text
                                color: Tokens.text
                                placeholderTextColor: Tokens.overlay0
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                background: Item {}
                                selectByMouse: true
                            }

                            Rectangle {
                                visible: win.searchQuery !== ""
                                width: 20
                                height: 20
                                radius: 10
                                color: clrSearchMouse.containsMouse ? Tokens.pillHover : "transparent"

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 11
                                    color: Tokens.subtext1
                                }

                                MouseArea {
                                    id: clrSearchMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.searchQuery = ""
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        width: 30
                        height: 30
                        radius: 15
                        color: closeWinMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 14
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            id: closeWinMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.hide()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Tokens.rimHighlight
                }

                // Two-Pane Body: Left Rail (210px) + Right Content Pane
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Tokens.spaceMd

                    // Left Navigation Rail
                    StyledRect {
                        Layout.preferredWidth: 210
                        Layout.fillHeight: true
                        variant: "internal"
                        radius: 14

                        ListView {
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceXs
                            spacing: 3
                            clip: true
                            model: win.categories

                            delegate: Rectangle {
                                id: navItem
                                required property var modelData
                                readonly property bool selected: !win.searching && win.activeTab === navItem.modelData.id
                                width: ListView.view.width
                                height: 36
                                radius: 10
                                color: navItem.selected
                                       ? Tokens.accentMauve
                                       : (navMouse.containsMouse ? Tokens.pillHover : "transparent")

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Tokens.spaceSm
                                    anchors.rightMargin: Tokens.spaceSm
                                    spacing: Tokens.spaceSm

                                    MonoIcon {
                                        name: navItem.modelData.icon
                                        size: 15
                                        color: navItem.selected ? Tokens.accentText : Tokens.subtext1
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: navItem.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: navItem.selected ? Font.DemiBold : Font.Medium
                                        color: navItem.selected ? Tokens.accentText : Tokens.text
                                    }
                                }

                                MouseArea {
                                    id: navMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        win.searchQuery = "";
                                        win.activeTab = navItem.modelData.id;
                                    }
                                }
                            }
                        }
                    }

                    // Right Scrollable Settings Pane
                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        ColumnLayout {
                            width: Math.max(200, parent.width - Tokens.spaceSm)
                            spacing: Tokens.spaceMd

                            // 1. QUICK TAB
                            SettingsCard {
                                visible: win.matchesSearch("quick", "quick wallpaper theme preset bar style ai assistant")
                                title: "Quick Controls"
                                subtitle: "Instant visual and AI preferences"

                                SettingsSegmentedRow {
                                    label: "Theme Preset"
                                    currentValue: win.configStore ? win.configStore.themePreset : Tokens.themePreset
                                    options: [
                                        { value: "mokka", label: "Mokka Mauve" },
                                        { value: "ryoku-noir", label: "Ryoku Noir" },
                                        { value: "nord-slate", label: "Nord Slate" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.themePreset = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Top Bar Style"
                                    currentValue: win.configStore ? win.configStore.barStyle : "minimal-pills"
                                    options: [
                                        { value: "minimal-pills", label: "Minimal Pills" },
                                        { value: "liquid", label: "Liquid Bar" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.barStyle = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "AI Assistant"
                                    description: "Enable local-first AI Command Center integration"
                                    iconName: "sparkles"
                                    checked: win.configStore ? win.configStore.aiEnabled : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("quick", "quick wallpaper background gallery")
                                         || win.matchesSearch("background", "background wallpaper hyprpaper image")
                                title: "Wallpapers"
                                subtitle: "Click any wallpaper to apply immediately via hyprpaper"

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 3
                                    columnSpacing: Tokens.spaceSm
                                    rowSpacing: Tokens.spaceSm

                                    Repeater {
                                        model: win.wallpapers

                                        delegate: Rectangle {
                                            id: wpTile
                                            required property var modelData
                                            readonly property bool isCurrent: win.configStore
                                                                             && win.configStore.wallpaperPath === wpTile.modelData.path

                                            Layout.fillWidth: true
                                            implicitHeight: 88
                                            radius: 10
                                            color: Tokens.surface0
                                            border.width: wpTile.isCurrent ? 2 : 1
                                            border.color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.rimHighlight
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                anchors.margins: wpTile.isCurrent ? 2 : 0
                                                source: "file://" + wpTile.modelData.path
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                sourceSize.width: 240
                                                sourceSize.height: 140
                                            }

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                height: 22
                                                color: "#aa11111b"

                                                Text {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 6
                                                    anchors.rightMargin: 6
                                                    verticalAlignment: Text.AlignVCenter
                                                    elide: Text.ElideRight
                                                    text: wpTile.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 10
                                                    font.weight: wpTile.isCurrent ? Font.DemiBold : Font.Normal
                                                    color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        win.configStore.applyWallpaper(wpTile.modelData.path);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 2. GENERAL TAB
                            SettingsCard {
                                visible: win.matchesSearch("general", "general time clock 24h audio volume cap confirm session")
                                title: "Time, Audio & Safety"
                                subtitle: "General shell preferences persisted to config.json"

                                SettingsToggleRow {
                                    label: "24-Hour Clock"
                                    description: "Use 24-hour time format across top notch and desktop clock"
                                    checked: win.configStore ? win.configStore.clock24h : true
                                    onToggled: function(val) {
                                        if (win.configStore) win.configStore.setClock24h(val);
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Audio Volume Cap"
                                    description: "Maximum volume ceiling for scroll & quick controls"
                                    from: 50
                                    to: 150
                                    stepSize: 5
                                    suffix: "%"
                                    value: win.configStore ? win.configStore.audioMaxPercent : 100
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.audioMaxPercent = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Confirm Destructive Actions"
                                    description: "Require confirmation before resetting config or session exit"
                                    checked: win.configStore ? win.configStore.confirmSessionActions : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.confirmSessionActions = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            // 3. BAR TAB
                            SettingsCard {
                                visible: win.matchesSearch("bar", "bar top bottom style minimal liquid workspaces empty active title dynamic notch")
                                title: "Top Bar & Workspaces"
                                subtitle: "Configure bar geometry, workspace visibility, and center notch"

                                SettingsSegmentedRow {
                                    label: "Bar Layout Style"
                                    currentValue: win.configStore ? win.configStore.barStyle : "minimal-pills"
                                    options: [
                                        { value: "minimal-pills", label: "Minimal Pills" },
                                        { value: "liquid", label: "Liquid Full Bar" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.barStyle = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Bar Position"
                                    currentValue: win.configStore ? win.configStore.barPosition : "top"
                                    options: [
                                        { value: "top", label: "Top" },
                                        { value: "bottom", label: "Bottom" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.barPosition = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Workspace Count"
                                    description: "Maximum workspaces tracked in panel"
                                    from: 1
                                    to: 10
                                    stepSize: 1
                                    value: win.configStore ? win.configStore.workspaceCount : 10
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.workspaceCount = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Show Empty Workspaces"
                                    description: "Display all workspace numbers instead of only active/occupied"
                                    checked: win.configStore ? win.configStore.showEmptyWorkspaces : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showEmptyWorkspaces = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Active Window Title"
                                    description: "Show focused app title beside workspace pills"
                                    checked: win.configStore ? win.configStore.showActiveTitle : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showActiveTitle = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Dynamic Center Notch"
                                    description: "Interactive clock & MPRIS mini-hub in bar center"
                                    checked: win.configStore ? win.configStore.showDynamicNotch : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showDynamicNotch = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            // 4. BACKGROUND TAB
                            SettingsCard {
                                visible: win.matchesSearch("background", "background wallpaper mode live video mpvpaper mp4 webm mkv static hyprpaper")
                                title: "Wallpaper Mode & Live Video"
                                subtitle: "Switch between static hyprpaper images and looping mpvpaper video backgrounds"

                                SettingsSegmentedRow {
                                    label: "Wallpaper Mode"
                                    currentValue: win.configStore ? win.configStore.wallpaperMode : "static"
                                    options: [
                                        { value: "static", label: "Static Image" },
                                        { value: "live", label: "Live Video" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.setWallpaperMode(v);
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: !win.mpvpaperInstalled
                                    Layout.fillWidth: true
                                    implicitHeight: noticeCol.implicitHeight + 16
                                    radius: 10
                                    color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.14)
                                    border.width: 1
                                    border.color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.45)

                                    ColumnLayout {
                                        id: noticeCol
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        spacing: 2

                                        Text {
                                            Layout.fillWidth: true
                                            text: "mpvpaper is not installed on this system"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.yellow
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            wrapMode: Text.WordWrap
                                            text: "Install with: yay -S mpvpaper (static wallpapers remain active until installed)."
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 11
                                            color: Tokens.subtext1
                                        }
                                    }
                                }

                                Text {
                                    visible: win.videoWallpapers.length === 0
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: "No .mp4, .webm, or .mkv video loops found in ~/Videos, ~/Pictures/Wallpapers, or /usr/share/wallpapers. Paste a custom video path below."
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }

                                Flow {
                                    visible: win.videoWallpapers.length > 0
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Repeater {
                                        model: win.videoWallpapers

                                        delegate: Rectangle {
                                            id: vidChip
                                            required property var modelData
                                            readonly property bool isCurrent: win.configStore
                                                                             && win.configStore.liveWallpaperPath === vidChip.modelData.path
                                            width: vidChipRow.implicitWidth + 20
                                            height: 30
                                            radius: 10
                                            color: vidChip.isCurrent ? Tokens.pillHover : Tokens.glassRecessed
                                            border.width: 1
                                            border.color: vidChip.isCurrent ? Tokens.accentMauve : Tokens.rimHighlight

                                            RowLayout {
                                                id: vidChipRow
                                                anchors.centerIn: parent
                                                spacing: 6

                                                MonoIcon {
                                                    name: "video"
                                                    size: 13
                                                    color: vidChip.isCurrent ? Tokens.accentMauve : Tokens.subtext1
                                                }

                                                Text {
                                                    text: vidChip.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    color: vidChip.isCurrent ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    livePathField.text = vidChip.modelData.path;
                                                    if (win.configStore) {
                                                        win.configStore.applyLiveWallpaper(vidChip.modelData.path);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    StyledRect {
                                        Layout.fillWidth: true
                                        implicitHeight: 36
                                        variant: "internal"
                                        radius: 10

                                        TextField {
                                            id: livePathField
                                            anchors.fill: parent
                                            leftPadding: 10
                                            rightPadding: 10
                                            text: win.configStore ? win.configStore.liveWallpaperPath : ""
                                            placeholderText: "/home/hell/Videos/wallpaper.mp4"
                                            placeholderTextColor: Tokens.overlay0
                                            color: Tokens.text
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 11
                                            background: Item {}
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: applyLiveLabel.implicitWidth + 24
                                        implicitHeight: 36
                                        radius: 10
                                        color: applyLiveMouse.containsMouse ? Tokens.accentMauve : Tokens.accentBlue
                                        opacity: livePathField.text.trim() !== "" ? 1.0 : 0.5

                                        Text {
                                            id: applyLiveLabel
                                            anchors.centerIn: parent
                                            text: "Apply Live Wallpaper"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.base
                                        }

                                        MouseArea {
                                            id: applyLiveMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const p = livePathField.text.trim();
                                                if (p !== "" && win.configStore) {
                                                    win.configStore.applyLiveWallpaper(p);
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("background", "background desktop clock widget position top left center right wallpaper brush media weather scratchpad rings")
                                title: "Desktop Widget Stack"
                                subtitle: "Configure borderless editorial clock and modular frosted-glass desktop cards"

                                SettingsToggleRow {
                                    label: "Show Desktop Widget Stack"
                                    description: "Master toggle for desktop clock and stacked widget cards"
                                    checked: win.configStore ? win.configStore.showDesktopWidgets : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showDesktopWidgets = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Stack Position"
                                    currentValue: win.configStore ? win.configStore.desktopClockPosition : "top-left"
                                    options: [
                                        { value: "top-left", label: "Top Left" },
                                        { value: "top-center", label: "Top Center" },
                                        { value: "top-right", label: "Top Right" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.desktopClockPosition = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Editorial Clock"
                                    description: "Large translucent clock & date above the stack"
                                    checked: win.configStore ? win.configStore.widgetClockEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.widgetClockEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Brush Media Card"
                                    description: "Dry-brush typography player with floating music note particles"
                                    checked: win.configStore ? win.configStore.widgetMediaEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.widgetMediaEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Weather"
                                    description: "Jaipur current temperature, hi/low, wind and humidity"
                                    checked: win.configStore ? win.configStore.widgetWeatherEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.widgetWeatherEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Scratchpad"
                                    description: "Quick focus notes synced with scratchpad.md"
                                    checked: win.configStore ? win.configStore.widgetScratchpadEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.widgetScratchpadEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Hardware Rings"
                                    description: "Circular gauges for CPU, RAM, and RTX 3050 GPU load/temp"
                                    checked: win.configStore ? win.configStore.widgetRingsEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.widgetRingsEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            // 5. THEMES TAB
                            SettingsCard {
                                visible: win.matchesSearch("themes", "themes mokka ryoku nord glass opacity rounding blur hyprland")
                                title: "Theme Presets & Surface Optics"
                                subtitle: "Live frosted-glass opacity and compositor blur/rounding"

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Repeater {
                                        model: [
                                            { id: "mokka",      name: "Mokka Mauve", accent: "#cba6f7", bg: "#1e1e2e", sub: "#b4befe" },
                                            { id: "ryoku-noir", name: "Ryoku Noir",  accent: "#f25623", bg: "#141416", sub: "#ff7849" },
                                            { id: "nord-slate", name: "Nord Slate",  accent: "#88c0d0", bg: "#222834", sub: "#81a1c1" }
                                        ]

                                        delegate: Rectangle {
                                            id: swatchCard
                                            required property var modelData
                                            readonly property bool selected: Tokens.themePreset === swatchCard.modelData.id
                                            Layout.fillWidth: true
                                            implicitHeight: 74
                                            radius: 12
                                            color: swatchCard.selected ? Tokens.pillHover : Tokens.glassRecessed
                                            border.width: swatchCard.selected ? 1.5 : 1
                                            border.color: swatchCard.selected ? Tokens.accentMauve : Tokens.rimHighlight

                                            ColumnLayout {
                                                anchors.fill: parent
                                                anchors.margins: Tokens.spaceSm
                                                spacing: 6

                                                Row {
                                                    spacing: 5
                                                    Rectangle { width: 16; height: 16; radius: 8; color: swatchCard.modelData.bg; border.width: 1; border.color: "#44ffffff" }
                                                    Rectangle { width: 16; height: 16; radius: 8; color: swatchCard.modelData.accent }
                                                    Rectangle { width: 16; height: 16; radius: 8; color: swatchCard.modelData.sub }
                                                }

                                                Text {
                                                    text: swatchCard.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    font.weight: swatchCard.selected ? Font.Bold : Font.Medium
                                                    color: swatchCard.selected ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        win.configStore.themePreset = swatchCard.modelData.id;
                                                        win.configStore.saveConfig();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Glass Opacity"
                                    description: "Translucent surface tint before Hyprland backdrop blur"
                                    from: 0.30
                                    to: 0.95
                                    stepSize: 0.02
                                    decimals: 2
                                    value: win.configStore ? win.configStore.glassOpacity : 0.62
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.glassOpacity = v;
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Window Corner Rounding"
                                    description: "Live Hyprland decoration:rounding"
                                    from: 0
                                    to: 24
                                    stepSize: 1
                                    suffix: "px"
                                    value: win.configStore ? win.configStore.windowRounding : 13
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.windowRounding = Math.round(v);
                                            win.configStore.applyHyprDecoration();
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Compositor Blur Radius"
                                    description: "Live Hyprland decoration:blur:size"
                                    from: 1
                                    to: 20
                                    stepSize: 1
                                    value: win.configStore ? win.configStore.blurSize : 9
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.blurSize = Math.round(v);
                                            win.configStore.applyHyprDecoration();
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }
                            }

                            // 6. INTERFACE TAB
                            SettingsCard {
                                visible: win.matchesSearch("interface", "interface traffic lights close minimize maximize dock dodge icon size notifications timeout osd")
                                title: "Window Controls, Dock & Feedback"
                                subtitle: "Traffic-light chrome, dock geometry, and OSD timeouts"

                                SettingsToggleRow {
                                    label: "Floating Window Traffic-Light Controls"
                                    description: "Show macOS close / minimize / maximize pill on active floating windows"
                                    checked: win.configStore ? win.configStore.trafficLightsOverlayEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.trafficLightsOverlayEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Enable Bottom Dock"
                                    description: "Show floating application & window switcher dock"
                                    checked: win.configStore ? win.configStore.dockEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.dockEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Smart Window Dodge"
                                    description: "Auto-hide dock only when active workspace windows overlap it"
                                    checked: win.configStore ? win.configStore.dockDodgeWindows : true
                                    onToggled: function(val) {
                                        if (win.configStore) win.configStore.setDockAutoHide(val);
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Dock Icon Size"
                                    from: 24
                                    to: 48
                                    stepSize: 2
                                    suffix: "px"
                                    value: win.configStore ? win.configStore.dockIconSize : 32
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.dockIconSize = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Notification Toast Timeout"
                                    from: 1500
                                    to: 15000
                                    stepSize: 500
                                    suffix: "ms"
                                    value: win.configStore ? win.configStore.notificationTimeoutMs : 5500
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.notificationTimeoutMs = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Volume OSD"
                                    description: "Show floating PipeWire volume toast on volume or mute change"
                                    checked: win.configStore ? win.configStore.osdEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.osdEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            // 7. SERVICES & AI TAB
                            SettingsCard {
                                visible: win.matchesSearch("ai", "services ai assistant privacy tier security wifi clipboard")
                                title: "AI Assistant & System Services"
                                subtitle: "Local-first execution policy and system service shortcuts"

                                SettingsToggleRow {
                                    label: "Enable AI Assistant (Phase 5)"
                                    description: "Allow invoking local LLM intent workflows from Notch & Launcher"
                                    iconName: "sparkles"
                                    checked: win.configStore ? win.configStore.aiEnabled : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: tierCol.implicitHeight + Tokens.spaceMd
                                    radius: 10
                                    color: Tokens.glassRecessed

                                    ColumnLayout {
                                        id: tierCol
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceSm
                                        spacing: 3

                                        Text {
                                            text: "Safety Policy: Local-Only · Tier 0–1 Autonomous · Tier 2+ Confirm · Tier 3 Disabled"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                            wrapMode: Text.WordWrap
                                            Layout.fillWidth: true
                                        }
                                        Text {
                                            text: "Audit logging enabled in ~/.config/ai-native-shell/config.json"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: Tokens.subtext0
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: wifiQuickMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "wifi"; size: 14; color: Tokens.text }
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Manage Wi-Fi..."; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                        }

                                        MouseArea {
                                            id: wifiQuickMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.hide();
                                                win.wifiRequested();
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: clipClearMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "clipboard"; size: 14; color: Tokens.text }
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Clear Clipboard History"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                        }

                                        MouseArea {
                                            id: clipClearMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached(["sh", "-c", "cliphist wipe && wl-copy -c && rm -rf \"$HOME/.cache/ai-native-shell/clip-videos\" \"$HOME/.cache/ai-native-shell/clip-thumbs\""])
                                        }
                                    }
                                }
                            }

                            // 8. ADVANCED TAB
                            SettingsCard {
                                visible: win.matchesSearch("advanced", "advanced reduced motion reload quickshell hyprland reset defaults backup")
                                title: "Accessibility & System Actions"
                                subtitle: "Motion accessibility, live reloads, and safe config reset"

                                SettingsToggleRow {
                                    label: "Reduced Motion"
                                    description: "Collapse QML animations and ambient MultiEffect shadows"
                                    checked: win.configStore ? win.configStore.reducedMotion : Tokens.reducedMotion
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.reducedMotion = val;
                                            win.configStore.saveConfig();
                                        } else {
                                            Tokens.reducedMotion = val;
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: reloadQsMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reload Quickshell"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: reloadQsMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.hide();
                                                Quickshell.reload(false);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: reloadHyprMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reload Hyprland"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: reloadHyprMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached(["hyprctl", "reload"])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: win.resetConfirmPending
                                               ? "#55f38ba8"
                                               : (resetMouse.containsMouse ? "#38f38ba8" : "#22f38ba8")

                                        Text {
                                            anchors.centerIn: parent
                                            text: win.resetConfirmPending ? "Click Again to Confirm" : "Reset Config (.bak)"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.red
                                        }

                                        MouseArea {
                                            id: resetMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const needConfirm = win.configStore ? win.configStore.confirmSessionActions : true;
                                                if (needConfirm && !win.resetConfirmPending) {
                                                    win.resetConfirmPending = true;
                                                    return;
                                                }
                                                win.resetConfirmPending = false;
                                                if (win.configStore) {
                                                    win.configStore.resetAllToDefaults();
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 9. ABOUT TAB
                            SettingsCard {
                                visible: win.matchesSearch("about", "about hardware software hyprland quickshell qt hyprpm hyprbars")
                                title: "System & Compositor Stack"
                                subtitle: "Verified Garuda Linux Mokka workstation specification"

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text { text: "OS / Kernel: Garuda Linux (7.3.6-3-garuda)"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.text }
                                    Text { text: "CPU / RAM: Intel Core i7-12700F (20 threads) · 31 GiB RAM"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.subtext1 }
                                    Text { text: "GPU / Display: NVIDIA GeForce RTX 3050 8GB · HDMI-A-1 (1920x1080@60)"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.subtext1 }
                                    Text { text: "Stack: Hyprland 0.57.2-2 · Quickshell 0.3.2-1 · Qt 6.12.1"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.subtext1 }
                                    Text {
                                        text: win.hyprbarsLoaded
                                              ? "Native hyprbars plugin: Active (Quickshell Traffic-Light Overlay auto-yielded)"
                                              : "Native hyprbars plugin: Not loaded (Quickshell Traffic-Light Overlay active)"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.DemiBold
                                        color: win.hyprbarsLoaded ? Tokens.green : Tokens.accentMauve
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: hyprpmHint.implicitHeight + Tokens.spaceMd
                                    radius: 10
                                    color: Tokens.glassRecessed

                                    Text {
                                        id: hyprpmHint
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceSm
                                        text: "Optional server-side hyprbars titlebars: sudo pacman -S hyprpm && hyprpm update && hyprpm add https://github.com/hyprwm/hyprland-plugins && hyprpm enable hyprbars && hyprctl reload"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: Tokens.subtext0
                                        wrapMode: Text.WordWrap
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
