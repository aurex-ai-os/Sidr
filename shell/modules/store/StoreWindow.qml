pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../themes"
import "../../components"
import "."

FloatingWindow {
    id: storeWin

    property var configStore: null
    property bool standaloneApp: false
    property string activeSection: "home" // "home" | "native_linux" | "windows" | "webapp" | "library"
    property string searchQuery: ""
    property var items: []
    property var selectedItem: null
    property bool loading: false
    property bool busy: false
    property int progressPercent: 0
    property string progressText: ""
    property string activeCategory: "all"
    property var categories: ["all"]
    property string currentJobId: ""
    property string jobStatus: ""
    property real wineDiskMb: 0
    property int wineLimitMb: 1024

    signal closedRequested()

    readonly property string sidrBin: (Quickshell.env("HOME") || "/home/hell") + "/projects/ai-native-shell/bin/sidr"
    readonly property var navSections: [
        { id: "home",         label: "Home",           icon: "home" },
        { id: "native_linux", label: "Linux Apps",     icon: "cpu" },
        { id: "windows",      label: "Windows (.exe)", icon: "window" },
        { id: "webapp",       label: "Web Apps",       icon: "launcher" },
        { id: "library",      label: "Library",        icon: "folder" }
    ]

    title: "Sidr Store"
    implicitWidth: 1060
    implicitHeight: 700
    minimumSize: Qt.size(820, 540)
    color: "transparent"
    visible: true

    function loadCatalog() {
        storeWin.loading = true;
        if (storeWin.activeSection === "library") {
            catalogProc.command = [storeWin.sidrBin, "store", "library", "--json"];
        } else {
            const eng = storeWin.activeSection === "home" ? "all" : storeWin.activeSection;
            const args = [storeWin.sidrBin, "store", "search", storeWin.searchQuery.trim(), "--engine", eng, "--category", storeWin.activeCategory, "--json"];
            catalogProc.command = args;
        }
        catalogProc.running = false;
        catalogProc.running = true;
    }

    function selectSection(sectionId) {
        storeWin.activeSection = sectionId;
        storeWin.activeCategory = "all";
        storeWin.selectedItem = null;
        storeWin.loadCatalog();
    }

    onActiveSectionChanged: {
        storeWin.selectedItem = null;
        storeWin.loadCatalog();
    }

    function runAction(actionName, item) {
        if (storeWin.busy || !item) return;
        const tgt = String(item.package_id || item.slug || item.id || "");
        const eng = String(item.engine || "");
        const src = String(item.source || "");
        const remote = String(item.remote || "");
        storeWin.busy = true;
        storeWin.progressPercent = 15;
        storeWin.progressText = (actionName === "uninstall" ? "Removing " : "Installing ")
                                + String(item.name || item.id) + "…";

        const cmd = [storeWin.sidrBin, "store", "job-start", actionName, tgt, "--json"];
        if (eng !== "") cmd.push("--engine", eng);
        if (actionName === "install" && item.name) cmd.push("--name", String(item.name));
        if (src !== "") cmd.push("--source", src);
        if (remote !== "") cmd.push("--remote", remote);
        jobStartProc.command = cmd;
        jobStartProc.running = false;
        jobStartProc.running = true;
    }

    function controlJob(actionName) {
        if (!storeWin.currentJobId) return;
        jobControlProc.command = [storeWin.sidrBin, "store", "job-control", storeWin.currentJobId, actionName, "--json"];
        jobControlProc.running = false;
        jobControlProc.running = true;
    }

    function launchItem(item) {
        if (!item) return;
        const tgt = String(item.package_id || item.slug || item.id || "");
        const eng = String(item.engine || "");
        const cmd = [storeWin.sidrBin, "store", "launch", tgt, "--json"];
        if (eng !== "") {
            cmd.push("--engine", eng);
        }
        Quickshell.execDetached(cmd);
    }

    Component.onCompleted: storeWin.loadCatalog()

    Timer {
        id: searchDebounce
        interval: 220
        repeat: false
        onTriggered: storeWin.loadCatalog()
    }

    Timer {
        id: jobPollTimer
        interval: 900
        repeat: true
        running: storeWin.currentJobId !== ""
        onTriggered: {
            if (jobStatusProc.running) return;
            jobStatusProc.command = [storeWin.sidrBin, "store", "job-status", storeWin.currentJobId, "--json"];
            jobStatusProc.running = true;
        }
    }

    Process {
        id: jobStartProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj.ok && obj.job) {
                        storeWin.currentJobId = String(obj.job.id || "");
                        storeWin.jobStatus = "running";
                    } else {
                        storeWin.busy = false;
                        storeWin.progressPercent = 0;
                        storeWin.progressText = String(obj.error || "Could not start Store operation");
                    }
                } catch (e) {
                    storeWin.busy = false;
                    storeWin.progressText = "Could not read Store job response";
                }
            }
        }
        onExited: function(exitCode) {
            if (exitCode !== 0 && storeWin.currentJobId === "") storeWin.busy = false;
        }
    }

    Process {
        id: jobControlProc
        command: ["true"]
        running: false
    }

    Process {
        id: jobStatusProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    const job = obj.job || {};
                    if (!obj.ok) return;
                    storeWin.jobStatus = String(job.status || "running");
                    const p = job.progress || {};
                    if (p.message) storeWin.progressText = String(p.message);
                    if (p.percent !== undefined) storeWin.progressPercent = Number(p.percent);
                    if (job.status === "paused") storeWin.progressText = "Paused · " + (p.message || "Download or install paused");
                    if (["completed", "failed", "cancelled"].indexOf(job.status) >= 0) {
                        storeWin.busy = false;
                        storeWin.progressPercent = job.status === "completed" ? 100 : 0;
                        storeWin.progressText = job.status === "completed" ? "Completed successfully"
                            : (job.status === "cancelled" ? "Cancelled" : String((job.result && job.result.error) || "Store operation failed"));
                        storeWin.currentJobId = "";
                        storeWin.loadCatalog();
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: catalogProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                storeWin.loading = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && Array.isArray(obj.items)) {
                        storeWin.items = obj.items;
                        const found = ["all"];
                        for (let i = 0; i < obj.items.length; i++) {
                            const c = String(obj.items[i].category || "Other");
                            if (found.indexOf(c) < 0) found.push(c);
                        }
                        storeWin.categories = found;
                        storeWin.wineDiskMb = Number(obj.wine_disk_mb || 0);
                        storeWin.wineLimitMb = Number(obj.wine_limit_mb || 1024);
                        if (storeWin.selectedItem && storeWin.selectedItem.id) {
                            const selId = String(storeWin.selectedItem.id);
                            for (let k = 0; k < obj.items.length; k++) {
                                if (String(obj.items[k].id) === selId) {
                                    storeWin.selectedItem = obj.items[k];
                                    break;
                                }
                            }
                        }
                    }
                } catch (e) {}
            }
        }
        onExited: storeWin.loading = false
    }

    StyledRect {
        id: windowShell
        anchors.fill: parent
        variant: "popup"
        radius: 18
        focus: true

        Keys.onEscapePressed: {
            if (detailDrawer.isOpen) {
                storeWin.selectedItem = null;
            } else {
                storeWin.closedRequested();
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: Tokens.spaceLg
            spacing: Tokens.spaceLg

            // LEFT SIDEBAR NAVIGATION
            StyledRect {
                variant: "internal"
                Layout.preferredWidth: 210
                Layout.fillHeight: true
                radius: 14

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceMd
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Image {
                            source: "../../assets/icons/sidr-store.svg"
                            cache: false
                            sourceSize.width: 48
                            sourceSize.height: 48
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                text: "Sidr Store"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeLg
                                font.weight: Font.Bold
                                color: Tokens.text
                            }

                            Text {
                                text: "0 MB idle RAM"
                                font.family: Tokens.fontMono
                                font.pixelSize: 9
                                color: Tokens.teal
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: Tokens.rimSubtle
                    }

                    Repeater {
                        model: storeWin.navSections

                        delegate: Rectangle {
                            id: navRow
                            required property var modelData
                            readonly property bool active: storeWin.activeSection === navRow.modelData.id
                            Layout.fillWidth: true
                            implicitHeight: 36
                            radius: 10
                            color: navRow.active
                                   ? Qt.rgba(0.537, 0.706, 0.980, 0.20)
                                   : (navMouse.containsMouse ? Tokens.pillHover : "transparent")
                            border.color: navRow.active ? Qt.rgba(0.537, 0.706, 0.980, 0.35) : "transparent"
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 10

                                MonoIcon {
                                    name: navRow.modelData.icon
                                    size: 14
                                    color: navRow.active ? Tokens.accentBlue : Tokens.subtext1
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: navRow.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    font.weight: navRow.active ? Font.DemiBold : Font.Normal
                                    color: navRow.active ? Tokens.text : Tokens.subtext1
                                }
                            }

                            MouseArea {
                                id: navMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: storeWin.selectSection(String(navRow.modelData.id))
                            }
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }

                    // Tier-1 Wine quota footer chip
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: quotaFooterCol.implicitHeight + 14
                        radius: 10
                        color: Tokens.surface0

                        ColumnLayout {
                            id: quotaFooterCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 4

                            Text {
                                text: "Wine Tier-1 Quota"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.subtext0
                            }

                            Text {
                                text: storeWin.wineDiskMb.toFixed(1) + " / " + storeWin.wineLimitMb + " MB"
                                font.family: Tokens.fontMono
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                color: Tokens.teal
                            }
                        }
                    }
                }
            }

            // MAIN BENTO CONTENT + DRAWER
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Tokens.spaceMd

                // Search & Window Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    StyledRect {
                        variant: "internal"
                        Layout.fillWidth: true
                        implicitHeight: 38
                        radius: 12

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 8

                            MonoIcon {
                                name: "search"
                                size: 14
                                color: Tokens.subtext0
                            }

                            TextInput {
                                id: searchInput
                                Layout.fillWidth: true
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.text
                                clip: true
                                selectByMouse: true
                                onTextChanged: {
                                    storeWin.searchQuery = text;
                                    searchDebounce.restart();
                                }

                                Text {
                                    visible: searchInput.text === ""
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: storeWin.activeSection === "webapp"
                                          ? "Search Web Apps or enter any URL (e.g. figma.com)…"
                                          : "Search Native Linux, Windows (.exe/MSIX/VM), and Web Apps…"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    color: Tokens.overlay0
                                }
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: 38
                        implicitHeight: 38
                        radius: 12
                        color: refreshMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "refresh"
                            size: 15
                            color: Tokens.text
                        }

                        MouseArea {
                            id: refreshMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: storeWin.loadCatalog()
                        }
                    }

                    Rectangle {
                        implicitWidth: 38
                        implicitHeight: 38
                        radius: 12
                        color: closeWinMouse.containsMouse ? Qt.rgba(0.953, 0.545, 0.659, 0.24) : Tokens.glassRecessed

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 14
                            color: closeWinMouse.containsMouse ? Tokens.red : Tokens.text
                        }

                        MouseArea {
                            id: closeWinMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: storeWin.closedRequested()
                        }
                    }
                }

                // Bento Hero Banner on Home
                Rectangle {
                    visible: storeWin.activeSection === "home" && storeWin.searchQuery.trim() === ""
                    Layout.fillWidth: true
                    implicitHeight: 96
                    radius: 14
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.rgba(0.537, 0.706, 0.980, 0.24) }
                        GradientStop { position: 0.55; color: Qt.rgba(0.796, 0.651, 0.969, 0.20) }
                        GradientStop { position: 1.0; color: Qt.rgba(0.580, 0.886, 0.835, 0.18) }
                    }
                    border.color: Tokens.border
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceLg
                        spacing: Tokens.spaceMd

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                text: "Sidr Bento App Store"
                                font.family: Tokens.fontSans
                                font.pixelSize: 18
                                font.weight: Font.Bold
                                color: Tokens.text
                            }

                            Text {
                                text: "Native Linux packages, Zero-VM Windows (.exe / MSIX), Seamless Nano-VM, and Omarchy-style Web Apps — 0 MB idle RAM."
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.subtext1
                                wrapMode: Text.WordWrap
                                Layout.fillWidth: true
                            }
                        }

                        Rectangle {
                            implicitWidth: 112
                            implicitHeight: 32
                            radius: 10
                            color: Qt.rgba(0.537, 0.706, 0.980, 0.22)
                            border.color: Tokens.accentBlue
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "View Library"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: Tokens.accentBlue
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: storeWin.selectSection("library")
                            }
                        }
                    }
                }

                // Repository catalog category filters
                Flickable {
                    Layout.fillWidth: true
                    implicitHeight: 34
                    contentWidth: categoryRow.implicitWidth
                    clip: true
                    Row {
                        id: categoryRow
                        spacing: 6
                        Repeater {
                            model: storeWin.categories
                            delegate: Rectangle {
                                id: categoryChip
                                required property var modelData
                                implicitWidth: categoryLabel.implicitWidth + 18
                                implicitHeight: 28
                                radius: 9
                                color: storeWin.activeCategory === String(modelData) ? Qt.rgba(0.537, 0.706, 0.980, 0.22) : Tokens.surface0
                                border.color: storeWin.activeCategory === String(modelData) ? Tokens.accentBlue : Tokens.border
                                Text {
                                    id: categoryLabel
                                    anchors.centerIn: parent
                                    text: String(categoryChip.modelData) === "all" ? "All categories" : String(categoryChip.modelData)
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.text
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        storeWin.activeCategory = String(categoryChip.modelData);
                                        storeWin.loadCatalog();
                                    }
                                }
                            }
                        }
                    }
                }

                // Grid + Drawer Split
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Tokens.spaceMd

                    GridView {
                        id: bentoGrid
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        cellWidth: Math.max(230, Math.floor(width / Math.max(1, Math.floor(width / 250))))
                        cellHeight: 170
                        model: storeWin.items

                        delegate: Item {
                            id: gridCell
                            required property var modelData
                            width: bentoGrid.cellWidth
                            height: bentoGrid.cellHeight

                            StoreAppCard {
                                anchors.fill: parent
                                anchors.margins: 6
                                item: gridCell.modelData
                                busy: storeWin.busy
                                selected: Boolean(storeWin.selectedItem && storeWin.selectedItem.id === gridCell.modelData.id)
                                onClicked: function(it) {
                                    storeWin.selectedItem = it;
                                    storeWin.progressPercent = 0;
                                    storeWin.progressText = "";
                                }
                                onActionRequested: function(it) {
                                    storeWin.selectedItem = it;
                                    if (it && it.installed) {
                                        storeWin.launchItem(it);
                                    } else {
                                        storeWin.runAction("install", it);
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: storeWin.items.length === 0 && !storeWin.loading
                            text: storeWin.loading ? "Loading…" : "No matching apps found."
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            color: Tokens.overlay0
                        }
                    }

                    StoreDetailDrawer {
                        id: detailDrawer
                        Layout.fillHeight: true
                        item: storeWin.selectedItem
                        busy: storeWin.busy
                        progressPercent: storeWin.progressPercent
                        progressText: storeWin.progressText
                        onCloseRequested: storeWin.selectedItem = null
                        onInstallRequested: function(it) { storeWin.runAction("install", it); }
                        onUninstallRequested: function(it) { storeWin.runAction("uninstall", it); }
                        onLaunchRequested: function(it) { storeWin.launchItem(it); }
                    }
                }

                // Bottom live status / progress bar (visible even when drawer is closed)
                Rectangle {
                    visible: storeWin.busy || storeWin.progressText !== ""
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: 10
                    color: Tokens.surface0
                    border.color: Tokens.border
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        Text {
                            Layout.fillWidth: true
                            text: storeWin.progressText
                            font.family: Tokens.fontMono
                            font.pixelSize: 11
                            color: storeWin.progressPercent === 100 ? Tokens.green : Tokens.text
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: storeWin.busy || storeWin.progressPercent > 0
                            text: storeWin.progressPercent + "%"
                            font.family: Tokens.fontMono
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: Tokens.accentBlue
                        }

                        Rectangle {
                            visible: storeWin.currentJobId !== ""
                            implicitWidth: 72
                            implicitHeight: 24
                            radius: 7
                            color: Tokens.glassRecessed
                            Text {
                                anchors.centerIn: parent
                                text: storeWin.jobStatus === "paused" ? "Resume" : "Pause"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.text
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: storeWin.controlJob(storeWin.jobStatus === "paused" ? "resume" : "pause")
                            }
                        }

                        Rectangle {
                            visible: storeWin.currentJobId !== ""
                            implicitWidth: 68
                            implicitHeight: 24
                            radius: 7
                            color: Qt.rgba(0.953, 0.545, 0.659, 0.17)
                            Text {
                                anchors.centerIn: parent
                                text: "Cancel"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.red
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: storeWin.controlJob("cancel")
                            }
                        }
                    }
                }
            }
        }
    }
}
