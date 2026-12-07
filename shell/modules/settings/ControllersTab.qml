pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../themes"
import "../../components"
import "./components"

ColumnLayout {
    id: root

    property bool tabVisible: false
    property bool busy: false
    property string statusMsg: ""
    property bool statusIsError: false

    property bool daemonRunning: false
    property int daemonPid: 0
    property bool libevdevAvailable: true
    property bool uinputWritable: true
    property var devices: []
    property var presets: []
    property var actions: []
    property var logicalInputs: [
        "A", "B", "X", "Y",
        "LB", "RB", "LT", "RT",
        "Back", "Start", "Guide",
        "L3", "R3",
        "DPadUp", "DPadDown", "DPadLeft", "DPadRight"
    ]
    property var cfg: ({
        enabled: true,
        exclusive_grab: true,
        rumble_passthrough: true,
        active_preset: "auto",
        stick_mode: "gamepad",
        left_deadzone: 0.08,
        right_deadzone: 0.08,
        trigger_threshold: 0.05,
        response_curve: "linear",
        hair_triggers: false,
        swap_ab_xy: "auto",
        swap_bumpers_triggers: false,
        invert_left_y: false,
        invert_right_y: false,
        mouse_sensitivity: 1.0,
        per_button_map: ({})
    })
    property string editingLogicalKey: ""
    property var liveState: ({
        connected: false,
        pressed: ({}),
        lx: 0.0,
        ly: 0.0,
        rx: 0.0,
        ry: 0.0,
        lt: 0.0,
        rt: 0.0,
        last_event: ""
    })

    readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || ((Quickshell.env("HOME") || "/home/hell") + "/.cache")) + "/ai-native-shell"
    readonly property string liveJsonPath: root.cacheDir + "/gamepad-live.json"
    readonly property string liveWatchPath: root.cacheDir + "/gamepad-live.watch"
    readonly property string scriptPath: Tokens.repoRoot + "/scripts/sidr-gamepad.py"

    function isKeyLive(logicalKey) {
        return !!(root.liveState && root.liveState.pressed && root.liveState.pressed[logicalKey]);
    }

    function shortTarget(logicalKey) {
        const t = (root.cfg.per_button_map && root.cfg.per_button_map[logicalKey])
                  ? root.cfg.per_button_map[logicalKey]
                  : logicalKey;
        const map = {
            "A": "A", "B": "B", "X": "X", "Y": "Y",
            "LB": "LB", "RB": "RB", "LT": "LT", "RT": "RT",
            "Back": "SEL", "Start": "STR", "Guide": "HOME",
            "L3": "L3", "R3": "R3",
            "DPadUp": "↑", "DPadDown": "↓", "DPadLeft": "←", "DPadRight": "→",
            "KEY_SPACE": "SPC", "KEY_LEFTSHIFT": "SHF", "KEY_LEFTCTRL": "CTL",
            "KEY_E": "E", "KEY_Q": "Q", "KEY_R": "R", "KEY_F": "F",
            "KEY_TAB": "TAB", "KEY_ESC": "ESC", "KEY_T": "T",
            "KEY_F3": "F3", "KEY_F5": "F5", "KEY_1": "1", "KEY_2": "2", "KEY_3": "3", "KEY_4": "4",
            "MOUSE_LEFT": "LMB", "MOUSE_RIGHT": "RMB", "MOUSE_MIDDLE": "MMB",
            "SCROLL_UP": "SC+", "SCROLL_DOWN": "SC-", "DISABLED": "OFF"
        };
        return map[t] || t;
    }

    function touchLiveWatch() {
        if (!liveWatchProc.running) {
            liveWatchProc.running = true;
        }
    }

    function showToast(msg, isErr) {
        root.statusMsg = msg;
        root.statusIsError = !!isErr;
        toastClearTimer.restart();
    }

    function loadStatus() {
        if (statusProc.running) return;
        statusProc.running = true;
    }

    property var _pendingSaveCfg: null
    property string _pendingSaveMsg: ""

    function saveConfigObj(nextCfg, msg) {
        root.cfg = nextCfg;
        saveProc._rawOut = "";
        saveProc._toastMsg = msg || "Controller settings synced live";
        saveProc.command = ["python3", root.scriptPath, "save-config", "--json", JSON.stringify(nextCfg)];
        saveProc.running = false;
        saveProc.running = true;
    }

    function patchConfig(patch, msg, debounce) {
        const nextCfg = Object.assign({}, root.cfg || {});
        const keys = Object.keys(patch || {});
        for (let i = 0; i < keys.length; i++) {
            nextCfg[keys[i]] = patch[keys[i]];
        }
        if (patch.active_preset === undefined && patch.enabled === undefined && patch.exclusive_grab === undefined) {
            nextCfg.active_preset = "custom";
        }
        if (debounce) {
            root.cfg = nextCfg;
            root._pendingSaveCfg = nextCfg;
            root._pendingSaveMsg = msg || "Controller settings synced live";
            saveDebounceTimer.restart();
        } else {
            saveDebounceTimer.stop();
            root.saveConfigObj(nextCfg, msg);
        }
    }

    function applyPreset(presetId) {
        root.busy = true;
        actionProc.command = ["python3", root.scriptPath, "apply-preset", presetId];
        actionProc._toastMsg = "Applied preset & synced live";
        actionProc.running = false;
        actionProc.running = true;
    }

    function resetKeys() {
        root.busy = true;
        actionProc.command = ["python3", root.scriptPath, "reset-keys"];
        actionProc._toastMsg = "Reset all controller keys to default";
        actionProc.running = false;
        actionProc.running = true;
    }

    function restartDaemon() {
        root.busy = true;
        actionProc.command = ["python3", root.scriptPath, "restart-daemon"];
        actionProc._toastMsg = "Controller auto-sync engine restarted";
        actionProc.running = false;
        actionProc.running = true;
    }

    function labelForLogical(keyId) {
        const labels = {
            "A": "A / Cross (Bottom)",
            "B": "B / Circle (Right)",
            "X": "X / Square (Left)",
            "Y": "Y / Triangle (Top)",
            "LB": "LB / L1 (Left Bumper)",
            "RB": "RB / R1 (Right Bumper)",
            "LT": "LT / L2 (Left Trigger)",
            "RT": "RT / R2 (Right Trigger)",
            "Back": "Back / Share / View",
            "Start": "Start / Options / Menu",
            "Guide": "Guide / Xbox / PS",
            "L3": "L3 (Left Stick Press)",
            "R3": "R3 (Right Stick Press)",
            "DPadUp": "D-Pad Up",
            "DPadDown": "D-Pad Down",
            "DPadLeft": "D-Pad Left",
            "DPadRight": "D-Pad Right"
        };
        return labels[keyId] || keyId;
    }

    function labelForTarget(targetId) {
        const list = root.actions || [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === targetId) return list[i].label;
        }
        return targetId || "Default";
    }

    spacing: Tokens.spaceMd

    Timer {
        id: toastClearTimer
        interval: 2600
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    Timer {
        interval: 2500
        repeat: true
        running: root.tabVisible
        onTriggered: {
            root.loadStatus();
            root.touchLiveWatch();
        }
    }

    Timer {
        id: saveDebounceTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (root._pendingSaveCfg !== null) {
                const cfgObj = root._pendingSaveCfg;
                const msg = root._pendingSaveMsg;
                root._pendingSaveCfg = null;
                root.saveConfigObj(cfgObj, msg);
            }
        }
    }

    Timer {
        interval: root.daemonRunning ? 80 : 500
        repeat: true
        running: root.tabVisible
        onTriggered: liveFile.reload()
    }

    FileView {
        id: liveFile
        path: root.liveJsonPath
        preload: false
        printErrors: false
        onLoaded: {
            try {
                const parsed = JSON.parse((liveFile.text() || "").trim() || "{}");
                if (parsed && typeof parsed === "object") {
                    root.liveState = parsed;
                }
            } catch (e) {}
        }
    }

    Process {
        id: liveWatchProc
        command: ["sh", "-c", "mkdir -p \"$1\" && touch \"$2\"", "sh", root.cacheDir, root.liveWatchPath]
        running: false
    }

    onTabVisibleChanged: {
        if (root.tabVisible) {
            root.loadStatus();
            root.touchLiveWatch();
        } else {
            root.editingLogicalKey = "";
        }
    }

    Process {
        id: statusProc
        command: ["python3", root.scriptPath, "status"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && obj.ok) {
                        root.daemonRunning = !!obj.daemon_running;
                        root.daemonPid = obj.daemon_pid || 0;
                        root.libevdevAvailable = !!obj.libevdev_available;
                        root.uinputWritable = !!obj.uinput_writable;
                        root.devices = Array.isArray(obj.devices) ? obj.devices : [];
                        root.presets = Array.isArray(obj.presets) ? obj.presets : [];
                        root.actions = Array.isArray(obj.actions) ? obj.actions : [];
                        if (Array.isArray(obj.logical_inputs)) root.logicalInputs = obj.logical_inputs;
                        if (obj.config) root.cfg = obj.config;
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: saveProc
        property string _toastMsg: ""
        property string _rawOut: ""
        running: false
        stdout: StdioCollector {
            onStreamFinished: saveProc._rawOut = (text || "").trim()
        }
        onExited: function(code) {
            root.busy = false;
            const raw = saveProc._rawOut;
            saveProc._rawOut = "";
            let ok = (code === 0);
            let errMsg = "";
            if (raw !== "") {
                try {
                    const obj = JSON.parse(raw);
                    if (obj && (obj.ok === false || obj.error)) {
                        ok = false;
                        errMsg = String(obj.error || obj.message || "Failed to save controller config");
                    }
                } catch (e) {}
            }
            if (ok) {
                root.showToast(saveProc._toastMsg, false);
            } else {
                root.showToast(errMsg || ("Save failed (exit " + code + ")"), true);
            }
            root.loadStatus();
        }
    }

    Process {
        id: actionProc
        property string _toastMsg: ""
        property string _rawOut: ""
        running: false
        onRunningChanged: {
            if (actionProc.running) actionProc._rawOut = "";
        }
        stdout: StdioCollector {
            onStreamFinished: actionProc._rawOut = (text || "").trim()
        }
        onExited: function(code) {
            root.busy = false;
            const raw = actionProc._rawOut;
            actionProc._rawOut = "";
            let ok = (code === 0);
            let errMsg = "";
            if (raw !== "") {
                try {
                    const obj = JSON.parse(raw);
                    if (obj && (obj.ok === false || obj.error)) {
                        ok = false;
                        errMsg = String(obj.error || obj.message || "Controller action failed");
                    }
                } catch (e) {}
            }
            if (ok) {
                root.showToast(actionProc._toastMsg, false);
            } else {
                root.showToast(errMsg || ("Action failed (exit " + code + ")"), true);
            }
            root.loadStatus();
        }
    }

    // 1. Auto-Sync Engine & Connected Hardware Card
    SettingsCard {
        title: "Universal Controller Auto-Sync"
        subtitle: "Automatically normalizes Xbox, PS5/PS4, Switch, and cheap generic USB/BT controllers into a unified virtual Xbox 360 pad on hotplug"

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                implicitHeight: 24
                implicitWidth: engineBadgeRow.implicitWidth + 14
                radius: 12
                color: root.daemonRunning ? Qt.rgba(0.20, 0.83, 0.60, 0.16) : Qt.rgba(0.96, 0.65, 0.14, 0.16)
                border.color: root.daemonRunning ? Qt.rgba(0.20, 0.83, 0.60, 0.42) : Qt.rgba(0.96, 0.65, 0.14, 0.42)
                border.width: 1

                RowLayout {
                    id: engineBadgeRow
                    anchors.centerIn: parent
                    spacing: 6

                    Rectangle {
                        width: 7
                        height: 7
                        radius: 3.5
                        color: root.daemonRunning ? "#34D399" : "#F5A524"
                    }

                    Text {
                        text: root.daemonRunning
                              ? ("Auto-Sync Active · " + root.devices.length + (root.devices.length === 1 ? " controller" : " controllers"))
                              : "Auto-Sync Standby"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        color: root.daemonRunning ? "#34D399" : "#F5A524"
                    }
                }
            }

            Rectangle {
                visible: root.statusMsg !== ""
                implicitHeight: 24
                implicitWidth: statusTxt.implicitWidth + 14
                radius: 12
                color: root.statusIsError ? Qt.rgba(0.957, 0.314, 0.369, 0.16) : Qt.rgba(0.54, 0.71, 0.98, 0.16)

                Text {
                    id: statusTxt
                    anchors.centerIn: parent
                    text: root.statusMsg
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: root.statusIsError ? Tokens.red : Tokens.accentBlue
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitHeight: 28
                implicitWidth: scanRow.implicitWidth + 14
                radius: 9
                color: scanM.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.07)
                border.color: Qt.rgba(1, 1, 1, 0.08)
                border.width: 1

                RowLayout {
                    id: scanRow
                    anchors.centerIn: parent
                    spacing: 5
                    MonoIcon { name: "refresh"; size: 12; color: Tokens.text }
                    Text { text: "Scan"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.text }
                }

                MouseArea {
                    id: scanM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.loadStatus()
                }
            }

            Rectangle {
                implicitHeight: 28
                implicitWidth: resyncRow.implicitWidth + 14
                radius: 9
                color: resyncM.containsMouse ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.08)
                border.color: Qt.rgba(1, 1, 1, 0.10)
                border.width: 1

                RowLayout {
                    id: resyncRow
                    anchors.centerIn: parent
                    spacing: 5
                    MonoIcon { name: "gamepad"; size: 12; color: resyncM.containsMouse ? Tokens.accentText : Tokens.text }
                    Text {
                        text: "Restart Sync"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: resyncM.containsMouse ? Tokens.accentText : Tokens.text
                    }
                }

                MouseArea {
                    id: resyncM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.restartDaemon()
                }
            }
        }

        SettingsToggleRow {
            label: "Auto-Sync Connected Controllers"
            description: "Automatically translate any plugged-in USB or Bluetooth controller on the go"
            iconName: "gamepad"
            checked: !!root.cfg.enabled
            onToggled: function(val) {
                root.patchConfig({ enabled: val }, val ? "Controller auto-sync enabled" : "Controller auto-sync paused");
            }
        }

        SettingsToggleRow {
            label: "Exclusive Grab (Prevent Double Input)"
            description: "Hides the raw unmapped device so GTA V, Wine, Steam, and Minecraft only read the normalized Xbox 360 pad"
            iconName: "lock"
            checked: root.cfg.exclusive_grab !== false
            onToggled: function(val) {
                root.patchConfig({ exclusive_grab: val }, val ? "Exclusive grab enabled" : "Exclusive grab disabled");
            }
        }

        // Connected Hardware List
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: devicesCol.implicitHeight + 16
            radius: 12
            color: "#0E1014"
            border.color: Qt.rgba(1, 1, 1, 0.06)
            border.width: 1

            ColumnLayout {
                id: devicesCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 8
                spacing: 6

                Text {
                    visible: root.devices.length === 0
                    Layout.fillWidth: true
                    text: "No physical controller detected right now. Plug in any USB controller or connect via Bluetooth — it will auto-sync immediately."
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                    padding: 4
                }

                Repeater {
                    model: root.devices

                    delegate: Rectangle {
                        id: devRow
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: devInner.implicitHeight + 12
                        radius: 10
                        color: Qt.rgba(1, 1, 1, 0.04)
                        border.color: Qt.rgba(1, 1, 1, 0.07)
                        border.width: 1

                        RowLayout {
                            id: devInner
                            anchors.fill: parent
                            anchors.margins: 6
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 32
                                Layout.preferredHeight: 32
                                radius: 9
                                color: Qt.rgba(0.79, 0.65, 0.97, 0.16)

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: "gamepad"
                                    size: 16
                                    color: Tokens.accentMauve
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: devRow.modelData.name || "Controller"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    font.weight: Font.DemiBold
                                    color: Tokens.text
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (devRow.modelData.bus || "USB") + " · " + (devRow.modelData.vendor_id || "0000") + ":" + (devRow.modelData.product_id || "0000") + " · " + (devRow.modelData.node || "")
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    color: Tokens.subtext0
                                }
                            }

                            Rectangle {
                                implicitHeight: 22
                                implicitWidth: famLbl.implicitWidth + 12
                                radius: 7
                                color: Qt.rgba(0.20, 0.83, 0.60, 0.16)
                                border.color: Qt.rgba(0.20, 0.83, 0.60, 0.35)
                                border.width: 1

                                Text {
                                    id: famLbl
                                    anchors.centerIn: parent
                                    text: devRow.modelData.family_label || "Synced"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                    color: "#34D399"
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 1b. Real-Time Visual Controller Graph (highlights every button & stick live)
    SettingsCard {
        title: "Live Controller Graph & Button Visualizer"
        subtitle: "Press 1/2/3/4, L1/L2, R1/R2, Select/Start, D-Pad, or move L/R joysticks to see live highlights — click any button on the graph to remap it"

        Rectangle {
            id: controllerCanvas
            Layout.fillWidth: true
            implicitHeight: 276
            radius: 16
            color: "#0C0E12"
            border.color: Qt.rgba(1, 1, 1, 0.08)
            border.width: 1
            clip: true

            // Subtle radial spotlight backdrop
            Rectangle {
                anchors.centerIn: parent
                width: 440
                height: 220
                radius: 110
                color: Qt.rgba(0.79, 0.65, 0.97, 0.04)
            }

            // Center Controller Silhouette Container (fixed 520x230 scaled cleanly)
            Item {
                id: padStage
                width: Math.min(520, controllerCanvas.width - 20)
                height: 230
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 10

                // Main dual-grip silhouette body
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 44
                    width: Math.min(440, padStage.width - 20)
                    height: 158
                    radius: 52
                    color: "#151820"
                    border.color: Qt.rgba(1, 1, 1, 0.10)
                    border.width: 1.5
                }

                // LEFT SHOULDER: L2 (LT) + L1 (LB)
                Item {
                    x: Math.max(12, padStage.width / 2 - 205)
                    y: 2
                    width: 120
                    height: 38

                    // L2 / LT Analog Trigger Bar + Button
                    Rectangle {
                        id: ltBtn
                        readonly property bool active: root.isKeyLive("LT") || Number(root.liveState.lt || 0) > 0.08
                        readonly property real level: root.isKeyLive("LT") ? 1.0 : Number(root.liveState.lt || 0)
                        x: 0; y: 0; width: 56; height: 22; radius: 7
                        color: active ? Tokens.accentMauve : (ltClick.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "#1B1F2A")
                        border.color: active ? "#FFFFFF" : (root.editingLogicalKey === "LT" ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.14))
                        border.width: 1
                        clip: true

                        Rectangle {
                            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                            width: parent.width * Math.max(0, Math.min(1, ltBtn.level))
                            color: Tokens.green
                            opacity: 0.45
                        }
                        Text {
                            anchors.centerIn: parent
                            text: "L2·" + root.shortTarget("LT")
                            font.family: Tokens.fontMono; font.pixelSize: 10; font.weight: Font.Bold
                            color: ltBtn.active ? Tokens.accentText : Tokens.text
                        }
                        MouseArea {
                            id: ltClick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = (root.editingLogicalKey === "LT" ? "" : "LT")
                        }
                    }

                    // L1 / LB Bumper
                    Rectangle {
                        id: lbBtn
                        readonly property bool active: root.isKeyLive("LB")
                        x: 62; y: 0; width: 56; height: 22; radius: 7
                        color: active ? Tokens.accentMauve : (lbClick.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "#1B1F2A")
                        border.color: active ? "#FFFFFF" : (root.editingLogicalKey === "LB" ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.14))
                        border.width: 1
                        scale: active ? 1.08 : 1.0
                        Behavior on scale { NumberAnimation { duration: 70 } }
                        Text {
                            anchors.centerIn: parent
                            text: "L1·" + root.shortTarget("LB")
                            font.family: Tokens.fontMono; font.pixelSize: 10; font.weight: Font.Bold
                            color: lbBtn.active ? Tokens.accentText : Tokens.text
                        }
                        MouseArea {
                            id: lbClick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = (root.editingLogicalKey === "LB" ? "" : "LB")
                        }
                    }
                }

                // RIGHT SHOULDER: R1 (RB) + R2 (RT)
                Item {
                    x: Math.min(padStage.width - 130, padStage.width / 2 + 87)
                    y: 2
                    width: 120
                    height: 38

                    Rectangle {
                        id: rbBtn
                        readonly property bool active: root.isKeyLive("RB")
                        x: 0; y: 0; width: 56; height: 22; radius: 7
                        color: active ? Tokens.accentMauve : (rbClick.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "#1B1F2A")
                        border.color: active ? "#FFFFFF" : (root.editingLogicalKey === "RB" ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.14))
                        border.width: 1
                        scale: active ? 1.08 : 1.0
                        Behavior on scale { NumberAnimation { duration: 70 } }
                        Text {
                            anchors.centerIn: parent
                            text: "R1·" + root.shortTarget("RB")
                            font.family: Tokens.fontMono; font.pixelSize: 10; font.weight: Font.Bold
                            color: rbBtn.active ? Tokens.accentText : Tokens.text
                        }
                        MouseArea {
                            id: rbClick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = (root.editingLogicalKey === "RB" ? "" : "RB")
                        }
                    }

                    Rectangle {
                        id: rtBtn
                        readonly property bool active: root.isKeyLive("RT") || Number(root.liveState.rt || 0) > 0.08
                        readonly property real level: root.isKeyLive("RT") ? 1.0 : Number(root.liveState.rt || 0)
                        x: 62; y: 0; width: 56; height: 22; radius: 7
                        color: active ? Tokens.accentMauve : (rtClick.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "#1B1F2A")
                        border.color: active ? "#FFFFFF" : (root.editingLogicalKey === "RT" ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.14))
                        border.width: 1
                        clip: true

                        Rectangle {
                            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                            width: parent.width * Math.max(0, Math.min(1, rtBtn.level))
                            color: Tokens.green
                            opacity: 0.45
                        }
                        Text {
                            anchors.centerIn: parent
                            text: "R2·" + root.shortTarget("RT")
                            font.family: Tokens.fontMono; font.pixelSize: 10; font.weight: Font.Bold
                            color: rtBtn.active ? Tokens.accentText : Tokens.text
                        }
                        MouseArea {
                            id: rtClick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = (root.editingLogicalKey === "RT" ? "" : "RT")
                        }
                    }
                }

                // LEFT D-PAD (Up / Down / Left / Right)
                Item {
                    x: Math.max(22, padStage.width / 2 - 188)
                    y: 62
                    width: 82
                    height: 82

                    Repeater {
                        model: [
                            { key: "DPadUp",    lbl: "▲", bx: 27, by: 0 },
                            { key: "DPadDown",  lbl: "▼", bx: 27, by: 54 },
                            { key: "DPadLeft",  lbl: "◀", bx: 0,  by: 27 },
                            { key: "DPadRight", lbl: "▶", bx: 54, by: 27 }
                        ]

                        delegate: Rectangle {
                            id: dpBtn
                            required property var modelData
                            readonly property bool active: root.isKeyLive(dpBtn.modelData.key)
                            x: dpBtn.modelData.bx
                            y: dpBtn.modelData.by
                            width: 28
                            height: 28
                            radius: 7
                            color: active ? "#34D399" : (dpMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "#1F2330")
                            border.color: active ? "#FFFFFF" : (root.editingLogicalKey === dpBtn.modelData.key ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.12))
                            border.width: 1
                            scale: active ? 1.12 : 1.0
                            Behavior on scale { NumberAnimation { duration: 60 } }

                            Text {
                                anchors.centerIn: parent
                                text: dpBtn.modelData.lbl
                                font.pixelSize: 11
                                color: dpBtn.active ? "#0B0C0E" : Tokens.text
                            }
                            MouseArea {
                                id: dpMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: root.editingLogicalKey = (root.editingLogicalKey === dpBtn.modelData.key ? "" : dpBtn.modelData.key)
                            }
                        }
                    }

                    Rectangle {
                        x: 27; y: 27; width: 28; height: 28; radius: 4
                        color: "#1B1F2A"
                    }
                }

                // CENTER CONTROLS (Select, Analog/Guide, Start)
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 78
                    spacing: 10

                    Repeater {
                        model: [
                            { key: "Back",  lbl: "SEL" },
                            { key: "Guide", lbl: "ANLG" },
                            { key: "Start", lbl: "STR" }
                        ]

                        delegate: Rectangle {
                            id: ctrBtn
                            required property var modelData
                            readonly property bool active: root.isKeyLive(ctrBtn.modelData.key)
                            width: modelData.key === "Guide" ? 34 : 36
                            height: 22
                            radius: 11
                            color: active ? Tokens.yellow : (ctrM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "#1F2330")
                            border.color: active ? "#FFFFFF" : (root.editingLogicalKey === ctrBtn.modelData.key ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.14))
                            border.width: 1
                            scale: active ? 1.12 : 1.0
                            Behavior on scale { NumberAnimation { duration: 60 } }

                            Text {
                                anchors.centerIn: parent
                                text: ctrBtn.modelData.lbl
                                font.family: Tokens.fontMono
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: ctrBtn.active ? "#0B0C0E" : Tokens.subtext1
                            }

                            MouseArea {
                                id: ctrM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: root.editingLogicalKey = (root.editingLogicalKey === ctrBtn.modelData.key ? "" : ctrBtn.modelData.key)
                            }
                        }
                    }
                }

                // RIGHT FACE BUTTONS DIAMOND (1/Y, 2/B, 3/A, 4/X)
                Item {
                    x: Math.min(padStage.width - 114, padStage.width / 2 + 102)
                    y: 56
                    width: 94
                    height: 94

                    Repeater {
                        model: [
                            { key: "Y", num: "1", bx: 31, by: 0,  tint: "#F5C249" },
                            { key: "B", num: "2", bx: 62, by: 31, tint: "#F38BA8" },
                            { key: "A", num: "3", bx: 31, by: 62, tint: "#A6E3A1" },
                            { key: "X", num: "4", bx: 0,  by: 31, tint: "#89B4FA" }
                        ]

                        delegate: Rectangle {
                            id: faceBtn
                            required property var modelData
                            readonly property bool active: root.isKeyLive(faceBtn.modelData.key)
                            x: faceBtn.modelData.bx
                            y: faceBtn.modelData.by
                            width: 32
                            height: 32
                            radius: 16
                            color: active
                                   ? faceBtn.modelData.tint
                                   : (faceM.containsMouse ? Qt.rgba(1, 1, 1, 0.15) : "#1F2330")
                            border.color: active
                                          ? "#FFFFFF"
                                          : (root.editingLogicalKey === faceBtn.modelData.key ? Tokens.accentMauve : faceBtn.modelData.tint)
                            border.width: active ? 2 : 1.2
                            scale: active ? 1.15 : 1.0
                            Behavior on scale { NumberAnimation { duration: 60 } }

                            Column {
                                anchors.centerIn: parent
                                spacing: -2
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: faceBtn.modelData.num
                                    font.family: Tokens.fontSans; font.pixelSize: 10; font.weight: Font.Bold
                                    color: faceBtn.active ? "#0B0C0E" : faceBtn.modelData.tint
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.shortTarget(faceBtn.modelData.key)
                                    font.family: Tokens.fontMono; font.pixelSize: 8; font.weight: Font.Bold
                                    color: faceBtn.active ? "#0B0C0E" : Tokens.subtext0
                                }
                            }

                            MouseArea {
                                id: faceM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: root.editingLogicalKey = (root.editingLogicalKey === faceBtn.modelData.key ? "" : faceBtn.modelData.key)
                            }
                        }
                    }
                }

                // LEFT ANALOG STICK (L-Joystick + L3)
                Item {
                    x: Math.max(76, padStage.width / 2 - 118)
                    y: 122
                    width: 68
                    height: 82

                    Rectangle {
                        id: lsRing
                        readonly property bool l3Active: root.isKeyLive("L3")
                        readonly property real stickX: Number(root.liveState.lx || 0)
                        readonly property real stickY: Number(root.liveState.ly || 0)
                        width: 64; height: 64; radius: 32
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: "#0E1016"
                        border.color: l3Active ? "#34D399" : Qt.rgba(1, 1, 1, 0.16)
                        border.width: l3Active ? 2 : 1

                        // Live Deadzone Ring
                        Rectangle {
                            anchors.centerIn: parent
                            width: Math.max(6, parent.width * Number(root.cfg.left_deadzone || 0.08))
                            height: width
                            radius: width / 2
                            color: "transparent"
                            border.color: Qt.rgba(0.79, 0.65, 0.97, 0.35)
                            border.width: 1
                        }

                        // Moving Stick Thumb
                        Rectangle {
                            readonly property real travel: 20
                            x: (parent.width - width) / 2 + lsRing.stickX * travel
                            y: (parent.height - height) / 2 + lsRing.stickY * travel
                            width: 22; height: 22; radius: 11
                            color: (Math.abs(lsRing.stickX) > 0.02 || Math.abs(lsRing.stickY) > 0.02 || lsRing.l3Active)
                                   ? Tokens.accentMauve : "#2A3040"
                            border.color: "#FFFFFF"
                            border.width: 1
                        }

                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = (root.editingLogicalKey === "L3" ? "" : "L3")
                        }
                    }

                    Text {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "L3 (" + Number(root.liveState.lx || 0).toFixed(2) + ", " + Number(root.liveState.ly || 0).toFixed(2) + ")"
                        font.family: Tokens.fontMono; font.pixelSize: 9
                        color: root.isKeyLive("L3") ? "#34D399" : Tokens.subtext0
                    }
                }

                // RIGHT ANALOG STICK (R-Joystick + R3)
                Item {
                    x: Math.min(padStage.width - 144, padStage.width / 2 + 50)
                    y: 122
                    width: 68
                    height: 82

                    Rectangle {
                        id: rsRing
                        readonly property bool r3Active: root.isKeyLive("R3")
                        readonly property real stickX: Number(root.liveState.rx || 0)
                        readonly property real stickY: Number(root.liveState.ry || 0)
                        width: 64; height: 64; radius: 32
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: "#0E1016"
                        border.color: r3Active ? "#34D399" : Qt.rgba(1, 1, 1, 0.16)
                        border.width: r3Active ? 2 : 1

                        // Live Deadzone Ring
                        Rectangle {
                            anchors.centerIn: parent
                            width: Math.max(6, parent.width * Number(root.cfg.right_deadzone || 0.08))
                            height: width
                            radius: width / 2
                            color: "transparent"
                            border.color: Qt.rgba(0.79, 0.65, 0.97, 0.35)
                            border.width: 1
                        }

                        // Moving Stick Thumb
                        Rectangle {
                            readonly property real travel: 20
                            x: (parent.width - width) / 2 + rsRing.stickX * travel
                            y: (parent.height - height) / 2 + rsRing.stickY * travel
                            width: 22; height: 22; radius: 11
                            color: (Math.abs(rsRing.stickX) > 0.02 || Math.abs(rsRing.stickY) > 0.02 || rsRing.r3Active)
                                   ? Tokens.accentMauve : "#2A3040"
                            border.color: "#FFFFFF"
                            border.width: 1
                        }

                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = (root.editingLogicalKey === "R3" ? "" : "R3")
                        }
                    }

                    Text {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "R3 (" + Number(root.liveState.rx || 0).toFixed(2) + ", " + Number(root.liveState.ry || 0).toFixed(2) + ")"
                        font.family: Tokens.fontMono; font.pixelSize: 9
                        color: root.isKeyLive("R3") ? "#34D399" : Tokens.subtext0
                    }
                }
            }

            // Live Input Readout Strip at Bottom of Graph
            Rectangle {
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                anchors.margins: 8
                height: 24
                radius: 8
                color: Qt.rgba(1, 1, 1, 0.045)

                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                    Text {
                        Layout.fillWidth: true
                        text: (root.liveState.last_event && root.liveState.last_event !== "")
                              ? ("Last Input: " + root.liveState.last_event)
                              : "Waiting for button/stick input… (Keep ANALOG LED ON for independent R-Joystick)"
                        font.family: Tokens.fontMono; font.pixelSize: 10
                        color: (root.liveState.last_event && root.liveState.last_event !== "") ? "#34D399" : Tokens.subtext0
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    // 2. One-Click Game Behavior Presets
    SettingsCard {
        title: "Game Behavior Presets"
        subtitle: "Switch stick curves, triggers, and input modes on the go for competitive esports, GTA V/VI, or Minecraft"

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 8
            rowSpacing: 8

            Repeater {
                model: root.presets

                delegate: Rectangle {
                    id: presetCard
                    required property var modelData
                    readonly property bool active: (root.cfg.active_preset || "auto") === presetCard.modelData.id

                    Layout.fillWidth: true
                    implicitHeight: presetCol.implicitHeight + 16
                    radius: 12
                    color: presetCard.active
                           ? Qt.rgba(0.79, 0.65, 0.97, 0.16)
                           : (presetMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(1, 1, 1, 0.035))
                    border.color: presetCard.active
                                  ? Tokens.accentMauve
                                  : Qt.rgba(1, 1, 1, 0.08)
                    border.width: 1

                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                    ColumnLayout {
                        id: presetCol
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                Layout.fillWidth: true
                                text: presetCard.modelData.label || ""
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.DemiBold
                                color: presetCard.active ? Tokens.accentMauve : Tokens.text
                                elide: Text.ElideRight
                            }
                            Text {
                                visible: presetCard.active
                                text: "ACTIVE"
                                font.family: Tokens.fontMono
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: Tokens.accentMauve
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: presetCard.modelData.description || ""
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.subtext0
                            wrapMode: Text.WordWrap
                        }
                    }

                    MouseArea {
                        id: presetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyPreset(presetCard.modelData.id)
                    }
                }
            }
        }
    }

    // 3. Stick, Deadzone, Curve & Trigger Tuning
    SettingsCard {
        title: "Sticks, Triggers & Axis Alignment"
        subtitle: "Fine-tune competitive deadzones, aim response curves, hair-triggers, and keyboard+mouse stick mode"

        SettingsSegmentedRow {
            label: "Stick Output Mode"
            description: "XInput Gamepad works natively in GTA V/VI, Steam, and Wine; Keyboard & Mouse lets sticks drive WASD + aim in vanilla Minecraft Java"
            currentValue: root.cfg.stick_mode || "gamepad"
            options: [
                { value: "gamepad",  label: "XInput Gamepad" },
                { value: "kb_mouse", label: "Keyboard & Mouse" }
            ]
            onSelected: function(val) { root.patchConfig({ stick_mode: val }, "Updated stick mode"); }
        }

        SettingsSliderRow {
            visible: root.cfg.stick_mode === "kb_mouse"
            label: "Mouse Look Sensitivity"
            description: "Right stick camera turn speed in Keyboard & Mouse mode"
            value: Number(root.cfg.mouse_sensitivity || 1.0)
            from: 0.2
            to: 3.0
            stepSize: 0.05
            decimals: 2
            suffix: "x"
            onValueEdited: function(v) { root.patchConfig({ mouse_sensitivity: v }, "Updated look sensitivity", true); }
        }

        SettingsSliderRow {
            label: "Left Stick Deadzone"
            description: "Lower values react faster in esports; raise slightly if an older cheap stick drifts"
            value: Math.round(Number(root.cfg.left_deadzone || 0.08) * 100)
            from: 0
            to: 30
            stepSize: 1
            suffix: "%"
            onValueEdited: function(v) { root.patchConfig({ left_deadzone: v / 100.0 }, "Updated left deadzone", true); }
        }

        SettingsSliderRow {
            label: "Right Stick Deadzone"
            description: "Camera & aim center deadzone"
            value: Math.round(Number(root.cfg.right_deadzone || 0.08) * 100)
            from: 0
            to: 30
            stepSize: 1
            suffix: "%"
            onValueEdited: function(v) { root.patchConfig({ right_deadzone: v / 100.0 }, "Updated right deadzone", true); }
        }

        SettingsSliderRow {
            label: "Trigger Activation Threshold"
            description: "Minimum LT/RT pull before input registers"
            value: Math.round(Number(root.cfg.trigger_threshold || 0.05) * 100)
            from: 1
            to: 30
            stepSize: 1
            suffix: "%"
            onValueEdited: function(v) { root.patchConfig({ trigger_threshold: v / 100.0 }, "Updated trigger threshold", true); }
        }

        SettingsSegmentedRow {
            label: "Aim Response Curve"
            description: "Precise gives fine micro-aim for GTA/shooters; Aggressive accelerates fast turns"
            currentValue: root.cfg.response_curve || "linear"
            options: [
                { value: "linear",     label: "Linear" },
                { value: "precise",    label: "Precise" },
                { value: "aggressive", label: "Aggressive" }
            ]
            onSelected: function(val) { root.patchConfig({ response_curve: val }, "Updated aim curve"); }
        }

        SettingsSegmentedRow {
            label: "Face Button Alignment (A↔B / X↔Y)"
            description: "Auto keeps Xbox/PS positions consistent and translates Nintendo layouts automatically"
            currentValue: root.cfg.swap_ab_xy || "auto"
            options: [
                { value: "auto", label: "Auto Sync" },
                { value: "off",  label: "Raw" },
                { value: "on",   label: "Force Swap" }
            ]
            onSelected: function(val) { root.patchConfig({ swap_ab_xy: val }, "Updated face button alignment"); }
        }

        SettingsToggleRow {
            label: "Hair Triggers (Competitive Instant Pull)"
            description: "Snaps LT/RT to 100% immediately past the threshold for zero-delay shooting"
            checked: !!root.cfg.hair_triggers
            onToggled: function(val) { root.patchConfig({ hair_triggers: val }); }
        }

        SettingsToggleRow {
            label: "Swap Bumpers & Triggers (LB/RB ↔ LT/RT)"
            description: "Classic tactical layout for FPS & action games"
            checked: !!root.cfg.swap_bumpers_triggers
            onToggled: function(val) { root.patchConfig({ swap_bumpers_triggers: val }); }
        }

        SettingsToggleRow {
            label: "Invert Left Stick Y"
            checked: !!root.cfg.invert_left_y
            onToggled: function(val) { root.patchConfig({ invert_left_y: val }); }
        }

        SettingsToggleRow {
            label: "Invert Right Stick Y"
            checked: !!root.cfg.invert_right_y
            onToggled: function(val) { root.patchConfig({ invert_right_y: val }); }
        }

        SettingsToggleRow {
            label: "Rumble Passthrough"
            description: "Forward force-feedback vibration from the virtual Xbox 360 pad to the physical controller"
            checked: root.cfg.rumble_passthrough !== false
            onToggled: function(val) { root.patchConfig({ rumble_passthrough: val }, "Updated rumble passthrough"); }
        }
    }

    // 4. Per-Button Behavior Remapper
    SettingsCard {
        title: "Button & Key Behavior Mapping"
        subtitle: "Click any controller button below to remap it to a different gamepad button, keyboard key, or mouse click"

        RowLayout {
            Layout.fillWidth: true

            Text {
                Layout.fillWidth: true
                text: root.editingLogicalKey !== ""
                      ? ("Choose action for: " + root.labelForLogical(root.editingLogicalKey))
                      : "All changes sync immediately to the active virtual controller."
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: root.editingLogicalKey !== "" ? Tokens.accentMauve : Tokens.subtext0
            }

            Rectangle {
                implicitHeight: 26
                implicitWidth: resetKeysTxt.implicitWidth + 14
                radius: 8
                color: resetKeysM.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.22) : Qt.rgba(1, 1, 1, 0.06)
                border.color: Qt.rgba(1, 1, 1, 0.08)
                border.width: 1

                Text {
                    id: resetKeysTxt
                    anchors.centerIn: parent
                    text: "Reset Keys"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: resetKeysM.containsMouse ? Tokens.red : Tokens.subtext1
                }

                MouseArea {
                    id: resetKeysM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.editingLogicalKey = "";
                        root.resetKeys();
                    }
                }
            }
        }

        // Inline Action Picker Drawer when editing a button
        Rectangle {
            visible: root.editingLogicalKey !== ""
            Layout.fillWidth: true
            implicitHeight: pickerFlow.implicitHeight + 20
            radius: 12
            color: "#0E1014"
            border.color: Tokens.accentMauve
            border.width: 1

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "Assign target for " + root.labelForLogical(root.editingLogicalKey)
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: Tokens.text
                    }
                    Rectangle {
                        implicitWidth: 24
                        implicitHeight: 24
                        radius: 7
                        color: closePickM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                        MonoIcon { anchors.centerIn: parent; name: "close"; size: 11; color: Tokens.text }
                        MouseArea {
                            id: closePickM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.editingLogicalKey = ""
                        }
                    }
                }

                Flow {
                    id: pickerFlow
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: root.actions

                        delegate: Rectangle {
                            id: actChip
                            required property var modelData
                            readonly property string curTarget: (root.cfg.per_button_map && root.cfg.per_button_map[root.editingLogicalKey])
                                                                ? root.cfg.per_button_map[root.editingLogicalKey]
                                                                : root.editingLogicalKey
                            readonly property bool selected: curTarget === actChip.modelData.id

                            implicitHeight: 26
                            implicitWidth: actTxt.implicitWidth + 14
                            radius: 8
                            color: actChip.selected
                                   ? Tokens.accentMauve
                                   : (actM.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06))

                            Text {
                                id: actTxt
                                anchors.centerIn: parent
                                text: actChip.modelData.label
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: actChip.selected ? Font.DemiBold : Font.Normal
                                color: actChip.selected ? Tokens.accentText : Tokens.text
                            }

                            MouseArea {
                                id: actM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const nextMap = Object.assign({}, root.cfg.per_button_map || {});
                                    nextMap[root.editingLogicalKey] = actChip.modelData.id;
                                    const k = root.editingLogicalKey;
                                    root.editingLogicalKey = "";
                                    root.patchConfig({ per_button_map: nextMap }, "Mapped " + k + " -> " + actChip.modelData.label);
                                }
                            }
                        }
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 8
            rowSpacing: 6

            Repeater {
                model: root.logicalInputs

                delegate: Rectangle {
                    id: btnRow
                    required property string modelData
                    readonly property string mappedTarget: (root.cfg.per_button_map && root.cfg.per_button_map[btnRow.modelData])
                                                           ? root.cfg.per_button_map[btnRow.modelData]
                                                           : btnRow.modelData
                    readonly property bool isModified: mappedTarget !== btnRow.modelData
                    readonly property bool isEditing: root.editingLogicalKey === btnRow.modelData

                    Layout.fillWidth: true
                    implicitHeight: 36
                    radius: 10
                    color: btnRow.isEditing
                           ? Qt.rgba(0.79, 0.65, 0.97, 0.16)
                           : (btnRowM.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(1, 1, 1, 0.035))
                    border.color: btnRow.isEditing
                                  ? Tokens.accentMauve
                                  : (btnRow.isModified ? Qt.rgba(0.54, 0.71, 0.98, 0.40) : Qt.rgba(1, 1, 1, 0.07))
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: root.labelForLogical(btnRow.modelData)
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: Tokens.text
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            implicitHeight: 22
                            implicitWidth: targetLbl.implicitWidth + 12
                            radius: 7
                            color: btnRow.isModified ? Qt.rgba(0.54, 0.71, 0.98, 0.18) : Qt.rgba(1, 1, 1, 0.07)

                            Text {
                                id: targetLbl
                                anchors.centerIn: parent
                                text: root.labelForTarget(btnRow.mappedTarget)
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: btnRow.isModified ? Font.DemiBold : Font.Normal
                                color: btnRow.isModified ? Tokens.accentBlue : Tokens.subtext1
                            }
                        }
                    }

                    MouseArea {
                        id: btnRowM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.editingLogicalKey = (root.editingLogicalKey === btnRow.modelData) ? "" : btnRow.modelData;
                        }
                    }
                }
            }
        }
    }
}
