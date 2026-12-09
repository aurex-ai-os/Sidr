pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import "../../themes"
import "../../components"

Item {
    id: modal

    property bool open: false
    property string mode: "edit" // "edit" | "add"
    property var targetShortcut: null
    property var existingShortcuts: []
    property bool busy: false
    property string errorText: ""

    property bool modSuper: true
    property bool modCtrl: false
    property bool modAlt: false
    property bool modShift: false
    property string keyName: ""
    property string descriptionText: ""
    property string commandText: ""
    property bool keyEditable: true
    property bool commandEditable: false
    property bool recording: false

    signal saveRequested(var payload)
    signal cancelRequested()

    visible: modal.open
    anchors.fill: parent
    z: 50

    readonly property var quickKeys: [
        { key: "Space", label: "Space" },
        { key: "Return", label: "Enter" },
        { key: "Tab", label: "Tab" },
        { key: "Print", label: "Print" },
        { key: "Delete", label: "Delete" },
        { key: "left", label: "←" },
        { key: "right", label: "→" },
        { key: "up", label: "↑" },
        { key: "down", label: "↓" },
        { key: "comma", label: "," },
        { key: "slash", label: "/" },
        { key: "backslash", label: "\\" }
    ]

    readonly property var appPresets: [
        { label: "Terminal", desc: "Open terminal (Kitty)", cmd: "kitty" },
        { label: "Files", desc: "Open file manager (Dolphin)", cmd: "dolphin" },
        { label: "Browser", desc: "Open web browser", cmd: "zen-browser" },
        { label: "Calculator", desc: "Open calculator", cmd: "kcalc" },
        { label: "Text Editor", desc: "Open text editor", cmd: "kate" }
    ]

    readonly property var activeModsList: {
        const list = [];
        if (modal.modSuper) list.push("SUPER");
        if (modal.modCtrl) list.push("CTRL");
        if (modal.modAlt) list.push("ALT");
        if (modal.modShift) list.push("SHIFT");
        return list;
    }

    readonly property var previewTokens: {
        const toks = [];
        if (modal.modSuper) toks.push("Super");
        if (modal.modCtrl) toks.push("Ctrl");
        if (modal.modAlt) toks.push("Alt");
        if (modal.modShift) toks.push("Shift");
        if (modal.keyName.trim() !== "") {
            toks.push(modal.friendlyKeyLabel(modal.keyName.trim()));
        }
        return toks;
    }

    readonly property var conflictingShortcut: {
        const k = modal.keyName.trim().toLowerCase();
        if (k === "" || !modal.keyEditable) return null;
        const myMods = modal.activeModsList.join("+");
        for (let i = 0; i < modal.existingShortcuts.length; i++) {
            const s = modal.existingShortcuts[i];
            if (modal.mode === "edit" && modal.targetShortcut && s.id === modal.targetShortcut.id) {
                continue;
            }
            const sMods = Array.isArray(s.mods) ? s.mods.join("+") : "";
            const sKey = String(s.key || "").trim().toLowerCase();
            if (sMods === myMods && sKey === k) {
                return s;
            }
        }
        return null;
    }

    function friendlyKeyLabel(k) {
        const map = {
            "Super_L": "Super Tap",
            "Return": "Enter",
            "Space": "Space",
            "Tab": "Tab",
            "ISO_Left_Tab": "Shift+Tab",
            "Escape": "Esc",
            "BackSpace": "Backspace",
            "Delete": "Delete",
            "Print": "Print Screen",
            "slash": "/",
            "backslash": "\\",
            "comma": ",",
            "period": ".",
            "minus": "-",
            "equal": "=",
            "left": "←",
            "right": "→",
            "up": "↑",
            "down": "↓",
            "XF86AudioRaiseVolume": "Vol +",
            "XF86AudioLowerVolume": "Vol -",
            "XF86AudioMute": "Mute",
            "XF86AudioMicMute": "Mic Mute",
            "XF86MonBrightnessUp": "Bright +",
            "XF86MonBrightnessDown": "Bright -",
            "XF86AudioNext": "Next Track",
            "XF86AudioPrev": "Prev Track",
            "XF86AudioPlay": "Play / Pause",
            "XF86AudioPause": "Pause"
        };
        if (map[k]) return map[k];
        if (k.length === 1) return k.toUpperCase();
        return k;
    }

    function openForEdit(shortcut) {
        modal.mode = "edit";
        modal.targetShortcut = shortcut;
        modal.errorText = "";
        modal.recording = false;
        const mods = Array.isArray(shortcut.mods) ? shortcut.mods : [];
        modal.modSuper = mods.indexOf("SUPER") >= 0;
        modal.modCtrl = mods.indexOf("CTRL") >= 0;
        modal.modAlt = mods.indexOf("ALT") >= 0;
        modal.modShift = mods.indexOf("SHIFT") >= 0;
        modal.keyName = String(shortcut.key || "");
        modal.descriptionText = String(shortcut.description || "");
        modal.commandText = String(shortcut.command || "");
        modal.keyEditable = !!shortcut.keyEditable;
        modal.commandEditable = !!shortcut.commandEditable;
        modal.open = true;
        Qt.callLater(function() {
            if (modal.keyEditable) {
                keyCaptureBox.forceActiveFocus();
            } else {
                descInput.forceActiveFocus();
            }
        });
    }

    function openForAdd() {
        modal.mode = "add";
        modal.targetShortcut = null;
        modal.errorText = "";
        modal.recording = false;
        modal.modSuper = true;
        modal.modCtrl = false;
        modal.modAlt = false;
        modal.modShift = false;
        modal.keyName = "";
        modal.descriptionText = "";
        modal.commandText = "";
        modal.keyEditable = true;
        modal.commandEditable = true;
        modal.open = true;
        Qt.callLater(function() {
            descInput.forceActiveFocus();
        });
    }

    function closeModal() {
        modal.recording = false;
        modal.open = false;
        modal.cancelRequested();
    }

    function mapQtKeyToHypr(keyCode) {
        if (keyCode >= Qt.Key_A && keyCode <= Qt.Key_Z) {
            return String.fromCharCode(65 + (keyCode - Qt.Key_A));
        }
        if (keyCode >= Qt.Key_0 && keyCode <= Qt.Key_9) {
            return String.fromCharCode(48 + (keyCode - Qt.Key_0));
        }
        if (keyCode >= Qt.Key_F1 && keyCode <= Qt.Key_F12) {
            return "F" + (1 + (keyCode - Qt.Key_F1));
        }
        const shiftedNums = {
            [Qt.Key_Exclam]: "1",
            [Qt.Key_At]: "2",
            [Qt.Key_NumberSign]: "3",
            [Qt.Key_Dollar]: "4",
            [Qt.Key_Percent]: "5",
            [Qt.Key_AsciiCircum]: "6",
            [Qt.Key_Ampersand]: "7",
            [Qt.Key_Asterisk]: "8",
            [Qt.Key_ParenLeft]: "9",
            [Qt.Key_ParenRight]: "0"
        };
        if (shiftedNums[keyCode]) return shiftedNums[keyCode];

        const special = {
            [Qt.Key_Space]: "Space",
            [Qt.Key_Return]: "Return",
            [Qt.Key_Enter]: "Return",
            [Qt.Key_Tab]: "Tab",
            [Qt.Key_Backtab]: "Tab",
            [Qt.Key_Escape]: "Escape",
            [Qt.Key_Backspace]: "BackSpace",
            [Qt.Key_Delete]: "Delete",
            [Qt.Key_Insert]: "Insert",
            [Qt.Key_Home]: "Home",
            [Qt.Key_End]: "End",
            [Qt.Key_PageUp]: "Prior",
            [Qt.Key_PageDown]: "Next",
            [Qt.Key_Left]: "left",
            [Qt.Key_Right]: "right",
            [Qt.Key_Up]: "up",
            [Qt.Key_Down]: "down",
            [Qt.Key_Print]: "Print",
            [Qt.Key_SysReq]: "Print",
            [Qt.Key_Comma]: "comma",
            [Qt.Key_Less]: "comma",
            [Qt.Key_Period]: "period",
            [Qt.Key_Greater]: "period",
            [Qt.Key_Slash]: "slash",
            [Qt.Key_Question]: "slash",
            [Qt.Key_Backslash]: "backslash",
            [Qt.Key_Bar]: "backslash",
            [Qt.Key_Minus]: "minus",
            [Qt.Key_Underscore]: "minus",
            [Qt.Key_Equal]: "equal",
            [Qt.Key_Plus]: "equal",
            [Qt.Key_Semicolon]: "semicolon",
            [Qt.Key_Colon]: "semicolon",
            [Qt.Key_Apostrophe]: "apostrophe",
            [Qt.Key_QuoteDbl]: "apostrophe",
            [Qt.Key_BracketLeft]: "bracketleft",
            [Qt.Key_BraceLeft]: "bracketleft",
            [Qt.Key_BracketRight]: "bracketright",
            [Qt.Key_BraceRight]: "bracketright",
            [Qt.Key_QuoteLeft]: "grave",
            [Qt.Key_AsciiTilde]: "grave",
            [Qt.Key_VolumeUp]: "XF86AudioRaiseVolume",
            [Qt.Key_VolumeDown]: "XF86AudioLowerVolume",
            [Qt.Key_VolumeMute]: "XF86AudioMute",
            [Qt.Key_MicMute]: "XF86AudioMicMute",
            [Qt.Key_MonBrightnessUp]: "XF86MonBrightnessUp",
            [Qt.Key_MonBrightnessDown]: "XF86MonBrightnessDown",
            [Qt.Key_MediaPlay]: "XF86AudioPlay",
            [Qt.Key_MediaPause]: "XF86AudioPause",
            [Qt.Key_MediaNext]: "XF86AudioNext",
            [Qt.Key_MediaPrevious]: "XF86AudioPrev"
        };
        return special[keyCode] || "";
    }

    function submitSave() {
        modal.errorText = "";
        const cleanKey = modal.keyName.trim();
        const cleanDesc = modal.descriptionText.trim();
        const cleanCmd = modal.commandText.trim();

        if (modal.keyEditable && cleanKey === "") {
            modal.errorText = "Please press or type a shortcut key (for example: K, Space, or Print).";
            return;
        }
        if (cleanDesc === "" && modal.mode === "add" && cleanCmd === "") {
            modal.errorText = "Please enter what this shortcut should do.";
            return;
        }
        if (modal.mode === "add" && cleanCmd === "") {
            modal.errorText = "Please enter the app or command to run (for example: kitty or dolphin).";
            return;
        }

        modal.saveRequested({
            mode: modal.mode,
            lineStart: modal.targetShortcut ? modal.targetShortcut.lineStart : 0,
            lineEnd: modal.targetShortcut ? modal.targetShortcut.lineEnd : 0,
            mods: modal.activeModsList.join(","),
            key: cleanKey,
            desc: cleanDesc,
            cmd: modal.commandEditable ? cleanCmd : null
        });
    }

    // Dimmed backdrop
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.68)

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (!modal.busy) modal.closeModal();
            }
        }
    }

    // Centered modal card
    Rectangle {
        id: card
        width: Math.min(parent.width - 48, 540)
        height: Math.min(parent.height - 40, contentCol.implicitHeight + 36)
        anchors.centerIn: parent
        radius: 18
        color: Tokens.surface
        border.color: Tokens.border
        border.width: 1

        // Absorb clicks on modal body
        MouseArea {
            anchors.fill: parent
            onClicked: function(mouse) { mouse.accepted = true; }
        }

        ScrollView {
            anchors.fill: parent
            anchors.margins: 18
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

            ColumnLayout {
                id: contentCol
                width: Math.max(200, card.width - 40)
                spacing: 12

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: 10
                        color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.16)
                        border.color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.35)
                        border.width: 1

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "keyboard"
                            size: 16
                            color: Tokens.accentMauve
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            text: modal.mode === "add" ? "Add New Shortcut" : "Edit Shortcut"
                            font.family: Tokens.fontSans
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: Tokens.textPrimary
                        }

                        Text {
                            text: modal.mode === "add"
                                  ? "Choose an app or command, then press the keys you want to use"
                                  : "Update the key combination or label below — changes apply immediately"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.textSecondary
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: closeBtnMouse.containsMouse ? Tokens.hover : "transparent"

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 14
                            color: Tokens.textPrimary
                        }

                        MouseArea {
                            id: closeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (!modal.busy) modal.closeModal()
                        }
                    }
                }

                // Quick Presets when Adding a new shortcut
                ColumnLayout {
                    visible: modal.mode === "add"
                    Layout.fillWidth: true
                    spacing: 5

                    Text {
                        text: "Quick Starter Templates (optional)"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Tokens.subtext0
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: modal.appPresets

                            delegate: Rectangle {
                                id: presetChip
                                required property var modelData
                                implicitHeight: 26
                                implicitWidth: presetLbl.implicitWidth + 16
                                radius: 8
                                color: presetMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                border.color: Tokens.borderSubtle
                                border.width: 1

                                Text {
                                    id: presetLbl
                                    anchors.centerIn: parent
                                    text: presetChip.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    color: Tokens.text
                                }

                                MouseArea {
                                    id: presetMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        modal.descriptionText = presetChip.modelData.desc;
                                        modal.commandText = presetChip.modelData.cmd;
                                    }
                                }
                            }
                        }
                    }
                }

                // Step 1: Description
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        text: "Shortcut Name / Description"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Tokens.subtext0
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 36
                        radius: 10
                        color: Tokens.base
                        border.color: descInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                        border.width: 1

                        TextInput {
                            id: descInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: Text.AlignVCenter
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.text
                            text: modal.descriptionText
                            onTextChanged: modal.descriptionText = text
                            clip: true
                            selectByMouse: true

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: descInput.text === ""
                                text: "e.g. Open Calculator or Screenshot Region"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.overlay0
                            }
                        }
                    }
                }

                // Command field (for Add mode or editable exec_cmd shortcuts)
                ColumnLayout {
                    visible: modal.mode === "add" || modal.commandEditable
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        text: "App or Command to Run"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Tokens.subtext0
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 36
                        radius: 10
                        color: Tokens.base
                        border.color: cmdInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                        border.width: 1

                        TextInput {
                            id: cmdInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: Text.AlignVCenter
                            font.family: Tokens.fontMono
                            font.pixelSize: 11
                            color: Tokens.text
                            text: modal.commandText
                            onTextChanged: modal.commandText = text
                            clip: true
                            selectByMouse: true

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: cmdInput.text === ""
                                text: "e.g. kitty, dolphin, or xdg-open https://example.com"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.overlay0
                            }
                        }
                    }
                }

                // Read-only built-in action info if command is internal Lua
                Rectangle {
                    visible: modal.mode === "edit" && !modal.commandEditable && modal.targetShortcut
                    Layout.fillWidth: true
                    implicitHeight: builtinRow.implicitHeight + 14
                    radius: 10
                    color: Tokens.glassRecessed
                    border.color: Tokens.borderSubtle
                    border.width: 1

                    RowLayout {
                        id: builtinRow
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        MonoIcon {
                            name: "info"
                            size: 14
                            color: Tokens.accentBlue
                        }

                        Text {
                            Layout.fillWidth: true
                            text: modal.keyEditable
                                  ? "Built-in desktop action — you can safely change its keys and description."
                                  : "System group shortcut — you can view or delete this entry."
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.subtext1
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                // Step 2: Key Combination Recorder + Builder
                ColumnLayout {
                    visible: modal.keyEditable
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "Key Combination"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Tokens.subtext0
                    }

                    // Interactive Press-to-Record Box
                    Rectangle {
                        id: keyCaptureBox
                        Layout.fillWidth: true
                        implicitHeight: 58
                        radius: 12
                        color: modal.recording
                               ? Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.16)
                               : Tokens.surfaceElevated
                        border.width: modal.recording ? 2 : 1
                        border.color: modal.recording
                                      ? Tokens.accentMauve
                                      : (captureHover.containsMouse ? Tokens.accentBorder : Tokens.border)
                        focus: true

                        Keys.onPressed: function(event) {
                            if (!modal.recording) return;
                            event.accepted = true;

                            const hasMods = (event.modifiers & (Qt.MetaModifier | Qt.ControlModifier | Qt.AltModifier | Qt.ShiftModifier)) !== 0;
                            if (event.key === Qt.Key_Escape && !hasMods) {
                                modal.recording = false;
                                return;
                            }

                            // Ignore bare modifier key presses until an actual key is pressed
                            if (event.key === Qt.Key_Shift || event.key === Qt.Key_Control
                                || event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr
                                || event.key === Qt.Key_Meta || event.key === Qt.Key_Super_L
                                || event.key === Qt.Key_Super_R || event.key === Qt.Key_CapsLock) {
                                return;
                            }

                            const mapped = modal.mapQtKeyToHypr(event.key);
                            if (mapped !== "") {
                                modal.modSuper = (event.modifiers & Qt.MetaModifier) !== 0;
                                modal.modCtrl = (event.modifiers & Qt.ControlModifier) !== 0;
                                modal.modAlt = (event.modifiers & Qt.AltModifier) !== 0;
                                modal.modShift = (event.modifiers & Qt.ShiftModifier) !== 0;
                                modal.keyName = mapped;
                                modal.recording = false;
                            }
                        }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 4

                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 6

                                Text {
                                    visible: modal.recording
                                    text: "Listening… press your shortcut keys now (Esc to cancel)"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    color: Tokens.accentMauve
                                }

                                Repeater {
                                    model: modal.recording ? [] : modal.previewTokens

                                    delegate: Row {
                                        id: capTok
                                        required property string modelData
                                        required property int index
                                        spacing: 6

                                        Text {
                                            visible: capTok.index > 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "+"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 11
                                            color: Tokens.subtext0
                                        }

                                        Rectangle {
                                            height: 26
                                            width: Math.max(28, capTxt.implicitWidth + 16)
                                            radius: 7
                                            color: Tokens.surfaceElevated
                                            border.color: Tokens.border
                                            border.width: 1

                                            Text {
                                                id: capTxt
                                                anchors.centerIn: parent
                                                text: capTok.modelData
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                color: Tokens.textPrimary
                                            }
                                        }
                                    }
                                }

                                Text {
                                    visible: !modal.recording && modal.previewTokens.length === 0
                                    text: "Click here & press keys…"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    color: Tokens.subtext1
                                }
                            }

                            Text {
                                visible: !modal.recording
                                Layout.alignment: Qt.AlignHCenter
                                text: "Click to record keys from keyboard, or pick modifiers + key below"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.overlay0
                            }
                        }

                        MouseArea {
                            id: captureHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                keyCaptureBox.forceActiveFocus();
                                modal.recording = !modal.recording;
                            }
                        }
                    }

                    // Beginner-friendly Modifier Toggles + Manual Key Input
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { id: "SUPER", label: "Super" },
                                { id: "CTRL",  label: "Ctrl" },
                                { id: "ALT",   label: "Alt" },
                                { id: "SHIFT", label: "Shift" }
                            ]

                            delegate: Rectangle {
                                id: modPill
                                required property var modelData
                                readonly property bool active: (modPill.modelData.id === "SUPER" && modal.modSuper)
                                                               || (modPill.modelData.id === "CTRL" && modal.modCtrl)
                                                               || (modPill.modelData.id === "ALT" && modal.modAlt)
                                                               || (modPill.modelData.id === "SHIFT" && modal.modShift)
                                implicitHeight: 30
                                implicitWidth: modLbl.implicitWidth + 18
                                radius: 8
                                color: modPill.active
                                       ? Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.24)
                                       : (modMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed)
                                border.color: modPill.active ? Tokens.accentMauve : Tokens.borderSubtle
                                border.width: 1

                                Text {
                                    id: modLbl
                                    anchors.centerIn: parent
                                    text: modPill.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: modPill.active ? Font.DemiBold : Font.Medium
                                    color: modPill.active ? Tokens.accentMauve : Tokens.text
                                }

                                MouseArea {
                                    id: modMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        modal.recording = false;
                                        if (modPill.modelData.id === "SUPER") modal.modSuper = !modal.modSuper;
                                        else if (modPill.modelData.id === "CTRL") modal.modCtrl = !modal.modCtrl;
                                        else if (modPill.modelData.id === "ALT") modal.modAlt = !modal.modAlt;
                                        else if (modPill.modelData.id === "SHIFT") modal.modShift = !modal.modShift;
                                    }
                                }
                            }
                        }

                        Text {
                            text: "+"
                            font.family: Tokens.fontSans
                            font.pixelSize: 13
                            color: Tokens.subtext0
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: 8
                            color: Tokens.base
                            border.color: manualKeyInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                            border.width: 1

                            TextInput {
                                id: manualKeyInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: Text.AlignVCenter
                                font.family: Tokens.fontMono
                                font.pixelSize: 11
                                color: Tokens.text
                                text: modal.keyName
                                onTextChanged: modal.keyName = text
                                clip: true
                                selectByMouse: true

                                Text {
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    visible: manualKeyInput.text === ""
                                    text: "Key (e.g. K, Space, F12)"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    color: Tokens.overlay0
                                }
                            }
                        }
                    }

                    // Quick special keys chips (great for keys Hyprland captures like Print)
                    Flow {
                        Layout.fillWidth: true
                        spacing: 5

                        Repeater {
                            model: modal.quickKeys

                            delegate: Rectangle {
                                id: qkChip
                                required property var modelData
                                readonly property bool selected: modal.keyName === qkChip.modelData.key
                                implicitHeight: 22
                                implicitWidth: qkLbl.implicitWidth + 12
                                radius: 6
                                color: qkChip.selected
                                       ? Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.24)
                                       : (qkMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed)
                                border.color: qkChip.selected ? Tokens.accentBlue : Tokens.borderSubtle
                                border.width: 1

                                Text {
                                    id: qkLbl
                                    anchors.centerIn: parent
                                    text: qkChip.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: qkChip.selected ? Tokens.accentBlue : Tokens.subtext1
                                }

                                MouseArea {
                                    id: qkMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        modal.recording = false;
                                        modal.keyName = qkChip.modelData.key;
                                    }
                                }
                            }
                        }
                    }
                }

                // Live conflict warning banner
                Rectangle {
                    visible: modal.conflictingShortcut !== null
                    Layout.fillWidth: true
                    implicitHeight: conflictText.implicitHeight + 14
                    radius: 10
                    color: Qt.rgba(0.976, 0.886, 0.686, 0.12)
                    border.color: Qt.rgba(0.976, 0.886, 0.686, 0.42)
                    border.width: 1

                    Text {
                        id: conflictText
                        anchors.fill: parent
                        anchors.margins: 8
                        text: modal.conflictingShortcut
                              ? ("Heads up: That key combo is already used by \"" + modal.conflictingShortcut.description + "\". You can still save, or choose a different key.")
                              : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.yellow
                        wrapMode: Text.WordWrap
                    }
                }

                // Error banner
                Rectangle {
                    visible: modal.errorText !== ""
                    Layout.fillWidth: true
                    implicitHeight: errLbl.implicitHeight + 14
                    radius: 10
                    color: Qt.rgba(0.957, 0.314, 0.369, 0.16)
                    border.color: Qt.rgba(0.957, 0.314, 0.369, 0.40)
                    border.width: 1

                    Text {
                        id: errLbl
                        anchors.fill: parent
                        anchors.margins: 8
                        text: modal.errorText
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.danger
                        wrapMode: Text.WordWrap
                    }
                }

                // Footer Buttons
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        implicitHeight: 34
                        implicitWidth: cancelLbl.implicitWidth + 24
                        radius: 10
                        color: cancelMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                        border.color: Tokens.borderSubtle
                        border.width: 1

                        Text {
                            id: cancelLbl
                            anchors.centerIn: parent
                            text: "Cancel"
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: Tokens.text
                        }

                        MouseArea {
                            id: cancelMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !modal.busy
                            cursorShape: Qt.PointingHandCursor
                            onClicked: modal.closeModal()
                        }
                    }

                    Rectangle {
                        implicitHeight: 34
                        implicitWidth: saveLbl.implicitWidth + 28
                        radius: 10
                        color: saveMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve
                        opacity: modal.busy ? 0.5 : 1.0

                        Text {
                            id: saveLbl
                            anchors.centerIn: parent
                            text: modal.busy ? "Applying…" : (modal.mode === "add" ? "Add Shortcut" : "Save Shortcut")
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            color: Tokens.accentText
                        }

                        MouseArea {
                            id: saveMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !modal.busy
                            cursorShape: Qt.PointingHandCursor
                            onClicked: modal.submitSave()
                        }
                    }
                }
            }
        }
    }
}
