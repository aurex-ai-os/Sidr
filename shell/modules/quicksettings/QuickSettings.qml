pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pipewire
import "../../themes"
import "../../components"

PanelWindow {
    id: qs

    property var configStore: null
    property var notificationService: null
    property bool open: false
    property bool _shown: false
    property bool wifiExpanded: false
    property bool wifiScanning: false
    property string wifiStatusMsg: ""

    property int cpuPct: 0
    property int ramPct: 0
    property string ramText: "--"
    property int gpuPct: 0
    property int gpuTemp: 0
    property bool gpuAvailable: false
    property real _prevTotal: 0
    property real _prevIdle: 0

    signal captureRequested()
    signal settingsRequested()
    signal lockRequested()

    property string netStatusText: "Checking..."
    property string activeConnName: ""
    property string activeIpAddress: ""
    property bool netOnline: false
    property bool wifiAdapterAvailable: false
    property bool wifiConnected: false
    property string wifiDeviceName: ""
    property var wifiNetworks: []

    function refreshNetworkInfo() {
        if (!nmPoll.running) nmPoll.running = true;
        if (!ipPoll.running) ipPoll.running = true;
    }

    function refreshWifi(rescan) {
        qs.wifiScanning = true;
        qs.wifiStatusMsg = rescan ? "Scanning networks..." : "";
        wifiListProc.command = rescan
            ? ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list", "--rescan", "yes"]
            : ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list"];
        if (wifiListProc.running) return;
        wifiListProc.running = true;
    }

    function splitNmcliTerse(line) {
        const fields = [];
        let value = "";
        let escaped = false;
        for (let i = 0; i < line.length; i++) {
            const ch = line.charAt(i);
            if (escaped) {
                value += ch;
                escaped = false;
            } else if (ch === "\\") {
                escaped = true;
            } else if (ch === ":") {
                fields.push(value);
                value = "";
            } else {
                value += ch;
            }
        }
        if (escaped) value += "\\";
        fields.push(value);
        return fields;
    }

    function retryWifi() {
        if (!qs.wifiAdapterAvailable || !qs.wifiDeviceName || wifiActionProc.running) return;
        qs.wifiStatusMsg = "Reconnecting to Wi-Fi...";
        wifiActionProc._errText = "";
        wifiActionProc.command = ["nmcli", "device", "connect", qs.wifiDeviceName];
        wifiActionProc.running = true;
    }

    function show() {
        qsCloseTimer.stop();
        qs.open = true;
        qs._shown = true;
        qs.refreshNetworkInfo();
        if (qs.wifiExpanded) {
            qs.refreshWifi(false);
        }
        Qt.callLater(function() {
            qsRoot.forceActiveFocus();
        });
    }

    function showWifi() {
        qs.wifiExpanded = true;
        qs.show();
    }

    function hide() {
        qs._shown = false;
        if (Tokens.reducedMotion) {
            qs.open = false;
        } else {
            qsCloseTimer.restart();
        }
    }

    function toggle() {
        if (qs.open && qs._shown) qs.hide(); else qs.show();
    }

    Timer {
        id: qsCloseTimer
        interval: Tokens.animFast
        repeat: false
        onTriggered: {
            if (!qs._shown) qs.open = false;
        }
    }

    function signalIcon(sig) {
        if (sig >= 75) return "󰤨";
        if (sig >= 50) return "󰤥";
        if (sig >= 25) return "󰤢";
        return "󰤟";
    }

    function toggleWifiConnection(net) {
        if (!net || !net.ssid || !qs.wifiAdapterAvailable || wifiActionProc.running) return;
        wifiActionProc._errText = "";
        if (net.inUse) {
            qs.wifiStatusMsg = "Disconnecting " + net.ssid + "...";
            wifiActionProc.command = ["nmcli", "device", "disconnect", qs.wifiDeviceName];
        } else {
            qs.wifiStatusMsg = "Connecting to " + net.ssid + "...";
            wifiActionProc.command = ["nmcli", "dev", "wifi", "connect", net.ssid, "ifname", qs.wifiDeviceName];
        }
        wifiActionProc.running = true;
    }

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : []
    }

    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: audioSink !== null && audioSink.ready && audioSink.audio !== null
    readonly property real audioVol: audioReady ? Math.max(0, Math.min(1, audioSink.audio.volume || 0)) : 0
    readonly property bool audioMuted: audioReady ? audioSink.audio.muted : false
    readonly property int audioPercent: Math.round(audioVol * 100)
    readonly property string audioSinkName: {
        if (!qs.audioSink) return "No Output Device";
        return qs.audioSink.description || qs.audioSink.nickname || qs.audioSink.name || "Default Audio Output";
    }

    Process {
        id: nmPoll
        command: ["nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device", "status"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                let status = "Disconnected";
                let conn = "";
                let online = false;
                let hasWifi = false;
                let wifiConnected = false;
                let wifiDevice = "";
                for (let i = 0; i < lines.length; i++) {
                    const parts = qs.splitNmcliTerse(lines[i]);
                    if (parts.length < 4) continue;
                    const device = parts[0];
                    const type = parts[1];
                    const state = parts[2];
                    const connection = parts.slice(3).join(":");
                    if (type === "wifi") {
                        hasWifi = true;
                        if (wifiDevice === "" || state === "connected") wifiDevice = device;
                        if (state === "connected") wifiConnected = true;
                    }
                    if (state === "connected") {
                        online = true;
                        if (conn === "") {
                            conn = connection || device;
                            status = type + " · " + conn;
                        }
                    }
                }
                qs.netOnline = online;
                qs.activeConnName = conn;
                qs.netStatusText = status;
                qs.wifiAdapterAvailable = hasWifi;
                qs.wifiConnected = wifiConnected;
                qs.wifiDeviceName = wifiDevice;
                if (!hasWifi) {
                    qs.wifiNetworks = [];
                    if (!wifiActionProc.running) qs.wifiStatusMsg = "Wi-Fi adapter not detected; waiting for it to return...";
                } else if (qs.wifiStatusMsg.indexOf("adapter not detected") >= 0) {
                    qs.wifiStatusMsg = "";
                    if (qs.wifiExpanded) qs.refreshWifi(false);
                }
            }
        }
    }

    Process {
        id: ipPoll
        command: ["nmcli", "-t", "-f", "GENERAL.STATE,IP4.ADDRESS", "dev", "show"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                let ip = "";
                let inConnectedBlock = false;
                for (let i = 0; i < lines.length; i++) {
                    const line = lines[i];
                    if (line.startsWith("GENERAL.STATE:")) {
                        inConnectedBlock = line.includes("100 (connected)") && !line.includes("externally");
                    } else if (inConnectedBlock && line.startsWith("IP4.ADDRESS")) {
                        const val = line.split(":").slice(1).join(":").trim();
                        if (val !== "" && !val.startsWith("127.")) {
                            ip = val;
                            break;
                        }
                    }
                }
                qs.activeIpAddress = ip;
            }
        }
    }

    Process {
        id: wifiListProc
        command: ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const bySsid = {};
                const ordered = [];

                for (let i = 0; i < lines.length; i++) {
                    const raw = lines[i];
                    if (!raw) continue;
                    const parts = qs.splitNmcliTerse(raw);
                    if (parts.length < 4) continue;
                    const inUse = parts[0].trim() === "*";
                    const ssid = parts[1].trim();
                    if (ssid === "") continue;
                    const signal = parseInt(parts[2], 10) || 0;
                    const security = parts.slice(3).join(":").trim() || "Open";

                    const existing = bySsid[ssid];
                    if (!existing || inUse || (!existing.inUse && signal > existing.signal)) {
                        bySsid[ssid] = {
                            inUse: inUse,
                            ssid: ssid,
                            signal: signal,
                            security: security
                        };
                    }
                }

                for (const key in bySsid) {
                    ordered.push(bySsid[key]);
                }
                ordered.sort(function(a, b) {
                    if (a.inUse !== b.inUse) return a.inUse ? -1 : 1;
                    return b.signal - a.signal;
                });

                qs.wifiNetworks = ordered;
                qs.wifiScanning = false;
                if (qs.wifiStatusMsg === "Scanning networks...") {
                    qs.wifiStatusMsg = "";
                }
            }
        }
        onExited: function(exitCode) {
            qs.wifiScanning = false;
            if (exitCode !== 0 && qs.wifiAdapterAvailable && qs.wifiStatusMsg === "") {
                qs.wifiStatusMsg = "Could not scan Wi-Fi networks; try Scan again.";
            }
        }
    }

    Process {
        id: wifiActionProc
        command: ["true"]
        running: false
        property string _errText: ""

        stderr: StdioCollector {
            onStreamFinished: wifiActionProc._errText = (text || "").trim()
        }

        onExited: function(exitCode) {
            if (exitCode !== 0) {
                qs.wifiStatusMsg = wifiActionProc._errText || "Connection failed (check the saved profile and credentials)";
            } else {
                qs.wifiStatusMsg = "";
            }
            wifiActionProc._errText = "";
            qs.refreshNetworkInfo();
            qs.refreshWifi(false);
        }
    }

    Timer {
        interval: 4000
        running: qs.open
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            qs.refreshNetworkInfo();
            if (qs.wifiExpanded && !wifiListProc.running && !qs.wifiScanning) {
                qs.refreshWifi(false);
            }
        }
    }

    Process {
        id: telemetryProc
        command: [
            "sh",
            "-c",
            "head -n1 /proc/stat; awk '/MemTotal|MemAvailable/ {print $1, $2}' /proc/meminfo; nvidia-smi --query-gpu=utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>/dev/null || echo 'NA,NA'"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                if (lines.length < 3) return;

                const cpuParts = lines[0].trim().split(/\s+/);
                if (cpuParts.length >= 5 && cpuParts[0] === "cpu") {
                    let total = 0;
                    for (let i = 1; i < cpuParts.length; i++) {
                        total += parseFloat(cpuParts[i]) || 0;
                    }
                    const idle = (parseFloat(cpuParts[4]) || 0) + (parseFloat(cpuParts[5]) || 0);
                    if (qs._prevTotal > 0 && total > qs._prevTotal) {
                        const dt = total - qs._prevTotal;
                        const di = idle - qs._prevIdle;
                        qs.cpuPct = Math.max(0, Math.min(100, Math.round((1 - di / dt) * 100)));
                    }
                    qs._prevTotal = total;
                    qs._prevIdle = idle;
                }

                let memTotalKb = 0;
                let memAvailKb = 0;
                for (let j = 1; j < lines.length; j++) {
                    const line = lines[j];
                    if (line.startsWith("MemTotal:")) {
                        memTotalKb = parseFloat(line.split(/\s+/)[1]) || 0;
                    } else if (line.startsWith("MemAvailable:")) {
                        memAvailKb = parseFloat(line.split(/\s+/)[1]) || 0;
                    }
                }
                if (memTotalKb > 0) {
                    const usedKb = Math.max(0, memTotalKb - memAvailKb);
                    qs.ramPct = Math.round((usedKb / memTotalKb) * 100);
                    const usedGib = (usedKb / 1048576).toFixed(1);
                    qs.ramText = usedGib + " GiB";
                }

                const gpuLine = lines[lines.length - 1].trim();
                const gpuParts = gpuLine.split(",");
                if (gpuParts.length >= 2 && gpuParts[0].trim() !== "NA") {
                    const u = parseFloat(gpuParts[0]);
                    const t = parseFloat(gpuParts[1]);
                    if (!isNaN(u) && !isNaN(t)) {
                        qs.gpuAvailable = true;
                        qs.gpuPct = Math.max(0, Math.min(100, Math.round(u)));
                        qs.gpuTemp = Math.round(t);
                    }
                }
            }
        }
    }

    Timer {
        interval: 2500
        running: qs.open
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!telemetryProc.running) {
                telemetryProc.running = true;
            }
        }
    }

    visible: qs.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-quicksettings"
    WlrLayershell.keyboardFocus: qs.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: qsRoot
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            qs.hide();
        }

        MouseArea {
            anchors.fill: parent
            onClicked: qs.hide()
        }

        StyledRect {
            width: Math.min(380, parent.width - Tokens.spaceLg * 2)
            implicitHeight: qsCol.implicitHeight + Tokens.spaceLg * 2
            variant: "popup"
            anchors {
                top: parent.top
                right: parent.right
                topMargin: Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
                rightMargin: Tokens.panelMarginSide
            }
            opacity: qs._shown ? 1.0 : 0.0
            scale: qs._shown ? 1.0 : 0.95
            transformOrigin: Item.TopRight

            transform: Translate {
                y: qs._shown ? 0 : -10
                Behavior on y {
                    enabled: !Tokens.reducedMotion
                    NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                }
            }

            Behavior on implicitHeight {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                id: qsCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd

                // HEADER: User/Host Info + Quick Action Icons
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    ColumnLayout {
                        spacing: 1
                        Text {
                            text: (Quickshell.env("USER") || "hell") + " · Garuda Mokka"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            font.weight: Font.Bold
                            color: Tokens.text
                        }
                        Text {
                            text: "Hyprland · " + Tokens.themeDisplayName
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: Tokens.subtext1
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Screenshot & Recording Panel Trigger
                    StyledRect {
                        variant: "internal"
                        hovered: shotIconMouse.containsMouse
                        implicitWidth: 28
                        implicitHeight: 28

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "camera"
                            size: 14
                            color: shotIconMouse.containsMouse ? Tokens.text : Tokens.subtext1
                        }

                        MouseArea {
                            id: shotIconMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: qs.captureRequested()
                        }
                    }

                    // Lock
                    StyledRect {
                        variant: "internal"
                        hovered: lockIconMouse.containsMouse
                        implicitWidth: 28
                        implicitHeight: 28

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "lock"
                            size: 14
                            color: lockIconMouse.containsMouse ? Tokens.text : Tokens.subtext1
                        }

                        MouseArea {
                            id: lockIconMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                qs.hide();
                                qs.lockRequested();
                            }
                        }
                    }

                    // Reload Shell
                    StyledRect {
                        variant: "internal"
                        hovered: reloadIconMouse.containsMouse
                        implicitWidth: 28
                        implicitHeight: 28

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "refresh"
                            size: 14
                            color: reloadIconMouse.containsMouse ? Tokens.text : Tokens.subtext1
                        }

                        MouseArea {
                            id: reloadIconMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                qs.hide();
                                Quickshell.reload(false);
                            }
                        }
                    }

                    // Close
                    StyledRect {
                        variant: "internal"
                        hovered: closeBtnMouse.containsMouse
                        implicitWidth: 28
                        implicitHeight: 28

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 13
                            color: closeBtnMouse.containsMouse ? Tokens.text : Tokens.subtext1
                        }

                        MouseArea {
                            id: closeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: qs.hide()
                        }
                    }
                }

                // EXPANDABLE WI-FI PANEL
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: wifiCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"

                    ColumnLayout {
                        id: wifiCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSm

                            MonoIcon {
                                name: qs.wifiAdapterAvailable && qs.wifiConnected ? "wifi" : "wifi-off"
                                size: 16
                                color: qs.wifiAdapterAvailable && qs.wifiConnected ? Tokens.green : Tokens.red
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: !qs.wifiAdapterAvailable
                                          ? "Wi-Fi adapter not detected"
                                          : (qs.wifiConnected ? qs.netStatusText : "Wi-Fi Disconnected")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    font.weight: Font.DemiBold
                                    color: Tokens.text
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: qs.activeIpAddress !== "" ? ("IP: " + qs.activeIpAddress) : "Tap to manage Wi-Fi"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.features: ({ "tnum": 1 })
                                    color: Tokens.subtext0
                                }
                            }

                            StyledRect {
                                variant: qs.wifiExpanded ? "focus" : "pill"
                                hovered: wifiExpandMouse.containsMouse
                                implicitWidth: 28
                                implicitHeight: 24

                                Text {
                                    anchors.centerIn: parent
                                    text: qs.wifiExpanded ? "󰅃" : "󰅀"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: Tokens.fontSizeSm
                                    color: qs.wifiExpanded ? Tokens.accentText : Tokens.subtext1
                                }

                                MouseArea {
                                    id: wifiExpandMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        qs.wifiExpanded = !qs.wifiExpanded;
                                        if (qs.wifiExpanded) {
                                            qs.refreshWifi(false);
                                        }
                                    }
                                }
                            }
                        }

                        // Inline Wi-Fi List Drawer
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: qs.wifiExpanded
                            spacing: Tokens.spaceXs

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 1
                                color: Tokens.surface1
                            }

                            RowLayout {
                                Layout.fillWidth: true

                                Text {
                                    text: qs.wifiStatusMsg !== "" ? qs.wifiStatusMsg : "Available Networks"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: qs.wifiStatusMsg !== "" ? Tokens.yellow : Tokens.subtext0
                                }

                                Item { Layout.fillWidth: true }

                                StyledRect {
                                    variant: "pill"
                                    hovered: scanMouse.containsMouse
                                    implicitHeight: 22
                                    implicitWidth: scanLabel.implicitWidth + Tokens.spaceSm * 2

                                    Text {
                                        id: scanLabel
                                        anchors.centerIn: parent
                                        text: qs.wifiScanning ? "Scanning..." : "󰑓 Scan"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                        color: Tokens.accentMauve
                                    }

                                    MouseArea {
                                        id: scanMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: qs.refreshWifi(true)
                                    }
                                }

                                StyledRect {
                                    visible: qs.wifiAdapterAvailable && !qs.wifiConnected
                                    variant: "pill"
                                    hovered: retryMouse.containsMouse
                                    implicitHeight: 22
                                    implicitWidth: retryLabel.implicitWidth + Tokens.spaceSm * 2

                                    Text {
                                        id: retryLabel
                                        anchors.centerIn: parent
                                        text: wifiActionProc.running ? "Reconnecting..." : "Reconnect"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        color: Tokens.accentBlue
                                    }

                                    MouseArea {
                                        id: retryMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        enabled: !wifiActionProc.running
                                        onClicked: qs.retryWifi()
                                    }
                                }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.min(168, Math.max(40, qs.wifiNetworks.length * 40))
                                clip: true
                                spacing: 4
                                model: qs.wifiNetworks

                                delegate: StyledRect {
                                    id: netRowItem
                                    required property var modelData
                                    width: ListView.view.width
                                    height: 36
                                    variant: netRowItem.modelData.inUse ? "pill" : "bar"
                                    hovered: wifiRowMouse.containsMouse
                                    border.color: netRowItem.modelData.inUse ? Tokens.green : Tokens.surface1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: Tokens.spaceSm
                                        anchors.rightMargin: Tokens.spaceSm
                                        spacing: Tokens.spaceSm

                                        Text {
                                            text: qs.signalIcon(netRowItem.modelData.signal)
                                            font.family: Tokens.fontMono
                                            font.pixelSize: Tokens.fontSizeSm
                                            color: netRowItem.modelData.inUse ? Tokens.green : Tokens.accentBlue
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: netRowItem.modelData.ssid
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: netRowItem.modelData.inUse ? Font.Bold : Font.Medium
                                            color: Tokens.text
                                        }

                                        Text {
                                            text: netRowItem.modelData.inUse
                                                  ? "Connected"
                                                  : (netRowItem.modelData.security + " · " + netRowItem.modelData.signal + "%")
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 9
                                            color: netRowItem.modelData.inUse ? Tokens.green : Tokens.subtext0
                                        }
                                    }

                                    MouseArea {
                                        id: wifiRowMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: qs.toggleWifiConnection(netRowItem.modelData)
                                    }
                                }
                            }
                        }
                    }
                }

                // AUDIO SECTION (Slider + Mute + Active Sink Description + Scroll)
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: volCardCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"

                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(event) {
                            if (!qs.audioReady) return;
                            const step = event.angleDelta.y > 0 ? 0.05 : (event.angleDelta.y < 0 ? -0.05 : 0);
                            if (step === 0) return;
                            const cur = qs.audioSink.audio.volume || 0;
                            qs.audioSink.audio.volume = Math.max(0.0, Math.min(1.0, cur + step));
                            event.accepted = true;
                        }
                    }

                    ColumnLayout {
                        id: volCardCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSm

                            StyledRect {
                                variant: qs.audioMuted ? "pill" : "focus"
                                hovered: muteMouse.containsMouse
                                implicitHeight: 24
                                implicitWidth: muteRow.implicitWidth + Tokens.spaceSm

                                Row {
                                    id: muteRow
                                    anchors.centerIn: parent
                                    spacing: Tokens.spaceXs

                                    MonoIcon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: qs.audioMuted ? "volume-mute" : "volume-high"
                                        size: 13
                                        color: qs.audioMuted ? Tokens.red : Tokens.accentText
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: qs.audioMuted ? "Muted" : "Output"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                        color: qs.audioMuted ? Tokens.red : Tokens.accentText
                                    }
                                }

                                MouseArea {
                                    id: muteMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (qs.audioReady) {
                                            qs.audioSink.audio.muted = !qs.audioSink.audio.muted;
                                        }
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: qs.audioSinkName
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.subtext0
                            }

                            Text {
                                text: qs.audioReady ? (qs.audioPercent + "%") : "--"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: Tokens.text
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 20

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: 8
                                radius: Tokens.radiusPill
                                color: Tokens.surface1

                                Rectangle {
                                    height: parent.height
                                    width: qs.audioVol * parent.width
                                    radius: Tokens.radiusPill
                                    color: qs.audioMuted ? Tokens.overlay0 : Tokens.accentMauve
                                }

                                Rectangle {
                                    width: 14
                                    height: 14
                                    radius: 7
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: Math.max(0, Math.min(parent.width - width, qs.audioVol * parent.width - width / 2))
                                    color: Tokens.text
                                    border.width: 2
                                    border.color: Tokens.accentMauve
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                function setFromMouse(mx) {
                                    if (!qs.audioReady || width <= 0) return;
                                    qs.audioSink.audio.volume = Math.max(0, Math.min(1, mx / width));
                                }
                                onPressed: function(mouse) { setFromMouse(mouse.x); }
                                onPositionChanged: function(mouse) {
                                    if (pressed) setFromMouse(mouse.x);
                                }
                            }
                        }
                    }
                }

                // SYSTEM TELEMETRY (monochrome + soft accent bars inside Quick Settings)
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: telQsCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"

                    ColumnLayout {
                        id: telQsCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceXs

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSm

                            MonoIcon {
                                name: "cpu"
                                size: 14
                                color: Tokens.subtext1
                            }
                            Text {
                                text: "CPU"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                color: Tokens.subtext1
                                Layout.preferredWidth: 34
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 4
                                radius: Tokens.radiusPill
                                color: Tokens.surface0

                                Rectangle {
                                    height: parent.height
                                    width: (qs.cpuPct / 100.0) * parent.width
                                    radius: Tokens.radiusPill
                                    color: Tokens.accentLavender
                                    Behavior on width { NumberAnimation { duration: Tokens.animFast } }
                                }
                            }
                            Text {
                                text: qs.cpuPct + "%"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: Tokens.text
                                horizontalAlignment: Text.AlignRight
                                Layout.preferredWidth: 36
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSm

                            MonoIcon {
                                name: "ram"
                                size: 14
                                color: Tokens.subtext1
                            }
                            Text {
                                text: "RAM"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                color: Tokens.subtext1
                                Layout.preferredWidth: 34
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 4
                                radius: Tokens.radiusPill
                                color: Tokens.surface0

                                Rectangle {
                                    height: parent.height
                                    width: (qs.ramPct / 100.0) * parent.width
                                    radius: Tokens.radiusPill
                                    color: Tokens.accentMauve
                                    Behavior on width { NumberAnimation { duration: Tokens.animFast } }
                                }
                            }
                            Text {
                                text: qs.ramText + " · " + qs.ramPct + "%"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: Tokens.text
                                horizontalAlignment: Text.AlignRight
                                Layout.preferredWidth: 82
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            visible: qs.gpuAvailable
                            spacing: Tokens.spaceSm

                            MonoIcon {
                                name: "gpu"
                                size: 14
                                color: qs.gpuTemp >= 78 ? Tokens.red : Tokens.subtext1
                            }
                            Text {
                                text: "GPU"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                color: Tokens.subtext1
                                Layout.preferredWidth: 34
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 4
                                radius: Tokens.radiusPill
                                color: Tokens.surface0

                                Rectangle {
                                    height: parent.height
                                    width: (qs.gpuPct / 100.0) * parent.width
                                    radius: Tokens.radiusPill
                                    color: qs.gpuTemp >= 78 ? Tokens.red : Tokens.accentLavender
                                    Behavior on width { NumberAnimation { duration: Tokens.animFast } }
                                }
                            }
                            Text {
                                text: qs.gpuPct + "% · " + qs.gpuTemp + "°C"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: qs.gpuTemp >= 78 ? Tokens.red : Tokens.text
                                horizontalAlignment: Text.AlignRight
                                Layout.preferredWidth: 82
                            }
                        }
                    }
                }

                // RYOKU LIVE THEME & BAR LAYOUT SWITCHER
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: themeCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"

                    ColumnLayout {
                        id: themeCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        Text {
                            text: "THEME & LAYOUT"
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: Tokens.subtext0
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceXs

                            Repeater {
                                model: [
                                    { id: "mokka", label: "Mokka" },
                                    { id: "ryoku-noir", label: "Ryoku Noir" },
                                    { id: "nord-slate", label: "Nord Slate" }
                                ]

                                delegate: StyledRect {
                                    id: presetBtn
                                    required property var modelData
                                    readonly property bool selected: Tokens.themePreset === presetBtn.modelData.id
                                    Layout.fillWidth: true
                                    implicitHeight: 28
                                    variant: presetBtn.selected ? "focus" : "pill"
                                    active: presetBtn.selected
                                    hovered: presetMouse.containsMouse

                                    Text {
                                        anchors.centerIn: parent
                                        text: presetBtn.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        font.weight: presetBtn.selected ? Font.Bold : Font.Medium
                                        color: presetBtn.selected ? Tokens.accentText : Tokens.text
                                    }

                                    MouseArea {
                                        id: presetMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (qs.configStore) {
                                                qs.configStore.themePreset = presetBtn.modelData.id;
                                            } else {
                                                Tokens.themePreset = presetBtn.modelData.id;
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceXs

                            Repeater {
                                model: [
                                    { id: "minimal-pills", label: "Minimal Pills" },
                                    { id: "liquid", label: "Liquid Bar" },
                                    { id: "ricelin", label: "Ricelin" }
                                ]

                                delegate: StyledRect {
                                    id: barBtn
                                    required property var modelData
                                    readonly property bool selected: qs.configStore
                                                                     ? (qs.configStore.barStyle === barBtn.modelData.id)
                                                                     : (barBtn.modelData.id === "minimal-pills")
                                    Layout.fillWidth: true
                                    implicitHeight: 26
                                    variant: barBtn.selected ? "focus" : "pill"
                                    active: barBtn.selected
                                    hovered: barMouse.containsMouse

                                    Text {
                                        anchors.centerIn: parent
                                        text: barBtn.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        font.weight: barBtn.selected ? Font.Bold : Font.Medium
                                        color: barBtn.selected ? Tokens.accentText : Tokens.text
                                    }

                                    MouseArea {
                                        id: barMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (qs.configStore) {
                                                qs.configStore.barStyle = barBtn.modelData.id;
                                                qs.configStore.saveConfig();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // TOGGLES: DND + Reduced Motion + Desktop Widgets + Auto-Hide Dock
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: Tokens.spaceXs
                    rowSpacing: Tokens.spaceXs

                    StyledRect {
                        id: dndTile
                        readonly property bool dnd: qs.notificationService ? qs.notificationService.dndEnabled : false
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: dndTile.dnd ? "focus" : "internal"
                        active: dndTile.dnd
                        hovered: dndTileMouse.containsMouse

                        Row {
                            anchors.centerIn: parent
                            spacing: Tokens.spaceXs

                            MonoIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: dndTile.dnd ? "bell-off" : "bell"
                                size: 13
                                color: dndTile.dnd ? Tokens.accentText : Tokens.text
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "DND"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                color: dndTile.dnd ? Tokens.accentText : Tokens.text
                            }
                        }

                        MouseArea {
                            id: dndTileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (qs.notificationService) qs.notificationService.toggleDnd();
                            }
                        }
                    }

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: Tokens.reducedMotion ? "focus" : "internal"
                        active: Tokens.reducedMotion
                        hovered: motionTileMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: Tokens.reducedMotion ? "Motion: Low" : "Motion: Full"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Bold
                            color: Tokens.reducedMotion ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: motionTileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const next = !Tokens.reducedMotion;
                                if (qs.configStore) {
                                    qs.configStore.setReducedMotion(next);
                                } else {
                                    Tokens.reducedMotion = next;
                                }
                            }
                        }
                    }

                    StyledRect {
                        id: widgetsTile
                        readonly property bool on: qs.configStore ? qs.configStore.showDesktopWidgets : true
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: widgetsTile.on ? "focus" : "internal"
                        active: widgetsTile.on
                        hovered: widgetsMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: "Widgets"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Bold
                            color: widgetsTile.on ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: widgetsMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (qs.configStore) {
                                    qs.configStore.setShowDesktopWidgets(!qs.configStore.showDesktopWidgets);
                                }
                            }
                        }
                    }

                    StyledRect {
                        id: dockAutoHideTile
                        readonly property bool on: qs.configStore ? qs.configStore.dockAutoHide : true
                        Layout.fillWidth: true
                        implicitHeight: 34
                        variant: dockAutoHideTile.on ? "focus" : "internal"
                        active: dockAutoHideTile.on
                        hovered: dockAutoHideMouse.containsMouse

                        Text {
                            anchors.centerIn: parent
                            text: dockAutoHideTile.on ? "Dock: Dodge" : "Dock: Pinned"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Bold
                            color: dockAutoHideTile.on ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: dockAutoHideMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (qs.configStore) {
                                    qs.configStore.setDockAutoHide(!qs.configStore.dockAutoHide);
                                }
                            }
                        }
                    }
                }

                // All Settings Window Launcher
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 34
                    variant: "pill"
                    hovered: allSettingsMouse.containsMouse

                    Row {
                        anchors.centerIn: parent
                        spacing: Tokens.spaceXs

                        MonoIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "settings"
                            size: 14
                            color: allSettingsMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "All Settings..."
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                    }

                    MouseArea {
                        id: allSettingsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: qs.settingsRequested()
                    }
                }
            }
        }
    }
}
