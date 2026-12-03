pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../../themes"
import "../../components"

StyledRect {
    id: modalRoot

    property var targetItem: null
    property var openWithData: null
    property bool loading: false
    property real maxModalHeight: 620

    signal launchRequested(var payload)
    signal setDefaultRequested(var payload)
    signal closeRequested()

    // Filter & selection state
    property string scopeMode: "recommended" // "recommended" | "all" | "custom"
    property string searchQuery: ""
    property int selectedIndex: 0
    property bool alwaysOpenWith: false
    property bool forceTerminal: false
    property bool optionsExpanded: false
    property string customCommand: ""
    property string defaultSavedBanner: ""

    readonly property var fileInfo: (modalRoot.openWithData && modalRoot.openWithData.file) ? modalRoot.openWithData.file : ({})
    readonly property var allApps: (modalRoot.openWithData && Array.isArray(modalRoot.openWithData.apps)) ? modalRoot.openWithData.apps : []
    readonly property var recommendedApps: {
        const out = [];
        for (let i = 0; i < modalRoot.allApps.length; i++) {
            if (modalRoot.allApps[i].recommended) out.push(modalRoot.allApps[i]);
        }
        return out;
    }

    readonly property var filteredApps: {
        if (modalRoot.scopeMode === "custom") return [];
        const base = modalRoot.scopeMode === "recommended" ? modalRoot.recommendedApps : modalRoot.allApps;
        const q = modalRoot.searchQuery.trim().toLowerCase();
        if (q === "") return base;
        const out = [];
        for (let i = 0; i < base.length; i++) {
            const a = base[i];
            const hay = ((a.name || "") + " " + (a.genericName || "") + " " + (a.comment || "") + " " + (a.desktopId || "")).toLowerCase();
            if (hay.indexOf(q) >= 0) out.push(a);
        }
        return out;
    }

    readonly property var selectedApp: {
        if (modalRoot.scopeMode === "custom") return null;
        if (modalRoot.filteredApps.length === 0) return null;
        const idx = Math.max(0, Math.min(modalRoot.selectedIndex, modalRoot.filteredApps.length - 1));
        return modalRoot.filteredApps[idx];
    }

    readonly property bool canSetDefault: {
        const mime = String(modalRoot.fileInfo.mimeType || "");
        if (mime === "") return false;
        if (modalRoot.scopeMode === "custom") return false;
        const app = modalRoot.selectedApp;
        return !!app && !!app.desktopId && !String(app.desktopId).startsWith("__");
    }

    readonly property bool canOpen: {
        if (modalRoot.loading) return false;
        if (modalRoot.scopeMode === "custom") return modalRoot.customCommand.trim() !== "";
        return modalRoot.selectedApp !== null;
    }

    function rgbaTint(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }

    function resolveTargetThemeIcon() {
        const cands = [];
        if (modalRoot.targetItem && Array.isArray(modalRoot.targetItem.iconCandidates)) {
            for (let i = 0; i < modalRoot.targetItem.iconCandidates.length; i++) {
                cands.push(String(modalRoot.targetItem.iconCandidates[i] || ""));
            }
        }
        if (modalRoot.targetItem && modalRoot.targetItem.iconPath) {
            cands.push(String(modalRoot.targetItem.iconPath));
        }
        if (modalRoot.fileInfo && Array.isArray(modalRoot.fileInfo.iconCandidates)) {
            for (let i = 0; i < modalRoot.fileInfo.iconCandidates.length; i++) {
                cands.push(String(modalRoot.fileInfo.iconCandidates[i] || ""));
            }
        }
        for (let i = 0; i < cands.length; i++) {
            const c = cands[i];
            if (c === "" || c.startsWith("/")) continue;
            const resolved = Quickshell.iconPath(c, "");
            if (resolved !== "") return resolved;
        }
        const isDir = !!(modalRoot.targetItem ? modalRoot.targetItem.isDir : (modalRoot.fileInfo && modalRoot.fileInfo.isDir));
        const isApp = !!(modalRoot.targetItem ? (modalRoot.targetItem.isDesktop || modalRoot.targetItem.launchKind === "appimage" || modalRoot.targetItem.launchKind === "native_exe") : (modalRoot.fileInfo && modalRoot.fileInfo.isApp));
        const fb = isDir ? "folder" : (isApp ? "application-x-executable" : "text-x-generic");
        return Quickshell.iconPath(fb, "application-x-generic");
    }

    function focusDefaultInput() {
        if (!modalRoot.visible) return;
        if (modalRoot.scopeMode === "custom") customCmdInput.forceActiveFocus();
        else searchInput.forceActiveFocus();
    }

    function triggerAttentionPulse() {
        if (!Tokens.reducedMotion) {
            pulseAnim.restart();
        }
        modalRoot.focusDefaultInput();
    }

    function resetForOpen() {
        modalRoot.searchQuery = "";
        modalRoot.selectedIndex = 0;
        modalRoot.alwaysOpenWith = false;
        modalRoot.forceTerminal = false;
        modalRoot.optionsExpanded = false;
        modalRoot.customCommand = "";
        modalRoot.defaultSavedBanner = "";
        modalRoot.scopeMode = "recommended";
        Qt.callLater(function() {
            modalRoot.focusDefaultInput();
        });
    }

    function submitOpen() {
        if (!modalRoot.canOpen) return;
        const mime = String(modalRoot.fileInfo.mimeType || "");
        const targetPath = String((modalRoot.fileInfo && modalRoot.fileInfo.path) || (modalRoot.targetItem && modalRoot.targetItem.path) || "");
        if (targetPath === "") return;

        if (modalRoot.scopeMode === "custom") {
            modalRoot.launchRequested({
                targetPath: targetPath,
                desktopId: "",
                desktopPath: "",
                customCmd: modalRoot.customCommand.trim(),
                mimeType: mime,
                alwaysOpen: false,
                forceTerminal: modalRoot.forceTerminal
            });
            modalRoot.closeRequested();
            return;
        }

        const app = modalRoot.selectedApp;
        if (!app) return;
        modalRoot.launchRequested({
            targetPath: targetPath,
            desktopId: app.desktopId || "",
            desktopPath: app.desktopPath || "",
            customCmd: "",
            mimeType: mime,
            alwaysOpen: modalRoot.alwaysOpenWith && modalRoot.canSetDefault,
            forceTerminal: modalRoot.forceTerminal
        });
        modalRoot.closeRequested();
    }

    function applyDefaultOnly() {
        if (!modalRoot.canSetDefault || !modalRoot.selectedApp) return;
        const mime = String(modalRoot.fileInfo.mimeType || "");
        const targetPath = String((modalRoot.fileInfo && modalRoot.fileInfo.path) || (modalRoot.targetItem && modalRoot.targetItem.path) || "");
        if (targetPath === "" || mime === "") return;
        modalRoot.setDefaultRequested({
            targetPath: targetPath,
            desktopId: modalRoot.selectedApp.desktopId || "",
            desktopPath: modalRoot.selectedApp.desktopPath || "",
            mimeType: mime
        });
        modalRoot.defaultSavedBanner = "Default for " + mime + " set to " + (modalRoot.selectedApp.name || "");
        bannerTimer.restart();
    }

    onVisibleChanged: {
        if (visible) {
            modalRoot.resetForOpen();
        }
    }

    onOpenWithDataChanged: {
        modalRoot.selectedIndex = 0;
        if (modalRoot.recommendedApps.length === 0 && modalRoot.allApps.length > 0 && modalRoot.scopeMode === "recommended") {
            modalRoot.scopeMode = "all";
        }
    }

    onSearchQueryChanged: {
        modalRoot.selectedIndex = 0;
    }

    onScopeModeChanged: {
        modalRoot.selectedIndex = 0;
        if (modalRoot.scopeMode === "custom") {
            Qt.callLater(function() { customCmdInput.forceActiveFocus(); });
        } else {
            Qt.callLater(function() { searchInput.forceActiveFocus(); });
        }
    }

    variant: "popup"
    radius: 20
    width: 540
    height: Math.min(620, Math.max(460, modalRoot.maxModalHeight))
    z: 97

    SequentialAnimation {
        id: pulseAnim
        NumberAnimation { target: modalRoot; property: "scale"; to: 1.018; duration: 75; easing.type: Easing.OutQuad }
        NumberAnimation { target: modalRoot; property: "scale"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
    }

    Timer {
        id: bannerTimer
        interval: 2800
        repeat: false
        onTriggered: modalRoot.defaultSavedBanner = ""
    }

    Process {
        id: browseProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const picked = (text || "").trim();
                if (picked !== "") {
                    modalRoot.scopeMode = "custom";
                    modalRoot.customCommand = picked;
                }
            }
        }
    }

    // Intercept mouse clicks on the dialog itself so backdrop doesn't close it
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: function(mouse) { mouse.accepted = true; }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        // 1. macOS Window Title Bar (Traffic Lights + Centered Title + Options Toggle)
        Item {
            Layout.fillWidth: true
            implicitHeight: 24

            // macOS-style window dots (Red active close, Amber/Green subtle sheet indicators)
            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7

                HoverHandler { id: dotsHover }

                Rectangle {
                    width: 12
                    height: 12
                    radius: 6
                    color: "#FF5F56"
                    border.width: 1
                    border.color: "#22000000"

                    Text {
                        anchors.centerIn: parent
                        visible: dotsHover.hovered
                        text: "×"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: "#4a0000"
                    }

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -3
                        cursorShape: Qt.PointingHandCursor
                        onClicked: modalRoot.closeRequested()
                    }
                }

                Rectangle {
                    width: 12
                    height: 12
                    radius: 6
                    color: Qt.rgba(1, 1, 1, 0.16)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.10)
                }

                Rectangle {
                    width: 12
                    height: 12
                    radius: 6
                    color: Qt.rgba(1, 1, 1, 0.16)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.10)
                }
            }

            Text {
                anchors.centerIn: parent
                text: "Choose Application"
                font.family: Tokens.fontSans
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: Tokens.text
            }

            StyledRect {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: optLblRow.implicitWidth + 16
                implicitHeight: 24
                radius: 8
                variant: modalRoot.optionsExpanded ? "focus" : "pill"
                hovered: optHdrMouse.containsMouse

                RowLayout {
                    id: optLblRow
                    anchors.centerIn: parent
                    spacing: 4

                    MonoIcon {
                        name: "sliders"
                        size: 11
                        color: modalRoot.optionsExpanded ? Tokens.accentText : Tokens.subtext1
                    }

                    Text {
                        text: modalRoot.optionsExpanded ? "Hide Options" : "Options"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: modalRoot.optionsExpanded ? Tokens.accentText : Tokens.subtext1
                    }
                }

                MouseArea {
                    id: optHdrMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: modalRoot.optionsExpanded = !modalRoot.optionsExpanded
                }
            }
        }

        // 2. Target File / App Header Card
        StyledRect {
            variant: "recessed"
            radius: 14
            Layout.fillWidth: true
            implicitHeight: targetRow.implicitHeight + 18

            RowLayout {
                id: targetRow
                anchors.fill: parent
                anchors.margins: 10
                spacing: 12

                // Target Item Icon
                Item {
                    Layout.preferredWidth: 42
                    Layout.preferredHeight: 42

                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        clip: true
                        visible: !!(modalRoot.targetItem && modalRoot.targetItem.isImage)
                        color: Tokens.crust
                        border.width: 1
                        border.color: Tokens.rimHighlight

                        Image {
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: 96
                            sourceSize.height: 96
                            source: (modalRoot.targetItem && modalRoot.targetItem.isImage) ? ("file://" + modalRoot.targetItem.path) : ""
                        }
                    }

                    Image {
                        anchors.centerIn: parent
                        width: 38
                        height: 38
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        visible: !(modalRoot.targetItem && modalRoot.targetItem.isImage)
                                 && !!(modalRoot.targetItem && modalRoot.targetItem.iconPath && String(modalRoot.targetItem.iconPath).startsWith("/"))
                        source: (modalRoot.targetItem && modalRoot.targetItem.iconPath && String(modalRoot.targetItem.iconPath).startsWith("/"))
                                ? ("file://" + modalRoot.targetItem.iconPath)
                                : ""
                    }

                    IconImage {
                        id: targetThemedIcon
                        anchors.centerIn: parent
                        implicitSize: 38
                        asynchronous: false
                        readonly property string resolvedIcon: modalRoot.resolveTargetThemeIcon()
                        visible: !(modalRoot.targetItem && modalRoot.targetItem.isImage)
                                 && !(modalRoot.targetItem && modalRoot.targetItem.iconPath && String(modalRoot.targetItem.iconPath).startsWith("/"))
                                 && targetThemedIcon.resolvedIcon !== ""
                        source: targetThemedIcon.resolvedIcon
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        color: modalRoot.rgbaTint(Tokens.accentBlue, 0.16)
                        border.width: 1
                        border.color: modalRoot.rgbaTint(Tokens.accentBlue, 0.32)
                        visible: !(modalRoot.targetItem && modalRoot.targetItem.isImage)
                                 && !(modalRoot.targetItem && modalRoot.targetItem.iconPath && String(modalRoot.targetItem.iconPath).startsWith("/"))
                                 && (!targetThemedIcon.visible || targetThemedIcon.status === Image.Null)

                        MonoIcon {
                            anchors.centerIn: parent
                            name: (modalRoot.targetItem && modalRoot.targetItem.iconName)
                                  ? modalRoot.targetItem.iconName
                                  : ((modalRoot.fileInfo && modalRoot.fileInfo.isDir) ? "folder" : "window")
                            size: 20
                            color: Tokens.accentBlue
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: {
                            const nm = (modalRoot.fileInfo && modalRoot.fileInfo.displayName)
                                       || (modalRoot.targetItem && (modalRoot.targetItem.displayName || modalRoot.targetItem.name))
                                       || "Item";
                            return "Choose an application to open “" + nm + "”";
                        }
                        font.family: Tokens.fontSans
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: Tokens.text
                        elide: Text.ElideMiddle
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            implicitWidth: kindTxt.implicitWidth + 12
                            implicitHeight: 19
                            radius: 6
                            color: Qt.rgba(1, 1, 1, 0.08)

                            Text {
                                id: kindTxt
                                anchors.centerIn: parent
                                text: (modalRoot.fileInfo && modalRoot.fileInfo.kindLabel)
                                      || (modalRoot.targetItem && modalRoot.targetItem.kindLabel)
                                      || "File"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                color: Tokens.subtext1
                            }
                        }

                        Rectangle {
                            visible: !!(modalRoot.fileInfo && modalRoot.fileInfo.mimeType)
                            implicitWidth: mimeTxt.implicitWidth + 12
                            implicitHeight: 19
                            radius: 6
                            color: Qt.rgba(1, 1, 1, 0.06)

                            Text {
                                id: mimeTxt
                                anchors.centerIn: parent
                                text: (modalRoot.fileInfo && modalRoot.fileInfo.mimeType) ? modalRoot.fileInfo.mimeType : ""
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext0
                            }
                        }

                        Rectangle {
                            visible: !!(modalRoot.fileInfo && modalRoot.fileInfo.defaultAppName)
                            implicitWidth: defBadgeTxt.implicitWidth + 12
                            implicitHeight: 19
                            radius: 6
                            color: modalRoot.rgbaTint(Tokens.accentBlue, 0.16)
                            border.width: 1
                            border.color: modalRoot.rgbaTint(Tokens.accentBlue, 0.30)

                            Text {
                                id: defBadgeTxt
                                anchors.centerIn: parent
                                text: "Default: " + ((modalRoot.fileInfo && modalRoot.fileInfo.defaultAppName) ? modalRoot.fileInfo.defaultAppName : "")
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                color: Tokens.accentBlue
                            }
                        }
                    }
                }
            }
        }

        // 3. macOS "Enable:" Segmented Filter + Search Input
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: "Enable:"
                font.family: Tokens.fontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: Tokens.subtext0
            }

            StyledRect {
                variant: "recessed"
                radius: 10
                Layout.fillWidth: true
                implicitHeight: 30

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 3
                    spacing: 3

                    Repeater {
                        model: [
                            { id: "recommended", label: "Recommended (" + modalRoot.recommendedApps.length + ")" },
                            { id: "all",         label: "All Applications (" + modalRoot.allApps.length + ")" },
                            { id: "custom",      label: "Custom…" }
                        ]

                        delegate: Rectangle {
                            id: segPill
                            required property var modelData
                            readonly property bool isActive: modalRoot.scopeMode === segPill.modelData.id
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 7
                            color: segPill.isActive
                                   ? modalRoot.rgbaTint(Tokens.accentBlue, 0.24)
                                   : (segMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                            border.width: segPill.isActive ? 1 : 0
                            border.color: modalRoot.rgbaTint(Tokens.accentBlue, 0.45)

                            Text {
                                anchors.centerIn: parent
                                text: segPill.modelData.label
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: segPill.isActive ? Font.DemiBold : Font.Normal
                                color: segPill.isActive ? Tokens.text : Tokens.subtext1
                                elide: Text.ElideRight
                            }

                            MouseArea {
                                id: segMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: modalRoot.scopeMode = segPill.modelData.id
                            }
                        }
                    }
                }
            }
        }

        // Search Bar (shown in Recommended / All Applications modes)
        StyledRect {
            visible: modalRoot.scopeMode !== "custom"
            variant: "recessed"
            radius: 10
            Layout.fillWidth: true
            implicitHeight: 34
            border.width: searchInput.activeFocus ? 1 : 0
            border.color: modalRoot.rgbaTint(Tokens.accentBlue, 0.55)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 8

                MonoIcon {
                    name: "search"
                    size: 13
                    color: searchInput.activeFocus ? Tokens.accentBlue : Tokens.subtext0
                }

                TextInput {
                    id: searchInput
                    Layout.fillWidth: true
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.text
                    selectionColor: Tokens.accentBlue
                    selectedTextColor: Tokens.accentText
                    clip: true
                    text: modalRoot.searchQuery
                    onTextEdited: modalRoot.searchQuery = text

                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: searchInput.text === ""
                        text: modalRoot.scopeMode === "recommended"
                              ? "Filter recommended applications…"
                              : "Search all installed applications…"
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: Tokens.overlay0
                        elide: Text.ElideRight
                    }

                    Keys.onPressed: function(event) {
                        if (event.key === Qt.Key_Down) {
                            if (modalRoot.filteredApps.length > 0) {
                                modalRoot.selectedIndex = Math.min(modalRoot.filteredApps.length - 1, modalRoot.selectedIndex + 1);
                                appListView.positionViewAtIndex(modalRoot.selectedIndex, ListView.Contain);
                            }
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Up) {
                            if (modalRoot.filteredApps.length > 0) {
                                modalRoot.selectedIndex = Math.max(0, modalRoot.selectedIndex - 1);
                                appListView.positionViewAtIndex(modalRoot.selectedIndex, ListView.Contain);
                            }
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            modalRoot.submitOpen();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Escape) {
                            modalRoot.closeRequested();
                            event.accepted = true;
                        }
                    }
                }

                Rectangle {
                    visible: modalRoot.searchQuery !== ""
                    implicitWidth: 18
                    implicitHeight: 18
                    radius: 9
                    color: clrSearchM.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08)

                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        font.pixelSize: 11
                        color: Tokens.subtext1
                    }

                    MouseArea {
                        id: clrSearchM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            modalRoot.searchQuery = "";
                            searchInput.forceActiveFocus();
                        }
                    }
                }
            }
        }

        // 4. Main Content Area: Application List OR Custom Command View
        StyledRect {
            variant: "recessed"
            radius: 14
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Loading Indicator
            ColumnLayout {
                anchors.centerIn: parent
                visible: modalRoot.loading
                spacing: 8

                MonoIcon {
                    Layout.alignment: Qt.AlignHCenter
                    name: "refresh"
                    size: 22
                    color: Tokens.accentBlue
                }

                Text {
                    text: "Scanning applications…"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.subtext0
                }
            }

            // Empty State (Recommended / Search)
            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 48
                visible: !modalRoot.loading && modalRoot.scopeMode !== "custom" && modalRoot.filteredApps.length === 0
                spacing: 8

                MonoIcon {
                    Layout.alignment: Qt.AlignHCenter
                    name: "window"
                    size: 24
                    color: Tokens.overlay0
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: modalRoot.searchQuery !== ""
                          ? ("No applications matching “" + modalRoot.searchQuery + "”")
                          : "No recommended applications registered for this file type."
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                }

                StyledRect {
                    visible: modalRoot.scopeMode === "recommended"
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: showAllTxt.implicitWidth + 24
                    implicitHeight: 28
                    radius: 8
                    variant: "pill"
                    hovered: showAllM.containsMouse

                    Text {
                        id: showAllTxt
                        anchors.centerIn: parent
                        text: "Show All Applications"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: Tokens.accentBlue
                    }

                    MouseArea {
                        id: showAllM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: modalRoot.scopeMode = "all"
                    }
                }
            }

            // Application ListView
            ListView {
                id: appListView
                anchors.fill: parent
                anchors.margins: 6
                visible: !modalRoot.loading && modalRoot.scopeMode !== "custom" && modalRoot.filteredApps.length > 0
                clip: true
                spacing: 3
                model: modalRoot.filteredApps
                currentIndex: modalRoot.selectedIndex
                boundsBehavior: Flickable.StopAtBounds

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                }

                delegate: Rectangle {
                    id: appRow
                    required property int index
                    required property var modelData

                    readonly property bool isSel: modalRoot.selectedIndex === appRow.index
                    readonly property string iconVal: String(appRow.modelData.icon || "")
                    readonly property bool isPathIcon: iconVal.startsWith("/")

                    width: appListView.width - 6
                    height: 52
                    radius: 10
                    color: appRow.isSel
                           ? modalRoot.rgbaTint(Tokens.accentBlue, 0.22)
                           : (rowMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent")
                    border.width: appRow.isSel ? 1 : 0
                    border.color: modalRoot.rgbaTint(Tokens.accentBlue, 0.45)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10

                        // Real Application Icon
                        Item {
                            Layout.preferredWidth: 32
                            Layout.preferredHeight: 32

                            Image {
                                id: fileAppIcon
                                anchors.centerIn: parent
                                width: 30
                                height: 30
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                visible: appRow.isPathIcon
                                source: appRow.isPathIcon ? ("file://" + appRow.iconVal) : ""
                            }

                            IconImage {
                                id: themedAppIcon
                                anchors.centerIn: parent
                                implicitSize: 30
                                asynchronous: false
                                visible: !appRow.isPathIcon && appRow.iconVal !== ""
                                source: (!appRow.isPathIcon && appRow.iconVal !== "")
                                        ? Quickshell.iconPath(appRow.iconVal, "application-x-executable")
                                        : ""
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 8
                                color: modalRoot.rgbaTint(Tokens.accentMauve, 0.18)
                                visible: (appRow.iconVal === "")
                                         || (appRow.isPathIcon && fileAppIcon.status !== Image.Ready)
                                         || (!appRow.isPathIcon && themedAppIcon.status === Image.Null)

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: appRow.modelData.isSidr ? "window" : (appRow.modelData.terminal ? "cpu" : "launcher")
                                    size: 16
                                    color: appRow.modelData.isSidr ? Tokens.accentMauve : Tokens.accentBlue
                                }
                            }
                        }

                        // Name + Badges + Subtitle
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    Layout.maximumWidth: 230
                                    text: appRow.modelData.name || appRow.modelData.desktopId || ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    font.weight: appRow.isSel || appRow.modelData.isDefault ? Font.DemiBold : Font.Medium
                                    color: Tokens.text
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    visible: !!appRow.modelData.isDefault
                                    implicitWidth: defPillTxt.implicitWidth + 10
                                    implicitHeight: 16
                                    radius: 5
                                    color: modalRoot.rgbaTint(Tokens.accentBlue, 0.22)
                                    border.width: 1
                                    border.color: modalRoot.rgbaTint(Tokens.accentBlue, 0.40)

                                    Text {
                                        id: defPillTxt
                                        anchors.centerIn: parent
                                        text: "Default"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 9
                                        font.weight: Font.DemiBold
                                        color: Tokens.accentBlue
                                    }
                                }

                                Rectangle {
                                    visible: modalRoot.scopeMode === "all" && !!appRow.modelData.recommended && !appRow.modelData.isDefault
                                    implicitWidth: recPillTxt.implicitWidth + 10
                                    implicitHeight: 16
                                    radius: 5
                                    color: modalRoot.rgbaTint(Tokens.teal, 0.16)

                                    Text {
                                        id: recPillTxt
                                        anchors.centerIn: parent
                                        text: "Recommended"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 9
                                        font.weight: Font.Medium
                                        color: Tokens.teal
                                    }
                                }

                                Rectangle {
                                    visible: !!appRow.modelData.terminal
                                    implicitWidth: cliPillTxt.implicitWidth + 8
                                    implicitHeight: 16
                                    radius: 5
                                    color: modalRoot.rgbaTint(Tokens.peach, 0.16)

                                    Text {
                                        id: cliPillTxt
                                        anchors.centerIn: parent
                                        text: "CLI"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 9
                                        color: Tokens.peach
                                    }
                                }

                                Rectangle {
                                    visible: !!appRow.modelData.isSidr
                                    implicitWidth: sidrPillTxt.implicitWidth + 8
                                    implicitHeight: 16
                                    radius: 5
                                    color: modalRoot.rgbaTint(Tokens.accentMauve, 0.18)

                                    Text {
                                        id: sidrPillTxt
                                        anchors.centerIn: parent
                                        text: "Sidr"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 9
                                        font.weight: Font.Medium
                                        color: Tokens.accentMauve
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: {
                                    const desc = appRow.modelData.genericName || appRow.modelData.comment || "";
                                    const did = String(appRow.modelData.desktopId || "").replace(/\.desktop$/, "");
                                    if (desc !== "" && !did.startsWith("__")) return desc + " · " + did;
                                    if (desc !== "") return desc;
                                    return did;
                                }
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: appRow.isSel ? Tokens.subtext1 : Tokens.subtext0
                                elide: Text.ElideRight
                            }
                        }

                        Text {
                            visible: appRow.isSel
                            text: "↵"
                            font.family: Tokens.fontMono
                            font.pixelSize: 12
                            color: Tokens.accentBlue
                        }
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            modalRoot.selectedIndex = appRow.index;
                            searchInput.forceActiveFocus();
                        }
                        onDoubleClicked: {
                            modalRoot.selectedIndex = appRow.index;
                            modalRoot.submitOpen();
                        }
                    }
                }
            }

            // Custom Command / Executable Picker Mode
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                visible: !modalRoot.loading && modalRoot.scopeMode === "custom"
                spacing: 12

                Text {
                    Layout.fillWidth: true
                    text: "Run a custom application, binary, or command"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    StyledRect {
                        variant: "pill"
                        radius: 10
                        Layout.fillWidth: true
                        implicitHeight: 36
                        border.width: customCmdInput.activeFocus ? 1 : 1
                        border.color: customCmdInput.activeFocus ? modalRoot.rgbaTint(Tokens.accentBlue, 0.65) : Tokens.rimHighlight

                        TextInput {
                            id: customCmdInput
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            font.family: Tokens.fontMono
                            font.pixelSize: 12
                            color: Tokens.text
                            selectionColor: Tokens.accentBlue
                            selectedTextColor: Tokens.accentText
                            clip: true
                            text: modalRoot.customCommand
                            onTextEdited: modalRoot.customCommand = text

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: customCmdInput.text === ""
                                text: "e.g. nvim, code --wait %f, or /usr/bin/my-app"
                                font.family: Tokens.fontMono
                                font.pixelSize: 11
                                color: Tokens.overlay0
                                elide: Text.ElideRight
                            }

                            Keys.onReturnPressed: modalRoot.submitOpen()
                            Keys.onEnterPressed: modalRoot.submitOpen()
                            Keys.onEscapePressed: modalRoot.closeRequested()
                        }
                    }

                    StyledRect {
                        implicitWidth: browseCustomLbl.implicitWidth + 20
                        implicitHeight: 36
                        radius: 10
                        variant: "pill"
                        hovered: browseCustomM.containsMouse

                        Text {
                            id: browseCustomLbl
                            anchors.centerIn: parent
                            text: "Browse…"
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: Tokens.text
                        }

                        MouseArea {
                            id: browseCustomM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                browseProc.command = ["kdialog", "--title", "Choose Application Executable", "--getopenfilename", "/usr/bin"];
                                browseProc.running = false;
                                browseProc.running = true;
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: "The target file path is appended automatically unless %f or %u is present in the command."
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                }

                // Quick-fill helper chips
                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: ["code", "nvim", "kitty", "dolphin", "hybrid-run"]

                        delegate: StyledRect {
                            id: chipBtn
                            required property string modelData
                            implicitWidth: chipTxt.implicitWidth + 16
                            implicitHeight: 24
                            radius: 7
                            variant: "pill"
                            hovered: chipM.containsMouse

                            Text {
                                id: chipTxt
                                anchors.centerIn: parent
                                text: chipBtn.modelData
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext1
                            }

                            MouseArea {
                                id: chipM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    modalRoot.customCommand = chipBtn.modelData;
                                    if (chipBtn.modelData === "nvim") modalRoot.forceTerminal = true;
                                    customCmdInput.forceActiveFocus();
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }
        }

        // 5. macOS "Always Open With" Checkbox Row
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            // macOS Checkbox
            RowLayout {
                spacing: 8
                opacity: modalRoot.canSetDefault ? 1.0 : 0.45

                Rectangle {
                    implicitWidth: 16
                    implicitHeight: 16
                    radius: 4
                    color: (modalRoot.alwaysOpenWith && modalRoot.canSetDefault)
                           ? Tokens.accentBlue
                           : Qt.rgba(1, 1, 1, 0.08)
                    border.width: 1
                    border.color: (modalRoot.alwaysOpenWith && modalRoot.canSetDefault)
                                  ? Tokens.accentBlue
                                  : Qt.rgba(1, 1, 1, 0.28)

                    Text {
                        anchors.centerIn: parent
                        visible: modalRoot.alwaysOpenWith && modalRoot.canSetDefault
                        text: "✓"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Bold
                        color: "#FFFFFF"
                    }

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        enabled: modalRoot.canSetDefault
                        cursorShape: modalRoot.canSetDefault ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: modalRoot.alwaysOpenWith = !modalRoot.alwaysOpenWith
                    }
                }

                ColumnLayout {
                    spacing: 0

                    Text {
                        text: "Always Open With"
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        color: Tokens.text

                        MouseArea {
                            anchors.fill: parent
                            enabled: modalRoot.canSetDefault
                            cursorShape: modalRoot.canSetDefault ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: modalRoot.alwaysOpenWith = !modalRoot.alwaysOpenWith
                        }
                    }

                    Text {
                        text: {
                            const mime = String(modalRoot.fileInfo.mimeType || "");
                            if (modalRoot.scopeMode === "custom") return "Not available for custom commands";
                            if (!modalRoot.canSetDefault) return "Built-in launcher action (default unchanged)";
                            const nm = modalRoot.selectedApp ? modalRoot.selectedApp.name : "selected app";
                            return "Set " + nm + " as default for all " + mime + " files";
                        }
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: Tokens.subtext0
                        elide: Text.ElideRight
                        Layout.maximumWidth: 340
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Feedback toast if "Set Default Only" clicked
            Text {
                visible: modalRoot.defaultSavedBanner !== ""
                text: "✓ Default updated"
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.Medium
                color: Tokens.green
            }
        }

        // 6. Collapsible macOS "Options" Drawer (Terminal override, Command inspection, Set Default Only)
        StyledRect {
            visible: modalRoot.optionsExpanded
            variant: "recessed"
            radius: 12
            Layout.fillWidth: true
            implicitHeight: optDrawerCol.implicitHeight + 16

            ColumnLayout {
                id: optDrawerCol
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    // Open in Terminal checkbox
                    RowLayout {
                        spacing: 7

                        Rectangle {
                            implicitWidth: 15
                            implicitHeight: 15
                            radius: 4
                            color: modalRoot.forceTerminal ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.08)
                            border.width: 1
                            border.color: modalRoot.forceTerminal ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.28)

                            Text {
                                anchors.centerIn: parent
                                visible: modalRoot.forceTerminal
                                text: "✓"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                color: "#FFFFFF"
                            }

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: modalRoot.forceTerminal = !modalRoot.forceTerminal
                            }
                        }

                        Text {
                            text: "Run inside Terminal (kitty)"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.text

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: modalRoot.forceTerminal = !modalRoot.forceTerminal
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // macOS Get Info style "Change All…" / "Set Default Only"
                    StyledRect {
                        visible: modalRoot.canSetDefault
                        implicitWidth: setDefTxt.implicitWidth + 16
                        implicitHeight: 24
                        radius: 7
                        variant: "pill"
                        hovered: setDefM.containsMouse

                        Text {
                            id: setDefTxt
                            anchors.centerIn: parent
                            text: "Set as Default Only"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Tokens.accentBlue
                        }

                        MouseArea {
                            id: setDefM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: modalRoot.applyDefaultOnly()
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: modalRoot.scopeMode !== "custom" && modalRoot.selectedApp !== null
                    text: {
                        const a = modalRoot.selectedApp;
                        if (!a) return "";
                        return (a.desktopId || "") + (a.exec ? ("  ·  " + a.exec) : "");
                    }
                    font.family: Tokens.fontMono
                    font.pixelSize: 10
                    color: Tokens.subtext0
                    elide: Text.ElideMiddle
                }
            }
        }

        // 7. Bottom Footer Buttons (Browse…, Cancel, Open)
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            StyledRect {
                implicitWidth: browseFootLbl.implicitWidth + 20
                implicitHeight: 32
                radius: 9
                variant: "pill"
                hovered: browseFootM.containsMouse

                Text {
                    id: browseFootLbl
                    anchors.centerIn: parent
                    text: "Browse…"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: Tokens.text
                }

                MouseArea {
                    id: browseFootM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        browseProc.command = ["kdialog", "--title", "Choose Application Executable", "--getopenfilename", "/usr/bin"];
                        browseProc.running = false;
                        browseProc.running = true;
                    }
                }
            }

            Item { Layout.fillWidth: true }

            StyledRect {
                implicitWidth: 88
                implicitHeight: 32
                radius: 9
                variant: "pill"
                hovered: cancelM.containsMouse

                Text {
                    anchors.centerIn: parent
                    text: "Cancel"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: Tokens.text
                }

                MouseArea {
                    id: cancelM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: modalRoot.closeRequested()
                }
            }

            Rectangle {
                implicitWidth: 104
                implicitHeight: 32
                radius: 9
                opacity: modalRoot.canOpen ? 1.0 : 0.45
                color: openBtnM.containsMouse && modalRoot.canOpen
                       ? Qt.rgba(0.27, 0.56, 1.0, 0.95)
                       : Qt.rgba(0.231, 0.510, 0.965, 0.88)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.22)

                Text {
                    anchors.centerIn: parent
                    text: modalRoot.alwaysOpenWith && modalRoot.canSetDefault ? "Open & Save" : "Open"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: "#FFFFFF"
                }

                MouseArea {
                    id: openBtnM
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: modalRoot.canOpen
                    cursorShape: modalRoot.canOpen ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: modalRoot.submitOpen()
                }
            }
        }
    }
}
