pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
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
    property var touchpads: []
    property var presets: []
    property var actions: []
    property int tapDaemonPid: 0
    property var cfg: ({
        enabled: true,
        active_preset: "windows_11",
        natural_scroll: true,
        tap_to_click: true,
        tap_and_drag: true,
        drag_lock: false,
        disable_while_typing: true,
        clickfinger_behavior: true,
        scroll_factor: 1.0,
        sensitivity: 0.0,
        swipe_distance: 300,
        swipe_invert: true,
        actions: ({
            swipe_3_up: "overview",
            swipe_3_down: "show_desktop",
            swipe_3_left: "switch_apps_next",
            swipe_3_right: "switch_apps_prev",
            tap_3: "search_scout",
            swipe_4_up: "maximize_toggle",
            swipe_4_down: "minimize_active",
            swipe_4_horizontal: "workspace_swipe",
            tap_4: "notifications",
            pinch_2_in: "overview",
            pinch_2_out: "close_overview"
        }),
        custom_commands: ({})
    })

    readonly property string scriptPath: Tokens.repoRoot + "/scripts/sidr-gestures.py"
    property var _pendingSaveCfg: null
    property string _pendingSaveMsg: ""

    spacing: Tokens.spaceMd

    function showToast(msg, isErr) {
        root.statusMsg = msg;
        root.statusIsError = !!isErr;
        toastTimer.restart();
    }

    function loadStatus() {
        if (statusProc.running) return;
        statusProc.running = true;
    }

    function saveConfigObj(nextCfg, msg) {
        root.cfg = nextCfg;
        saveProc._rawOut = "";
        saveProc._toastMsg = msg || "Touchpad gestures synced live with Hyprland";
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
        if (debounce) {
            root.cfg = nextCfg;
            root._pendingSaveCfg = nextCfg;
            root._pendingSaveMsg = msg || "Touchpad settings synced live";
            saveDebounceTimer.restart();
        } else {
            saveDebounceTimer.stop();
            root.saveConfigObj(nextCfg, msg);
        }
    }

    function setSlotAction(slot, actionId) {
        const nextActions = Object.assign({}, (root.cfg && root.cfg.actions) || {});
        nextActions[slot] = actionId;
        root.patchConfig({ active_preset: "custom", actions: nextActions }, "Updated gesture & reloaded Hyprland", false);
    }

    function setSlotCustomCmd(slot, cmdText) {
        const nextCustom = Object.assign({}, (root.cfg && root.cfg.custom_commands) || {});
        nextCustom[slot] = cmdText;
        root.patchConfig({ custom_commands: nextCustom }, "Saved custom gesture command", true);
    }

    function applyPreset(presetId) {
        root.busy = true;
        actionProc._rawOut = "";
        actionProc._toastMsg = "Applied gesture preset & reloaded Hyprland";
        actionProc.command = ["python3", root.scriptPath, "apply-preset", presetId];
        actionProc.running = false;
        actionProc.running = true;
    }

    function resetDefaults() {
        root.busy = true;
        actionProc._rawOut = "";
        actionProc._toastMsg = "Restored Windows 11 Precision defaults";
        actionProc.command = ["python3", root.scriptPath, "reset-defaults"];
        actionProc.running = false;
        actionProc.running = true;
    }

    function actionIndexFor(slot, allowWorkspaceSwipe) {
        const list = root.filteredActionsFor(allowWorkspaceSwipe);
        const cur = (root.cfg.actions && root.cfg.actions[slot]) ? root.cfg.actions[slot] : "none";
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === cur) return i;
        }
        return 0;
    }

    function filteredActionsFor(allowWorkspaceSwipe) {
        const src = root.actions || [];
        if (allowWorkspaceSwipe) return src;
        return src.filter(function(item) { return item.id !== "workspace_swipe"; });
    }

    Timer {
        id: toastTimer
        interval: 3500
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    Timer {
        id: saveDebounceTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (root._pendingSaveCfg) {
                const payload = root._pendingSaveCfg;
                const msg = root._pendingSaveMsg;
                root._pendingSaveCfg = null;
                root.saveConfigObj(payload, msg);
            }
        }
    }

    Process {
        id: statusProc
        property string _rawOut: ""
        command: ["python3", root.scriptPath, "status"]
        running: false
        onRunningChanged: { if (running) _rawOut = ""; }
        stdout: StdioCollector { onStreamFinished: statusProc._rawOut = (text || "").trim() }
        onExited: function(_code) {
            const raw = statusProc._rawOut;
            statusProc._rawOut = "";
            if (raw === "") return;
            try {
                const obj = JSON.parse(raw);
                if (obj && obj.ok) {
                    if (obj.config) root.cfg = obj.config;
                    if (Array.isArray(obj.touchpads)) root.touchpads = obj.touchpads;
                    if (Array.isArray(obj.presets)) root.presets = obj.presets;
                    if (Array.isArray(obj.actions)) root.actions = obj.actions;
                    root.tapDaemonPid = Number(obj.tapDaemonPid || 0);
                }
            } catch (_e) {}
        }
    }

    Process {
        id: saveProc
        property string _rawOut: ""
        property string _toastMsg: ""
        command: ["true"]
        running: false
        stdout: StdioCollector { onStreamFinished: saveProc._rawOut = (text || "").trim() }
        onExited: function(code) {
            const raw = saveProc._rawOut;
            saveProc._rawOut = "";
            try {
                const obj = JSON.parse(raw);
                if (obj && obj.ok && obj.config) {
                    root.cfg = obj.config;
                    root.showToast(saveProc._toastMsg || "Saved", false);
                    return;
                }
                root.showToast((obj && obj.error) ? obj.error : ("Failed (exit " + code + ")"), true);
            } catch (_e) {
                if (code === 0) root.showToast(saveProc._toastMsg || "Saved", false);
                else root.showToast("Failed to save touchpad gestures", true);
            }
        }
    }

    Process {
        id: actionProc
        property string _rawOut: ""
        property string _toastMsg: ""
        command: ["true"]
        running: false
        stdout: StdioCollector { onStreamFinished: actionProc._rawOut = (text || "").trim() }
        onExited: function(code) {
            root.busy = false;
            const raw = actionProc._rawOut;
            actionProc._rawOut = "";
            try {
                const obj = JSON.parse(raw);
                if (obj && obj.ok && obj.config) {
                    root.cfg = obj.config;
                    root.showToast(actionProc._toastMsg || "Applied", false);
                    return;
                }
                root.showToast((obj && obj.error) ? obj.error : ("Action failed (exit " + code + ")"), true);
            } catch (_e) {
                root.showToast("Action failed", true);
            }
        }
    }

    component GestureSlotRow: ColumnLayout {
        id: gRow
        property string slotKey: ""
        property string title: ""
        property string subtitle: ""
        property bool allowWorkspaceSwipe: false
        readonly property string currentActionId: (root.cfg.actions && root.cfg.actions[gRow.slotKey]) ? root.cfg.actions[gRow.slotKey] : "none"
        readonly property var slotActions: root.filteredActionsFor(gRow.allowWorkspaceSwipe)

        Layout.fillWidth: true
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: gRow.title
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.Medium
                    color: Tokens.textPrimary
                }

                Text {
                    Layout.fillWidth: true
                    visible: gRow.subtitle !== ""
                    text: gRow.subtitle
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.textSecondary
                    wrapMode: Text.WordWrap
                }
            }

            ComboBox {
                id: combo
                Layout.preferredWidth: 250
                implicitHeight: 32
                enabled: root.cfg.enabled
                model: gRow.slotActions
                textRole: "label"
                valueRole: "id"
                currentIndex: root.actionIndexFor(gRow.slotKey, gRow.allowWorkspaceSwipe)

                onActivated: function(idx) {
                    if (idx >= 0 && idx < gRow.slotActions.length) {
                        root.setSlotAction(gRow.slotKey, gRow.slotActions[idx].id);
                    }
                }

                contentItem: Text {
                    leftPadding: 10
                    rightPadding: 26
                    text: combo.displayText
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: combo.enabled ? Tokens.textPrimary : Tokens.textSecondary
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }

                background: Rectangle {
                    radius: 9
                    color: combo.hovered ? Tokens.hover : Tokens.glassRecessed
                    border.width: 1
                    border.color: combo.activeFocus ? Tokens.accent : Tokens.border
                }
            }
        }

        Rectangle {
            visible: gRow.currentActionId === "custom"
            Layout.fillWidth: true
            implicitHeight: 34
            radius: 9
            color: Tokens.base
            border.width: 1
            border.color: customCmdInput.activeFocus ? Tokens.accent : Tokens.border

            TextInput {
                id: customCmdInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                font.family: Tokens.fontMono
                font.pixelSize: 11
                color: Tokens.textPrimary
                selectByMouse: true
                text: (root.cfg.custom_commands && root.cfg.custom_commands[gRow.slotKey]) ? root.cfg.custom_commands[gRow.slotKey] : ""
                onTextEdited: root.setSlotCustomCmd(gRow.slotKey, text)

                Text {
                    anchors.fill: parent
                    verticalAlignment: Text.AlignVCenter
                    visible: customCmdInput.text === ""
                    text: "Shell command (e.g. kitty or hyprctl dispatch ...)"
                    font.family: Tokens.fontMono
                    font.pixelSize: 11
                    color: Tokens.textSecondary
                }
            }
        }
    }

    // Status Banner
    SettingsCard {
        title: "Precision Touchpad & Windows Gestures"
        subtitle: "Windows 10/11 3-finger, 4-finger & pinch gestures synced directly to Hyprland Lua"

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                implicitHeight: 28
                implicitWidth: padBadgeRow.implicitWidth + 18
                radius: 14
                color: root.touchpads.length > 0
                       ? Qt.rgba(Tokens.success.r, Tokens.success.g, Tokens.success.b, 0.16)
                       : Qt.rgba(Tokens.warning.r, Tokens.warning.g, Tokens.warning.b, 0.14)
                border.width: 1
                border.color: root.touchpads.length > 0 ? Tokens.success : Tokens.warning

                RowLayout {
                    id: padBadgeRow
                    anchors.centerIn: parent
                    spacing: 6

                    Rectangle {
                        Layout.preferredWidth: 7
                        Layout.preferredHeight: 7
                        radius: 4
                        color: root.touchpads.length > 0 ? Tokens.success : Tokens.warning
                    }

                    Text {
                        text: root.touchpads.length > 0
                              ? ("Detected: " + root.touchpads[0].name)
                              : "No touchpad detected (settings ready when connected)"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: root.touchpads.length > 0 ? Tokens.success : Tokens.warning
                    }
                }
            }

            Item { Layout.fillWidth: true }

            StyledRect {
                variant: "pill"
                hovered: rescanPadMouse.containsMouse
                implicitHeight: 28
                implicitWidth: rescanPadText.implicitWidth + 18
                radius: 9

                Text {
                    id: rescanPadText
                    anchors.centerIn: parent
                    text: "Rescan"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: rescanPadMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.loadStatus()
                }
            }
        }

        SettingsToggleRow {
            label: "Enable Windows Touchpad Gestures"
            description: "Activate 3-finger, 4-finger, and 2-finger pinch gestures on Hyprland"
            iconName: "touchpad"
            checked: !!root.cfg.enabled
            onToggled: function(val) {
                root.patchConfig({ enabled: val }, val ? "Touchpad gestures enabled" : "Touchpad gestures disabled", false);
            }
        }

        Text {
            visible: root.statusMsg !== ""
            Layout.fillWidth: true
            text: root.statusMsg
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeXs
            color: root.statusIsError ? Tokens.danger : Tokens.success
        }
    }

    // 1-Click Presets
    SettingsCard {
        title: "One-Click Gesture Presets"
        subtitle: "Choose a ready-made layout or customize individual swipes and taps below"

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            Repeater {
                model: root.presets

                delegate: StyledRect {
                    id: preBtn
                    required property var modelData
                    readonly property bool isCurrent: root.cfg.active_preset === preBtn.modelData.id
                    Layout.fillWidth: true
                    implicitHeight: 36
                    radius: 10
                    variant: isCurrent ? "focus" : "pill"
                    hovered: preMouse.containsMouse

                    Text {
                        anchors.centerIn: parent
                        text: preBtn.modelData.name
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: preBtn.isCurrent ? Font.DemiBold : Font.Medium
                        color: preBtn.isCurrent ? Tokens.accentForeground : Tokens.textPrimary
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: preMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyPreset(preBtn.modelData.id)
                    }
                }
            }

            StyledRect {
                variant: "pill"
                hovered: resetGesturesMouse.containsMouse
                implicitHeight: 36
                implicitWidth: resetGesturesTxt.implicitWidth + 20
                radius: 10

                Text {
                    id: resetGesturesTxt
                    anchors.centerIn: parent
                    text: "Reset"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.textSecondary
                }

                MouseArea {
                    id: resetGesturesMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.resetDefaults()
                }
            }
        }
    }

    // Three-Finger Gestures (Windows 11 core)
    SettingsCard {
        title: "Three-Finger Gestures"
        subtitle: "Task View, Show Desktop, Switch Apps, and Tap-to-Search — just like Windows 11"

        GestureSlotRow {
            slotKey: "swipe_3_up"
            title: "Swipe Up (3 Fingers)"
            subtitle: "Windows default: Open Task View (Mission Control)"
        }
        GestureSlotRow {
            slotKey: "swipe_3_down"
            title: "Swipe Down (3 Fingers)"
            subtitle: "Windows default: Show Desktop (minimize or restore workspace windows)"
        }
        GestureSlotRow {
            slotKey: "swipe_3_left"
            title: "Swipe Left (3 Fingers)"
            subtitle: "Windows default: Switch to next open window"
            allowWorkspaceSwipe: true
        }
        GestureSlotRow {
            slotKey: "swipe_3_right"
            title: "Swipe Right (3 Fingers)"
            subtitle: "Windows default: Switch to previous open window"
            allowWorkspaceSwipe: true
        }
        GestureSlotRow {
            slotKey: "tap_3"
            title: "Three-Finger Tap"
            subtitle: "Windows default: Open Search (Sidr Scout) or native Middle Click"
        }
    }

    // Four-Finger & Pinch Gestures
    SettingsCard {
        title: "Four-Finger & Pinch Gestures"
        subtitle: "Virtual desktop switching, window snap/minimize, Action Center, and zoom pinch"

        GestureSlotRow {
            slotKey: "swipe_4_horizontal"
            title: "Swipe Left / Right (4 Fingers)"
            subtitle: "Windows default: Switch Virtual Desktops (1:1 smooth swipe)"
            allowWorkspaceSwipe: true
        }
        GestureSlotRow {
            slotKey: "swipe_4_up"
            title: "Swipe Up (4 Fingers)"
            subtitle: "Maximize / Restore active window or open Snap Layouts"
        }
        GestureSlotRow {
            slotKey: "swipe_4_down"
            title: "Swipe Down (4 Fingers)"
            subtitle: "Minimize active window (Genie animation)"
        }
        GestureSlotRow {
            slotKey: "tap_4"
            title: "Four-Finger Tap"
            subtitle: "Windows default: Open Action / Notification Center"
        }
        GestureSlotRow {
            slotKey: "pinch_2_in"
            title: "Pinch In (2 Fingers)"
            subtitle: "Zoom out into Mission Control / Task View"
        }
        GestureSlotRow {
            slotKey: "pinch_2_out"
            title: "Pinch Out (2 Fingers)"
            subtitle: "Close Task View / return to desktop"
        }
    }

    // Touchpad Feel & Scrolling
    SettingsCard {
        title: "Touchpad Feel & Scrolling"
        subtitle: "Natural scrolling, tap-to-click, palm rejection, and swipe sensitivity"

        SettingsToggleRow {
            label: "Natural Scrolling"
            description: "Scroll content in the direction your fingers move (Windows / macOS style)"
            checked: !!root.cfg.natural_scroll
            onToggled: function(val) { root.patchConfig({ natural_scroll: val }, "Updated scrolling direction", false); }
        }

        SettingsToggleRow {
            label: "Tap to Click"
            description: "1-finger tap = Left click, 2-finger tap = Right click, 3-finger tap = Middle click"
            checked: !!root.cfg.tap_to_click
            onToggled: function(val) { root.patchConfig({ tap_to_click: val }, "Updated tap to click", false); }
        }

        SettingsToggleRow {
            label: "Tap and Drag"
            description: "Double-tap and hold to drag windows, files, or selections"
            checked: !!root.cfg.tap_and_drag
            onToggled: function(val) { root.patchConfig({ tap_and_drag: val }, "Updated tap and drag", false); }
        }

        SettingsToggleRow {
            label: "Drag Lock"
            description: "Keep dragging briefly after lifting your finger"
            checked: !!root.cfg.drag_lock
            onToggled: function(val) { root.patchConfig({ drag_lock: val }, "Updated drag lock", false); }
        }

        SettingsToggleRow {
            label: "Disable Touchpad While Typing"
            description: "Palm rejection to avoid accidental cursor jumps while typing"
            checked: !!root.cfg.disable_while_typing
            onToggled: function(val) { root.patchConfig({ disable_while_typing: val }, "Updated palm rejection", false); }
        }

        SettingsToggleRow {
            label: "Clickfinger Behavior"
            description: "Physical touchpad click with 1, 2, or 3 fingers sends Left, Right, or Middle click"
            checked: !!root.cfg.clickfinger_behavior
            onToggled: function(val) { root.patchConfig({ clickfinger_behavior: val }, "Updated clickfinger behavior", false); }
        }

        SettingsToggleRow {
            label: "Invert Virtual Desktop Swipe Direction"
            description: "Swipe fingers left to move to the next desktop on the right"
            checked: !!root.cfg.swipe_invert
            onToggled: function(val) { root.patchConfig({ swipe_invert: val }, "Updated swipe direction", false); }
        }

        SettingsSliderRow {
            label: "Two-Finger Scroll Speed"
            description: "Multiplier applied to touchpad scrolling"
            from: 0.2
            to: 3.0
            stepSize: 0.1
            decimals: 1
            suffix: "x"
            value: Number(root.cfg.scroll_factor ?? 1.0)
            onValueEdited: function(v) { root.patchConfig({ scroll_factor: v }, "Updated scroll speed", true); }
        }

        SettingsSliderRow {
            label: "Pointer Sensitivity"
            description: "Touchpad cursor speed adjustment (-1.0 slower to +1.0 faster)"
            from: -1.0
            to: 1.0
            stepSize: 0.1
            decimals: 1
            value: Number(root.cfg.sensitivity ?? 0.0)
            onValueEdited: function(v) { root.patchConfig({ sensitivity: v }, "Updated touchpad sensitivity", true); }
        }

        SettingsSliderRow {
            label: "Swipe Travel Distance"
            description: "Finger travel in pixels required to complete a 1:1 workspace swipe"
            from: 120
            to: 700
            stepSize: 20
            suffix: "px"
            value: Number(root.cfg.swipe_distance ?? 300)
            onValueEdited: function(v) { root.patchConfig({ swipe_distance: Math.round(v) }, "Updated swipe travel distance", true); }
        }
    }
}
