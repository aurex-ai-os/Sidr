pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../themes"
import "../dock"

// Full 9-tab Sidr AI Companion Control Panel in Sidr Tokens frosted glass with single Mochi avatar
PanelWindow {
    id: panelWin

    property var configStore: null
    property bool open: false
    property string activeTab: "home" // home|memory|abilities|model|appearance|speaking|listening|shortcuts|general
    property string sidrBin: Tokens.repoRoot + "/scripts/sidr"
    property string statusMsg: ""
    property string daemonState: "unknown"
    property var memoriesList: []
    property string doctorOutput: ""

    signal requestAskBar()
    signal requestSidebar()
    signal requestPenLasso()
    signal requestOnboarding()

    visible: open
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-companion-panel"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    onOpenChanged: {
        if (open) {
            refreshDaemonStatus();
            if (activeTab === "memory") refreshMemories();
        }
    }

    onActiveTabChanged: {
        if (!open) return;
        if (activeTab === "memory") refreshMemories();
        if (activeTab === "general") runDoctorCheck();
    }

    Process {
        id: cmdProc
        property string mode: ""
        property string buf: ""
        stdout: SplitParser {
            onRead: function(line) { cmdProc.buf += line + "\n"; }
        }
        onExited: function(code) {
            const raw = cmdProc.buf.trim();
            cmdProc.buf = "";
            panelWin.statusMsg = raw !== "" ? raw.slice(0, 140) : ("Done (exit " + code + ")");
        }
    }

    Process {
        id: daemonStatusProc
        property string buf: ""
        stdout: SplitParser {
            onRead: function(line) { daemonStatusProc.buf += line + "\n"; }
        }
        onExited: function(_code) {
            const raw = daemonStatusProc.buf.trim();
            daemonStatusProc.buf = "";
            try {
                const obj = JSON.parse(raw);
                panelWin.daemonState = obj.running ? ("running (pid " + obj.pid + ")") : "stopped (0-RAM idle)";
            } catch (e) { panelWin.daemonState = "stopped"; }
        }
    }

    Process {
        id: memoriesProc
        property string buf: ""
        stdout: SplitParser {
            onRead: function(line) { memoriesProc.buf += line + "\n"; }
        }
        onExited: function(_code) {
            const raw = memoriesProc.buf.trim();
            memoriesProc.buf = "";
            try {
                const obj = JSON.parse(raw);
                panelWin.memoriesList = Array.isArray(obj.memories) ? obj.memories : [];
            } catch (e) { panelWin.memoriesList = []; }
        }
    }

    Process {
        id: doctorProc
        property string buf: ""
        stdout: SplitParser {
            onRead: function(line) { doctorProc.buf += line + "\n"; }
        }
        onExited: function(code) {
            const raw = doctorProc.buf.trim();
            doctorProc.buf = "";
            panelWin.doctorOutput = raw || ("Doctor exit code: " + code);
        }
    }

    Process {
        id: secretSaveProc
        property string pendingSecret: ""
        property string outBuf: ""
        stdinEnabled: true
        running: false
        onRunningChanged: {
            if (secretSaveProc.running && secretSaveProc.pendingSecret !== "") {
                const val = secretSaveProc.pendingSecret;
                secretSaveProc.pendingSecret = "";
                secretSaveProc.write(val + "\n");
            }
        }
        stdout: SplitParser {
            onRead: function(line) { secretSaveProc.outBuf += line + "\n"; }
        }
        onExited: function(code) {
            const raw = secretSaveProc.outBuf.trim();
            secretSaveProc.outBuf = "";
            try {
                const obj = JSON.parse(raw || "{}");
                if (obj.ok) {
                    panelWin.statusMsg = "Saved " + (obj.key || "key") + " (" + (obj.backend || "ok") + ")";
                } else {
                    panelWin.statusMsg = obj.error || ("Save failed (exit " + code + ")");
                }
            } catch (e) {
                panelWin.statusMsg = raw !== "" ? raw.slice(0, 140) : ("Done (exit " + code + ")");
            }
        }
    }

    function runAction(args, modeName) {
        cmdProc.mode = modeName || "action";
        cmdProc.buf = "";
        cmdProc.command = args;
        cmdProc.running = false;
        cmdProc.running = true;
    }

    function refreshDaemonStatus() {
        daemonStatusProc.buf = "";
        daemonStatusProc.command = [panelWin.sidrBin, "daemon", "status"];
        daemonStatusProc.running = false;
        daemonStatusProc.running = true;
    }

    function refreshMemories() {
        memoriesProc.buf = "";
        memoriesProc.command = [panelWin.sidrBin, "memory", "list", "--limit", "30"];
        memoriesProc.running = false;
        memoriesProc.running = true;
    }

    function runDoctorCheck() {
        doctorProc.buf = "";
        doctorProc.command = [panelWin.sidrBin, "doctor", "--pretty"];
        doctorProc.running = false;
        doctorProc.running = true;
    }

    // Backdrop dismiss
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(Tokens.crust.r, Tokens.crust.g, Tokens.crust.b, 0.45)
        MouseArea {
            anchors.fill: parent
            onClicked: panelWin.open = false
        }
    }

    // Center Frosted Glass Control Panel
    Rectangle {
        anchors.centerIn: parent
        width: Math.min(820, parent.width - 48)
        height: Math.min(560, parent.height - 64)
        radius: 22
        color: Tokens.glassElevated
        border.width: 1
        border.color: Tokens.rimSubtle

        Keys.onEscapePressed: panelWin.open = false

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left Navigation Rail
            Rectangle {
                Layout.preferredWidth: 204
                Layout.fillHeight: true
                radius: 22
                color: Qt.rgba(Tokens.mantle.r, Tokens.mantle.g, Tokens.mantle.b, 0.72)
                border.width: 1
                border.color: Tokens.rimSubtle

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        AiBuddyAvatar {
                            buddySize: 40
                            companionSize: "cursor"
                            stateName: "idle"
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                text: "Sidr AI"
                                font.family: Tokens.fontSans
                                font.pixelSize: 15
                                font.weight: Font.Bold
                                color: Tokens.text
                            }
                            Text {
                                text: "Companion Control"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.subtext0
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Tokens.rimSubtle }

                    Repeater {
                        model: [
                            { id: "home",       label: "Home" },
                            { id: "memory",     label: "Memory & Sync" },
                            { id: "abilities",  label: "Abilities" },
                            { id: "model",      label: "Model & Keys" },
                            { id: "appearance", label: "Appearance" },
                            { id: "speaking",   label: "Speaking" },
                            { id: "listening",  label: "Listening" },
                            { id: "shortcuts",  label: "Shortcuts" },
                            { id: "general",    label: "General & Doctor" }
                        ]
                        delegate: Rectangle {
                            id: navBtn
                            required property var modelData
                            readonly property bool active: panelWin.activeTab === modelData.id
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 9
                            color: active
                                   ? Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.22)
                                   : (navHover.hovered ? Tokens.surface0 : "transparent")
                            border.width: active ? 1 : 0
                            border.color: Tokens.accentMauve

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                Text {
                                    Layout.fillWidth: true
                                    text: navBtn.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    font.weight: navBtn.active ? Font.DemiBold : Font.Normal
                                    color: navBtn.active ? Tokens.mauve : Tokens.text
                                }
                                Rectangle {
                                    visible: navBtn.active
                                    Layout.preferredWidth: 6
                                    Layout.preferredHeight: 6
                                    radius: 3
                                    color: Tokens.mauve
                                }
                            }

                            HoverHandler { id: navHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panelWin.activeTab = navBtn.modelData.id
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    Text {
                        visible: panelWin.statusMsg !== ""
                        Layout.fillWidth: true
                        text: panelWin.statusMsg
                        font.family: Tokens.fontMono
                        font.pixelSize: 9
                        color: Tokens.teal
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // Right Content Area
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: 18
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: panelWin.activeTab === "home" ? "Home & Live Runtime"
                            : (panelWin.activeTab === "memory" ? "Persistent Memory & Encrypted Sync"
                            : (panelWin.activeTab === "abilities" ? "Abilities & Screen Co-Pilot"
                            : (panelWin.activeTab === "model" ? "Provider Routing & API Keys"
                            : (panelWin.activeTab === "appearance" ? "Mochi Stage & Notch Style"
                            : (panelWin.activeTab === "speaking" ? "Voice Synthesis & Chime SFX"
                            : (panelWin.activeTab === "listening" ? "Parakeet ONNX STT & Wake Word"
                            : (panelWin.activeTab === "shortcuts" ? "Keyboard & Pointer Shortcuts"
                            : "Diagnostics & Support Bundle")))))))
                        font.family: Tokens.fontSans
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        color: Tokens.text
                    }
                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: Tokens.surface0
                        border.color: Tokens.rimSubtle
                        border.width: 1
                        Text { anchors.centerIn: parent; text: "✕"; font.pixelSize: 12; color: Tokens.text }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panelWin.open = false
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Tokens.rimSubtle }

                // Tab Body Container
                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentHeight: tabBodyCol.implicitHeight
                    clip: true

                    ColumnLayout {
                        id: tabBodyCol
                        width: parent.width
                        spacing: 10

                        // TAB 1: HOME
                        ColumnLayout {
                            visible: panelWin.activeTab === "home"
                            Layout.fillWidth: true
                            spacing: 10

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: homeHeroRow.implicitHeight + 20
                                radius: 14
                                color: Tokens.glassRecessed
                                border.color: Tokens.rimSubtle
                                border.width: 1
                                RowLayout {
                                    id: homeHeroRow
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 12
                                    AiBuddyAvatar { buddySize: 58; companionSize: "compact"; stateName: "idle" }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        Text {
                                            text: "Mochi is ready"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 14
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                        }
                                        Text {
                                            text: "Daemon: " + panelWin.daemonState
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.teal
                                        }
                                    }
                                    Rectangle {
                                        implicitWidth: dToggleTxt.implicitWidth + 16
                                        Layout.preferredHeight: 30
                                        radius: 8
                                        color: Tokens.surface0
                                        border.color: Tokens.mauve
                                        border.width: 1
                                        Text { id: dToggleTxt; anchors.centerIn: parent; text: "Start Daemon"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.mauve }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                panelWin.runAction([panelWin.sidrBin, "daemon", "start"], "action");
                                                Qt.callLater(panelWin.refreshDaemonStatus);
                                            }
                                        }
                                    }
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 8
                                rowSpacing: 8
                                Repeater {
                                    model: [
                                        { title: "Open Cursor Ask Bar", act: "ask" },
                                        { title: "Toggle Game Mode Sidebar", act: "sidebar" },
                                        { title: "Pen Lasso Screen Capture", act: "pen" },
                                        { title: "Launch Onboarding Tour", act: "tour" }
                                    ]
                                    delegate: Rectangle {
                                        id: qTile
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 38
                                        radius: 10
                                        color: Tokens.surface0
                                        border.color: Tokens.rimSubtle
                                        border.width: 1
                                        Text {
                                            anchors.centerIn: parent
                                            text: qTile.modelData.title
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 12
                                            color: Tokens.text
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                panelWin.open = false;
                                                if (qTile.modelData.act === "ask") panelWin.requestAskBar();
                                                else if (qTile.modelData.act === "sidebar") panelWin.requestSidebar();
                                                else if (qTile.modelData.act === "pen") panelWin.requestPenLasso();
                                                else if (qTile.modelData.act === "tour") panelWin.requestOnboarding();
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // TAB 2: MEMORY & SYNC
                        ColumnLayout {
                            visible: panelWin.activeTab === "memory"
                            Layout.fillWidth: true
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    TextInput {
                                        id: memAddInput
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        verticalAlignment: Text.AlignVCenter
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 12
                                        color: Tokens.text
                                        Text {
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            visible: memAddInput.text === ""
                                            text: "Add a persistent memory note..."
                                            color: Tokens.subtext0
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 11
                                        }
                                    }
                                }
                                Rectangle {
                                    implicitWidth: 74
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.mauve
                                    Text { anchors.centerIn: parent; text: "Save"; font.family: Tokens.fontSans; font.pixelSize: 12; font.weight: Font.Bold; color: Tokens.crust }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (memAddInput.text.trim() === "") return;
                                            panelWin.runAction([panelWin.sidrBin, "memory", "add", "--content", memAddInput.text.trim()], "action");
                                            memAddInput.text = "";
                                            Qt.callLater(panelWin.refreshMemories);
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    TextInput {
                                        id: syncPassInput
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        echoMode: TextInput.Password
                                        verticalAlignment: Text.AlignVCenter
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        color: Tokens.text
                                        Text {
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            visible: syncPassInput.text === ""
                                            text: "Sync passphrase (min 4 chars)..."
                                            color: Tokens.subtext0
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 11
                                        }
                                    }
                                }
                                Rectangle {
                                    implicitWidth: 96
                                    Layout.preferredHeight: 32
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.teal
                                    border.width: 1
                                    Text { anchors.centerIn: parent; text: "Export Sync"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.teal }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (syncPassInput.text.length < 4) { panelWin.statusMsg = "Passphrase >= 4 chars required"; return; }
                                            panelWin.runAction([panelWin.sidrBin, "memory", "sync", "export", "--passphrase", syncPassInput.text], "action");
                                        }
                                    }
                                }
                                Rectangle {
                                    implicitWidth: 96
                                    Layout.preferredHeight: 32
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.green
                                    border.width: 1
                                    Text { anchors.centerIn: parent; text: "Import Sync"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.green }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (syncPassInput.text.length < 4) { panelWin.statusMsg = "Passphrase >= 4 chars required"; return; }
                                            panelWin.runAction([panelWin.sidrBin, "memory", "sync", "import", "--passphrase", syncPassInput.text], "action");
                                        }
                                    }
                                }
                            }

                            Repeater {
                                model: panelWin.memoriesList
                                delegate: Rectangle {
                                    id: memRow
                                    required property var modelData
                                    Layout.fillWidth: true
                                    implicitHeight: memTxt.implicitHeight + 12
                                    radius: 8
                                    color: Tokens.glassRecessed
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    Text {
                                        id: memTxt
                                        anchors.fill: parent
                                        anchors.margins: 6
                                        text: "[" + String(memRow.modelData.category || "fact") + "] " + String(memRow.modelData.content || "")
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: Tokens.text
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }

                        // TAB 3: ABILITIES
                        ColumnLayout {
                            visible: panelWin.activeTab === "abilities"
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: [
                                    { label: "Computer Use (Screen & Window Grounding)", key: "computerUseEnabled" },
                                    { label: "Desktop Input Control (Tier-2 click/type/drag)", key: "computerUseAllowInputControl" },
                                    { label: "Cloud Vision Upload (when Local-Only is off)", key: "computerUseAllowCloudVision" },
                                    { label: "Game Mode 420px Companion Sidebar", key: "aiGameModeSidebar" }
                                ]
                                delegate: Rectangle {
                                    id: abRow
                                    required property var modelData
                                    readonly property bool isOn: panelWin.configStore ? !!panelWin.configStore[modelData.key] : false
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 40
                                    radius: 10
                                    color: Tokens.glassRecessed
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        Text {
                                            Layout.fillWidth: true
                                            text: abRow.modelData.label
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 12
                                            color: Tokens.text
                                        }
                                        Text {
                                            text: abRow.isOn ? "ON" : "OFF"
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 11
                                            font.weight: Font.Bold
                                            color: abRow.isOn ? Tokens.green : Tokens.overlay0
                                        }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (panelWin.configStore) {
                                                panelWin.configStore[abRow.modelData.key] = !abRow.isOn;
                                                panelWin.configStore.saveConfig();
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // TAB 4: MODEL & KEYS
                        ColumnLayout {
                            visible: panelWin.activeTab === "model"
                            Layout.fillWidth: true
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Repeater {
                                    model: ["auto", "omniroute", "ollama", "gemini", "anthropic", "openai"]
                                    delegate: Rectangle {
                                        id: pvChip
                                        required property string modelData
                                        readonly property bool sel: panelWin.configStore && panelWin.configStore.aiProvider === modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 30
                                        radius: 8
                                        color: sel ? Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.25) : Tokens.surface0
                                        border.width: 1
                                        border.color: sel ? Tokens.mauve : Tokens.rimSubtle
                                        Text { anchors.centerIn: parent; text: pvChip.modelData; font.family: Tokens.fontMono; font.pixelSize: 10; color: pvChip.sel ? Tokens.mauve : Tokens.text }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: if (panelWin.configStore) { panelWin.configStore.aiProvider = pvChip.modelData; panelWin.configStore.saveConfig(); }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 40
                                radius: 10
                                color: Tokens.glassRecessed
                                border.color: Tokens.rimSubtle
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    Text { Layout.fillWidth: true; text: "Lite Mode (Cap context budget at 12k tokens)"; font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.text }
                                    Text {
                                        text: (panelWin.configStore && panelWin.configStore.aiLiteMode) ? "ON" : "OFF"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        color: (panelWin.configStore && panelWin.configStore.aiLiteMode) ? Tokens.green : Tokens.overlay0
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (panelWin.configStore) { panelWin.configStore.aiLiteMode = !panelWin.configStore.aiLiteMode; panelWin.configStore.saveConfig(); }
                                }
                            }

                            Text {
                                text: "Store Provider Key in GNOME Keyring (secret-tool)"
                                font.family: Tokens.fontSans
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: Tokens.subtext1
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                property string keyName: "OPENAI_API_KEY"
                                id: keyRow
                                Rectangle {
                                    implicitWidth: 155
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    Text { anchors.centerIn: parent; text: keyRow.keyName; font.family: Tokens.fontMono; font.pixelSize: 10; color: Tokens.mauve }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const opts = ["OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "OPENROUTER_API_KEY"];
                                            const cur = opts.indexOf(keyRow.keyName);
                                            keyRow.keyName = opts[(cur + 1) % opts.length];
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    TextInput {
                                        id: apiKeyInput
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        echoMode: TextInput.Password
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        color: Tokens.text
                                        Text { anchors.fill: parent; visible: apiKeyInput.text === ""; text: "Paste secret key..."; color: Tokens.subtext0; font.family: Tokens.fontSans; font.pixelSize: 11 }
                                    }
                                }
                                Rectangle {
                                    implicitWidth: 94
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.mauve
                                    Text { anchors.centerIn: parent; text: "Save Key"; font.family: Tokens.fontSans; font.pixelSize: 11; font.weight: Font.Bold; color: Tokens.crust }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const val = apiKeyInput.text.trim().replace(/[\r\n]+/g, "");
                                            if (!val) return;
                                            secretSaveProc.outBuf = "";
                                            secretSaveProc.pendingSecret = val;
                                            secretSaveProc.command = [
                                                panelWin.sidrBin,
                                                "secrets",
                                                "set",
                                                "--key",
                                                keyRow.keyName,
                                                "--stdin"
                                            ];
                                            secretSaveProc.running = false;
                                            secretSaveProc.running = true;
                                            apiKeyInput.text = "";
                                        }
                                    }
                                }
                            }
                        }

                        // TAB 5: APPEARANCE
                        ColumnLayout {
                            visible: panelWin.activeTab === "appearance"
                            Layout.fillWidth: true
                            spacing: 10

                            Text { text: "Single Mochi Companion Size"; font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.subtext1 }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Repeater {
                                    model: ["default", "compact", "cursor"]
                                    delegate: Rectangle {
                                        id: szChip
                                        required property string modelData
                                        readonly property bool sel: panelWin.configStore && panelWin.configStore.aiCompanionSize === modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 34
                                        radius: 8
                                        color: sel ? Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.25) : Tokens.surface0
                                        border.width: 1
                                        border.color: sel ? Tokens.mauve : Tokens.rimSubtle
                                        Text { anchors.centerIn: parent; text: szChip.modelData.toUpperCase(); font.family: Tokens.fontMono; font.pixelSize: 11; color: szChip.sel ? Tokens.mauve : Tokens.text }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: if (panelWin.configStore) { panelWin.configStore.aiCompanionSize = szChip.modelData; panelWin.configStore.saveConfig(); }
                                        }
                                    }
                                }
                            }

                            Text { text: "Island Alignment / Notch Style"; font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.subtext1 }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Repeater {
                                    model: ["dock_pill", "top_drop", "top_spread"]
                                    delegate: Rectangle {
                                        id: nsChip
                                        required property string modelData
                                        readonly property bool sel: panelWin.configStore && panelWin.configStore.aiNotchStyle === modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 34
                                        radius: 8
                                        color: sel ? Qt.rgba(Tokens.teal.r, Tokens.teal.g, Tokens.teal.b, 0.22) : Tokens.surface0
                                        border.width: 1
                                        border.color: sel ? Tokens.teal : Tokens.rimSubtle
                                        Text { anchors.centerIn: parent; text: nsChip.modelData; font.family: Tokens.fontMono; font.pixelSize: 11; color: nsChip.sel ? Tokens.teal : Tokens.text }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: if (panelWin.configStore) { panelWin.configStore.aiNotchStyle = nsChip.modelData; panelWin.configStore.saveConfig(); }
                                        }
                                    }
                                }
                            }
                        }

                        // TAB 6: SPEAKING
                        ColumnLayout {
                            visible: panelWin.activeTab === "speaking"
                            Layout.fillWidth: true
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    TextInput {
                                        id: ttsTestInput
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        text: "Sidr voice check online."
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 12
                                        color: Tokens.text
                                    }
                                }
                                Rectangle {
                                    implicitWidth: 90
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.mauve
                                    Text { anchors.centerIn: parent; text: "Speak"; font.family: Tokens.fontSans; font.pixelSize: 12; font.weight: Font.Bold; color: Tokens.crust }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panelWin.runAction([panelWin.sidrBin, "voice", "say", "--text", ttsTestInput.text], "action")
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 40
                                radius: 10
                                color: Tokens.glassRecessed
                                border.color: Tokens.rimSubtle
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    Text { Layout.fillWidth: true; text: "Procedural Voice Chime SFX"; font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.text }
                                    Text {
                                        text: (panelWin.configStore && panelWin.configStore.voiceSfxEnabled) ? "ON" : "OFF"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        color: (panelWin.configStore && panelWin.configStore.voiceSfxEnabled) ? Tokens.green : Tokens.overlay0
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (panelWin.configStore) { panelWin.configStore.voiceSfxEnabled = !panelWin.configStore.voiceSfxEnabled; panelWin.configStore.saveConfig(); }
                                }
                            }
                        }

                        // TAB 7: LISTENING
                        ColumnLayout {
                            visible: panelWin.activeTab === "listening"
                            Layout.fillWidth: true
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 36
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.teal
                                    border.width: 1
                                    Text { anchors.centerIn: parent; text: "Download Parakeet TDT int8 ONNX Model"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.teal }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panelWin.runAction([panelWin.sidrBin, "voice", "download-model"], "action")
                                    }
                                }
                                Rectangle {
                                    implicitWidth: 115
                                    Layout.preferredHeight: 36
                                    radius: 8
                                    color: Tokens.mauve
                                    Text { anchors.centerIn: parent; text: "Push-to-Talk"; font.family: Tokens.fontSans; font.pixelSize: 11; font.weight: Font.Bold; color: Tokens.crust }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panelWin.runAction([panelWin.sidrBin, "voice", "ptt"], "action")
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 40
                                radius: 10
                                color: Tokens.glassRecessed
                                border.color: Tokens.rimSubtle
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    Text { Layout.fillWidth: true; text: "Use Parakeet ONNX as Default STT Backend"; font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.text }
                                    Text {
                                        text: (panelWin.configStore && panelWin.configStore.voiceSttBackend === "parakeet") ? "ACTIVE" : "AUTO"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        color: Tokens.mauve
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (panelWin.configStore) {
                                        panelWin.configStore.voiceSttBackend = (panelWin.configStore.voiceSttBackend === "parakeet") ? "auto" : "parakeet";
                                        panelWin.configStore.saveConfig();
                                    }
                                }
                            }
                        }

                        // TAB 8: SHORTCUTS
                        ColumnLayout {
                            visible: panelWin.activeTab === "shortcuts"
                            Layout.fillWidth: true
                            spacing: 6
                            Repeater {
                                model: [
                                    { key: "Super + A", desc: "Toggle Dock AI Island" },
                                    { key: "Super + Ctrl + A", desc: "Toggle Cursor Ask Bar" },
                                    { key: "Super + Alt + A", desc: "Open Sidr Companion Control Panel" },
                                    { key: "Super + Shift + G", desc: "Toggle 420px Game Mode Sidebar" },
                                    { key: "Super + Ctrl + D", desc: "Pen / Lasso Screen OCR Capture" },
                                    { key: "Middle-click Mochi", desc: "Push-to-Talk Voice Turn" },
                                    { key: "Right-click Mochi", desc: "Open Game Mode Sidebar" }
                                ]
                                delegate: Rectangle {
                                    id: scRow
                                    required property var modelData
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.glassRecessed
                                    border.color: Tokens.rimSubtle
                                    border.width: 1
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        Text { text: scRow.modelData.desc; Layout.fillWidth: true; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.text }
                                        Text { text: scRow.modelData.key; font.family: Tokens.fontMono; font.pixelSize: 10; font.weight: Font.Bold; color: Tokens.mauve }
                                    }
                                }
                            }
                        }

                        // TAB 9: GENERAL & DOCTOR
                        ColumnLayout {
                            visible: panelWin.activeTab === "general"
                            Layout.fillWidth: true
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.mauve
                                    border.width: 1
                                    Text { anchors.centerIn: parent; text: "Run Runtime Doctor"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.mauve }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: panelWin.runDoctorCheck() }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 8
                                    color: Tokens.surface0
                                    border.color: Tokens.teal
                                    border.width: 1
                                    Text { anchors.centerIn: parent; text: "Export Redacted Support Bundle"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.teal }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panelWin.runAction([panelWin.sidrBin, "doctor", "--bundle"], "action")
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 260
                                radius: 10
                                color: Tokens.glassRecessed
                                border.color: Tokens.rimSubtle
                                border.width: 1
                                clip: true
                                TextEdit {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.WrapAnywhere
                                    text: panelWin.doctorOutput !== "" ? panelWin.doctorOutput : "Click 'Run Runtime Doctor' to inspect config, DBs, and subsystems."
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    color: Tokens.subtext1
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
