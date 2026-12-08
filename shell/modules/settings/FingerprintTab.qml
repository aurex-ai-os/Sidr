pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "../../themes"
import "../../components"
import "./components"

ColumnLayout {
    id: root

    property bool tabVisible: false
    property bool busy: false
    property bool enrolling: false
    property int enrollScans: 0
    property string enrollStatusText: ""
    property string statusMsg: ""
    property bool statusIsError: false

    property bool fprintdInstalled: true
    property bool hasReader: false
    property var devices: []
    property var enrolledFingers: []
    property var fingerChoices: [
        { id: "right-index-finger", label: "Right Index" },
        { id: "left-index-finger", label: "Left Index" },
        { id: "right-thumb", label: "Right Thumb" },
        { id: "left-thumb", label: "Left Thumb" },
        { id: "right-middle-finger", label: "Right Middle" },
        { id: "left-middle-finger", label: "Left Middle" },
        { id: "right-ring-finger", label: "Right Ring" },
        { id: "left-ring-finger", label: "Left Ring" },
        { id: "right-little-finger", label: "Right Little" },
        { id: "left-little-finger", label: "Left Little" }
    ]
    property string diagnosticError: ""
    property var pamState: ({
        login: { enabled: false, exists: true },
        sddm: { enabled: false, exists: true },
        sudo: { enabled: false, exists: true }
    })
    property var cfg: ({
        enabled: true,
        auto_prompt_lockscreen: true,
        preferred_finger: "right-index-finger",
        enable_login: true,
        enable_sddm: true,
        enable_sudo: false
    })

    readonly property string scriptPath: Tokens.repoRoot + "/scripts/sidr-fingerprint.py"

    spacing: Tokens.spaceMd

    function showToast(msg, isErr) {
        root.statusMsg = msg;
        root.statusIsError = !!isErr;
        toastTimer.restart();
    }

    function isFingerEnrolled(fingerId) {
        return (root.enrolledFingers || []).indexOf(fingerId) >= 0;
    }

    function loadStatus() {
        if (statusProc.running) return;
        statusProc._rawOut = "";
        statusProc.running = true;
    }

    function saveConfigPatch(patch, toastMsg) {
        const nextCfg = Object.assign({}, root.cfg || {});
        const keys = Object.keys(patch || {});
        for (let i = 0; i < keys.length; i++) {
            nextCfg[keys[i]] = patch[keys[i]];
        }
        root.cfg = nextCfg;
        saveProc._rawOut = "";
        saveProc._toastMsg = toastMsg || "Fingerprint preferences saved";
        saveProc.command = ["python3", root.scriptPath, "save-config", "--json", JSON.stringify(nextCfg)];
        saveProc.running = false;
        saveProc.running = true;
    }

    function startEnrollment() {
        if (root.enrolling || root.busy) return;
        root.enrolling = true;
        root.enrollScans = 0;
        root.enrollStatusText = "Touch and lift your finger on the sensor…";
        enrollProc.command = ["python3", root.scriptPath, "enroll", "--finger", root.cfg.preferred_finger || "right-index-finger"];
        enrollProc.running = false;
        enrollProc.running = true;
    }

    function verifyFinger() {
        if (root.busy || root.enrolling) return;
        root.busy = true;
        root.showToast("Place your finger on the sensor to verify…", false);
        verifyProc._rawOut = "";
        verifyProc.running = false;
        verifyProc.running = true;
    }

    function deleteSelectedFinger() {
        if (root.busy || root.enrolling) return;
        root.busy = true;
        deleteProc._rawOut = "";
        deleteProc.command = ["python3", root.scriptPath, "delete", "--finger", root.cfg.preferred_finger || "right-index-finger"];
        deleteProc.running = false;
        deleteProc.running = true;
    }

    function deleteAllFingers() {
        if (root.busy || root.enrolling) return;
        root.busy = true;
        deleteProc._rawOut = "";
        deleteProc.command = ["python3", root.scriptPath, "delete-all"];
        deleteProc.running = false;
        deleteProc.running = true;
    }

    function applyPamPolicy() {
        if (root.busy || root.enrolling) return;
        root.busy = true;
        pamProc._rawOut = "";
        const args = [
            "apply-pam",
            "--login", root.cfg.enable_login ? "1" : "0",
            "--sddm", root.cfg.enable_sddm ? "1" : "0",
            "--sudo", root.cfg.enable_sudo ? "1" : "0"
        ];
        pamProc.command = [
            "sh", "-c",
            "SCRIPT=\"$1\"; shift; "
            + "if command -v pkexec >/dev/null 2>&1; then pkexec python3 \"$SCRIPT\" \"$@\"; "
            + "elif sudo -n true 2>/dev/null; then sudo -n python3 \"$SCRIPT\" \"$@\"; "
            + "else echo '{\"ok\":false,\"error\":\"Authentication required (pkexec unavailable)\"}'; exit 1; fi",
            "_", root.scriptPath
        ].concat(args);
        pamProc.running = false;
        pamProc.running = true;
    }

    Timer {
        id: toastTimer
        interval: 4500
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    Process {
        id: statusProc
        property string _rawOut: ""
        command: ["python3", root.scriptPath, "status"]
        running: false
        stdout: StdioCollector { onStreamFinished: statusProc._rawOut = (text || "").trim() }
        onExited: function(_code) {
            const raw = statusProc._rawOut;
            statusProc._rawOut = "";
            if (raw === "") return;
            try {
                const obj = JSON.parse(raw);
                if (obj && obj.ok) {
                    root.fprintdInstalled = !!obj.fprintdInstalled;
                    root.hasReader = !!obj.hasReader;
                    if (Array.isArray(obj.devices)) root.devices = obj.devices;
                    if (Array.isArray(obj.enrolledFingers)) root.enrolledFingers = obj.enrolledFingers;
                    if (Array.isArray(obj.fingerChoices)) root.fingerChoices = obj.fingerChoices;
                    root.diagnosticError = obj.diagnosticError || "";
                    if (obj.pam) root.pamState = obj.pam;
                    if (obj.config) root.cfg = obj.config;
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
            if (code === 0) root.showToast(saveProc._toastMsg || "Saved", false);
            else root.showToast("Failed to save fingerprint settings", true);
        }
    }

    Process {
        id: enrollProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: function(line) {
                const s = (line || "").trim();
                if (s === "") return;
                try {
                    const ev = JSON.parse(s);
                    if (ev.event === "start" || ev.event === "progress" || ev.event === "retry") {
                        if (ev.completed !== undefined) root.enrollScans = Number(ev.completed || 0);
                        root.enrollStatusText = ev.message || "";
                    } else if (ev.event === "done") {
                        root.enrolling = false;
                        if (Array.isArray(ev.enrolledFingers)) root.enrolledFingers = ev.enrolledFingers;
                        if (ev.ok) {
                            root.enrollStatusText = "Fingerprint enrolled successfully!";
                            root.showToast("Fingerprint enrolled (" + (ev.finger || "") + ")", false);
                        } else {
                            root.enrollStatusText = ev.error || "Enrollment failed";
                            root.showToast(ev.error || "Enrollment failed", true);
                        }
                    }
                } catch (_e) {}
            }
        }
        onExited: function(_code) {
            root.enrolling = false;
        }
    }

    Process {
        id: verifyProc
        property string _rawOut: ""
        command: ["python3", root.scriptPath, "verify"]
        running: false
        stdout: StdioCollector { onStreamFinished: verifyProc._rawOut = (text || "").trim() }
        onExited: function(_code) {
            root.busy = false;
            try {
                const obj = JSON.parse(verifyProc._rawOut || "{}");
                root.showToast(obj.message || obj.error || "Verification finished", !obj.matched);
            } catch (_e) {
                root.showToast("Verification failed", true);
            }
        }
    }

    Process {
        id: deleteProc
        property string _rawOut: ""
        command: ["true"]
        running: false
        stdout: StdioCollector { onStreamFinished: deleteProc._rawOut = (text || "").trim() }
        onExited: function(_code) {
            root.busy = false;
            try {
                const obj = JSON.parse(deleteProc._rawOut || "{}");
                if (Array.isArray(obj.enrolledFingers)) root.enrolledFingers = obj.enrolledFingers;
                if (obj.ok) root.showToast("Removed fingerprint data", false);
                else root.showToast(obj.error || "Failed to remove fingerprint", true);
            } catch (_e) {
                root.showToast("Failed to remove fingerprint", true);
            }
        }
    }

    Process {
        id: pamProc
        property string _rawOut: ""
        command: ["true"]
        running: false
        stdout: StdioCollector { onStreamFinished: pamProc._rawOut = (text || "").trim() }
        onExited: function(code) {
            root.busy = false;
            try {
                const obj = JSON.parse(pamProc._rawOut || "{}");
                if (obj && obj.ok) {
                    if (obj.pam) root.pamState = obj.pam;
                    root.showToast("Applied PAM fingerprint policy cleanly", false);
                    return;
                }
                root.showToast((obj && obj.error) ? obj.error : ("PAM update cancelled/failed (exit " + code + ")"), true);
            } catch (_e) {
                root.showToast(code === 0 ? "PAM policy updated" : "PAM authorization cancelled or failed", code !== 0);
            }
        }
    }

    // Hardware & Sensor Status
    SettingsCard {
        title: "Fingerprint Sensor & Biometrics"
        subtitle: "Hardware-backed fprintd authentication for Lock Screen, SDDM login, and sudo"

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                implicitHeight: 30
                implicitWidth: fpBadgeRow.implicitWidth + 18
                radius: 15
                color: root.hasReader
                       ? Qt.rgba(Tokens.success.r, Tokens.success.g, Tokens.success.b, 0.16)
                       : Qt.rgba(Tokens.warning.r, Tokens.warning.g, Tokens.warning.b, 0.14)
                border.width: 1
                border.color: root.hasReader ? Tokens.success : Tokens.warning

                RowLayout {
                    id: fpBadgeRow
                    anchors.centerIn: parent
                    spacing: 6

                    MonoIcon {
                        name: "fingerprint"
                        size: 14
                        color: root.hasReader ? Tokens.success : Tokens.warning
                    }

                    Text {
                        text: root.hasReader
                              ? ("Reader Ready: " + root.devices[0].name)
                              : (!root.fprintdInstalled ? "fprintd not installed" : (root.diagnosticError || "No fingerprint reader detected"))
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: root.hasReader ? Tokens.success : Tokens.warning
                    }
                }
            }

            Item { Layout.fillWidth: true }

            StyledRect {
                variant: "pill"
                hovered: fpRefreshMouse.containsMouse
                implicitHeight: 30
                implicitWidth: fpRefreshTxt.implicitWidth + 18
                radius: 9

                Text {
                    id: fpRefreshTxt
                    anchors.centerIn: parent
                    text: "Refresh"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: fpRefreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.loadStatus()
                }
            }
        }

        SettingsToggleRow {
            label: "Enable Fingerprint Unlock"
            description: "Allow enrolled fingerprints to unlock the Sidr Lock Screen"
            iconName: "fingerprint"
            checked: !!root.cfg.enabled
            onToggled: function(val) { root.saveConfigPatch({ enabled: val }, val ? "Fingerprint unlock enabled" : "Fingerprint unlock disabled"); }
        }

        SettingsToggleRow {
            label: "Auto-Prompt Sensor on Lock Screen"
            description: "Start waiting for your fingerprint as soon as the screen locks (password fallback always works)"
            checked: !!root.cfg.auto_prompt_lockscreen
            onToggled: function(val) { root.saveConfigPatch({ auto_prompt_lockscreen: val }, "Updated lock screen auto-prompt"); }
        }

        Text {
            visible: root.statusMsg !== ""
            Layout.fillWidth: true
            text: root.statusMsg
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeXs
            color: root.statusIsError ? Tokens.danger : Tokens.success
            wrapMode: Text.WordWrap
        }
    }

    // Enroll & Manage Fingers
    SettingsCard {
        title: "Enrolled Fingerprints"
        subtitle: "Select a finger below to enroll, test, or remove from fprintd"

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: Tokens.spaceXs
            rowSpacing: Tokens.spaceXs

            Repeater {
                model: root.fingerChoices

                delegate: StyledRect {
                    id: fCard
                    required property var modelData
                    readonly property bool selected: (root.cfg.preferred_finger || "right-index-finger") === fCard.modelData.id
                    readonly property bool enrolled: root.isFingerEnrolled(fCard.modelData.id)

                    Layout.fillWidth: true
                    implicitHeight: 38
                    radius: 10
                    variant: fCard.selected ? "focus" : "pill"
                    hovered: fMouse.containsMouse

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8

                        MonoIcon {
                            name: "fingerprint"
                            size: 14
                            color: fCard.selected ? Tokens.accentForeground : (fCard.enrolled ? Tokens.success : Tokens.textSecondary)
                        }

                        Text {
                            Layout.fillWidth: true
                            text: fCard.modelData.label
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: fCard.selected ? Font.DemiBold : Font.Medium
                            color: fCard.selected ? Tokens.accentForeground : Tokens.textPrimary
                        }

                        Rectangle {
                            visible: fCard.enrolled
                            radius: 6
                            implicitWidth: enrBadgeTxt.implicitWidth + 10
                            implicitHeight: 18
                            color: fCard.selected ? Qt.rgba(1, 1, 1, 0.2) : Qt.rgba(Tokens.success.r, Tokens.success.g, Tokens.success.b, 0.18)

                            Text {
                                id: enrBadgeTxt
                                anchors.centerIn: parent
                                text: "Enrolled"
                                font.family: Tokens.fontSans
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: fCard.selected ? Tokens.accentForeground : Tokens.success
                            }
                        }
                    }

                    MouseArea {
                        id: fMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.saveConfigPatch({ preferred_finger: fCard.modelData.id }, "Selected " + fCard.modelData.label)
                    }
                }
            }
        }

        // Enrollment live feedback bar
        Rectangle {
            visible: root.enrolling || root.enrollStatusText !== ""
            Layout.fillWidth: true
            implicitHeight: enrollCol.implicitHeight + 16
            radius: 10
            color: Tokens.glassRecessed
            border.width: 1
            border.color: root.enrolling ? Tokens.accent : Tokens.border

            ColumnLayout {
                id: enrollCol
                anchors.fill: parent
                anchors.margins: 8
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    text: root.enrollStatusText
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.textPrimary
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    visible: root.enrolling
                    Layout.fillWidth: true
                    implicitHeight: 6
                    radius: 3
                    color: Tokens.surface1

                    Rectangle {
                        height: parent.height
                        width: parent.width * Math.min(1.0, Math.max(0.08, root.enrollScans / 5.0))
                        radius: 3
                        color: Tokens.accent
                        Behavior on width { NumberAnimation { duration: 180 } }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            StyledRect {
                variant: "focus"
                hovered: enrollBtnMouse.containsMouse
                opacity: (root.hasReader && !root.enrolling && !root.busy) ? 1.0 : 0.45
                implicitHeight: 34
                implicitWidth: enrollBtnTxt.implicitWidth + 22
                radius: 10

                Text {
                    id: enrollBtnTxt
                    anchors.centerIn: parent
                    text: root.enrolling ? "Scanning…" : "Enroll Finger"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentForeground
                }

                MouseArea {
                    id: enrollBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.hasReader && !root.enrolling && !root.busy
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor
                    onClicked: root.startEnrollment()
                }
            }

            StyledRect {
                variant: "pill"
                hovered: verifyBtnMouse.containsMouse
                opacity: (root.hasReader && root.enrolledFingers.length > 0 && !root.enrolling && !root.busy) ? 1.0 : 0.45
                implicitHeight: 34
                implicitWidth: verifyBtnTxt.implicitWidth + 20
                radius: 10

                Text {
                    id: verifyBtnTxt
                    anchors.centerIn: parent
                    text: "Test / Verify"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: verifyBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.hasReader && root.enrolledFingers.length > 0 && !root.enrolling && !root.busy
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor
                    onClicked: root.verifyFinger()
                }
            }

            Item { Layout.fillWidth: true }

            StyledRect {
                variant: "pill"
                hovered: delFingerMouse.containsMouse
                opacity: (root.isFingerEnrolled(root.cfg.preferred_finger || "right-index-finger") && !root.busy && !root.enrolling) ? 1.0 : 0.45
                implicitHeight: 34
                implicitWidth: delFingerTxt.implicitWidth + 18
                radius: 10

                Text {
                    id: delFingerTxt
                    anchors.centerIn: parent
                    text: "Remove Selected"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.danger
                }

                MouseArea {
                    id: delFingerMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.isFingerEnrolled(root.cfg.preferred_finger || "right-index-finger") && !root.busy && !root.enrolling
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor
                    onClicked: root.deleteSelectedFinger()
                }
            }

            StyledRect {
                variant: "pill"
                hovered: delAllMouse.containsMouse
                opacity: (root.enrolledFingers.length > 0 && !root.busy && !root.enrolling) ? 1.0 : 0.45
                implicitHeight: 34
                implicitWidth: delAllTxt.implicitWidth + 18
                radius: 10

                Text {
                    id: delAllTxt
                    anchors.centerIn: parent
                    text: "Clear All"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.danger
                }

                MouseArea {
                    id: delAllMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.enrolledFingers.length > 0 && !root.busy && !root.enrolling
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor
                    onClicked: root.deleteAllFingers()
                }
            }
        }
    }

    // System PAM Policy Card
    SettingsCard {
        title: "System Authentication (PAM)"
        subtitle: "Choose where fingerprint authentication is enabled alongside your password fallback"

        SettingsToggleRow {
            label: "Lock Screen (system-local-login)"
            description: (root.pamState.login && root.pamState.login.enabled)
                         ? "Active in /etc/pam.d/system-local-login"
                         : "Inactive in /etc/pam.d/system-local-login"
            checked: !!root.cfg.enable_login
            onToggled: function(val) { root.saveConfigPatch({ enable_login: val }, "Updated Lock Screen PAM preference (click Apply PAM)"); }
        }

        SettingsToggleRow {
            label: "SDDM Login Screen (sddm)"
            description: (root.pamState.sddm && root.pamState.sddm.enabled)
                         ? "Active in /etc/pam.d/sddm"
                         : "Inactive in /etc/pam.d/sddm"
            checked: !!root.cfg.enable_sddm
            onToggled: function(val) { root.saveConfigPatch({ enable_sddm: val }, "Updated SDDM PAM preference (click Apply PAM)"); }
        }

        SettingsToggleRow {
            label: "Terminal sudo"
            description: (root.pamState.sudo && root.pamState.sudo.enabled)
                         ? "Active in /etc/pam.d/sudo"
                         : "Inactive in /etc/pam.d/sudo"
            checked: !!root.cfg.enable_sudo
            onToggled: function(val) { root.saveConfigPatch({ enable_sudo: val }, "Updated sudo PAM preference (click Apply PAM)"); }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            StyledRect {
                variant: "focus"
                hovered: applyPamMouse.containsMouse
                opacity: (!root.busy && !root.enrolling) ? 1.0 : 0.5
                implicitHeight: 34
                implicitWidth: applyPamTxt.implicitWidth + 24
                radius: 10

                Text {
                    id: applyPamTxt
                    anchors.centerIn: parent
                    text: root.busy ? "Applying…" : "Apply System PAM Policy (pkexec)"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentForeground
                }

                MouseArea {
                    id: applyPamMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy && !root.enrolling
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.applyPamPolicy()
                }
            }

            Text {
                Layout.fillWidth: true
                text: "Originals are backed up to /etc/pam.d/*.sidr-backup before updating."
                font.family: Tokens.fontSans
                font.pixelSize: 10
                color: Tokens.textSecondary
                wrapMode: Text.WordWrap
            }
        }
    }
}
