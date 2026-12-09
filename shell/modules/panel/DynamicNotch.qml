pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"
import "./notch"
import "../notifications"

Item {
    id: notch

    property var configStore: null
    property var notificationService: null
    property var kdeConnectService: null
    property var brightnessService: null
    property int screenWidth: 1920
    property string clockFormat: "HH:mm"
    property bool pinned: false
    property bool pillHovered: false
    property bool hubHovered: false
    property bool _hoverBridge: false
    property int activeTabIndex: 0 // 0: Home, 1: Calendar, 2: Focus, 3: Scratchpad, 4: KDE Connect, 5: Power

    // Focus timer state (shared with collapsed top-center pill)
    property bool timerRunning: false
    property bool timerPaused: false
    property int timerTotalSecs: 1500
    property int timerRemainingSecs: 1500
    property string activePresetLabel: "Focus"
    property bool autoCycleRounds: true
    property int completedFocusRounds: 0

    // Shared scratchpad state synced across Home + Scratchpad views
    readonly property string dataDir: (Quickshell.env("HOME") || "/home/hell") + "/.local/share/ai-native-shell"
    readonly property string scratchpadPath: notch.dataDir + "/scratchpad.md"
    property string scratchpadText: ""
    property bool scratchpadDirty: false

    // Profile & Quick-Toggle state (refreshed on expand — zero idle polling)
    readonly property string userName: Quickshell.env("USER") || "hell"
    readonly property string displayName: notch.userName.length > 0
                                          ? (notch.userName.charAt(0).toUpperCase() + notch.userName.slice(1))
                                          : "User"
    property string hostName: "linux"
    property string uptimeText: "0m"
    property string faceUrl: ""

    property bool wifiEnabled: true
    property string wifiSubtext: "Checking"
    property bool bluetoothAvailable: false
    property bool bluetoothEnabled: false
    readonly property bool caffeineActive: notch.configStore ? notch.configStore.caffeineEnabled : false
    property bool nightLightAvailable: true
    property bool nightLightUseHyprsunset: false
    readonly property bool nightLightActive: notch.configStore ? notch.configStore.nightLightEnabled : false

    // Cached Weather (configured from ConfigStore: default Udaipur)
    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string weatherCacheDir: notch.homeDir + "/.cache/ai-native-shell"
    readonly property string weatherCachePath: notch.weatherCacheDir + "/notch-weather.json"
    readonly property string weatherCityName: (notch.configStore && notch.configStore.weatherLocation !== "")
                                              ? notch.configStore.weatherLocation
                                              : "Udaipur"
    readonly property real weatherLat: notch.configStore ? notch.configStore.weatherLat : 24.5854
    readonly property real weatherLon: notch.configStore ? notch.configStore.weatherLon : 73.7125
    readonly property string weatherLocationKey: notch.weatherCityName + "@" + notch.weatherLat.toFixed(3) + "," + notch.weatherLon.toFixed(3)
    readonly property string weatherApiUrl: "https://api.open-meteo.com/v1/forecast?latitude=" + notch.weatherLat
                                            + "&longitude=" + notch.weatherLon
                                            + "&current=temperature_2m,weather_code&timezone=auto"
    property real jaipurTempC: NaN
    property int jaipurWmoCode: -1

    signal askAiRequested()
    signal sendNoteToAiRequested(string noteText)
    signal settingsRequested()
    signal settingsBackgroundRequested()
    signal settingsTabRequested(string tabId)
    signal wifiRequested()
    signal bluetoothRequested()
    signal lockRequested()

    readonly property bool scratchpadFocused: homeTab.editorActiveFocus || overviewTab.editorActiveFocus
    readonly property bool expanded: notch.pinned
                                   || notch.pillHovered
                                   || notch.hubHovered
                                   || notch._hoverBridge
                                   || notch.scratchpadFocused
    readonly property int expandedCardHeight: hubWindow.targetTabHeight
    readonly property bool timerActiveOrPaused: notch.timerRunning || notch.timerPaused
    readonly property bool dndActive: notch.notificationService
                                      ? notch.notificationService.dndEnabled
                                      : (notch.configStore ? notch.configStore.doNotDisturb : false)
    readonly property int unreadCount: notch.notificationService ? notch.notificationService.unreadCount : 0
    readonly property int totalNotifCount: (notch.notificationService && notch.notificationService.historyItems)
                                           ? notch.notificationService.historyItems.length
                                           : 0
    property int _prevPopupCount: 0

    readonly property string activeSectionTitle: {
        if (notch.activeTabIndex === 1) return "Calendar";
        if (notch.activeTabIndex === 2) return "Focus";
        if (notch.activeTabIndex === 3) return "Scratchpad";
        if (notch.activeTabIndex === 4) return "KDE Connect";
        if (notch.activeTabIndex === 5) return "Power Menu";
        return "Home";
    }

    readonly property string wallpaperPath: (notch.configStore && notch.configStore.wallpaperPath !== "")
                                            ? notch.configStore.wallpaperPath
                                            : "/usr/share/wallpapers/City-Horizon/contents/images/1920x1080.jpg"

    readonly property string weatherSummaryText: {
        const tempPart = isNaN(notch.jaipurTempC) ? "—°C" : (Math.round(notch.jaipurTempC) + "°C");
        const c = notch.jaipurWmoCode;
        let cond = "";
        if (c === 0) cond = "Clear Sky";
        else if (c > 0 && c <= 2) cond = "Partly Cloudy";
        else if (c === 3) cond = "Overcast";
        else if (c === 45 || c === 48) cond = "Misty Fog";
        else if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) cond = "Rain Showers";
        else if (c >= 95) cond = "Thunderstorm";
        return notch.weatherCityName + " · " + tempPart + (cond !== "" ? (" · " + cond) : "");
    }

    function formatTimerBadge(secs) {
        const s = Math.max(0, Math.floor(secs));
        const m = Math.floor(s / 60);
        const rem = s % 60;
        return (m < 10 ? "0" + m : "" + m) + ":" + (rem < 10 ? "0" + rem : "" + rem);
    }

    function selectPreset(label, secs) {
        notch.timerRunning = false;
        notch.timerPaused = false;
        notch.activePresetLabel = label;
        notch.timerTotalSecs = secs;
        notch.timerRemainingSecs = secs;
    }

    function adjustTimerMinutes(deltaMins) {
        if (notch.timerRunning) return;
        const delta = deltaMins * 60;
        const base = notch.timerPaused ? notch.timerRemainingSecs : notch.timerTotalSecs;
        const nextSecs = Math.max(60, Math.min(5400, base + delta));
        if (notch.timerPaused) {
            notch.timerRemainingSecs = nextSecs;
            if (nextSecs > notch.timerTotalSecs) {
                notch.timerTotalSecs = nextSecs;
            }
        } else {
            notch.timerTotalSecs = nextSecs;
            notch.timerRemainingSecs = nextSecs;
        }
    }

    function toggleTimerStartPause() {
        if (notch.timerRunning) {
            notch.timerRunning = false;
            notch.timerPaused = true;
        } else {
            if (notch.timerRemainingSecs <= 0) {
                notch.timerRemainingSecs = notch.timerTotalSecs;
            }
            notch.timerPaused = false;
            notch.timerRunning = true;
        }
    }

    function resetTimer() {
        notch.timerRunning = false;
        notch.timerPaused = false;
        notch.timerRemainingSecs = notch.timerTotalSecs;
    }

    function updateScratchpadDraft(nextText) {
        notch.scratchpadText = nextText;
        notch.scratchpadDirty = true;
        saveTimer.restart();
    }

    function flushScratchpadSave() {
        saveTimer.stop();
        padFile.setText(notch.scratchpadText);
        notch.scratchpadDirty = false;
    }

    function clearScratchpad() {
        saveTimer.stop();
        notch.scratchpadText = "";
        padFile.setText("");
        notch.scratchpadDirty = false;
    }

    function collapseHub() {
        homeTab.clearFocus();
        overviewTab.clearFocus();
        notch.pinned = false;
        notch.pillHovered = false;
        notch.hubHovered = false;
        notch._hoverBridge = false;
    }

    function refreshSystemStatus() {
        if (!sysInfoProc.running) sysInfoProc.running = true;
        if (!togglesPollProc.running) togglesPollProc.running = true;
        if (notch.brightnessService) notch.brightnessService.refresh();
    }

    function toggleWifiRadio() {
        const target = notch.wifiEnabled ? "off" : "on";
        notch.wifiEnabled = !notch.wifiEnabled;
        toggleActionProc.command = ["nmcli", "radio", "wifi", target];
        toggleActionProc.running = true;
    }

    function toggleBluetoothRadio() {
        if (!notch.bluetoothAvailable) {
            notch.refreshSystemStatus();
            Quickshell.execDetached([
                "notify-send",
                "-a",
                "ai-native-shell",
                "Bluetooth",
                "No Bluetooth adapter detected on this PC. Connect a USB Bluetooth dongle to enable."
            ]);
            return;
        }
        const next = !notch.bluetoothEnabled;
        notch.bluetoothEnabled = next;
        toggleActionProc.command = next
            ? ["sh", "-c", "rfkill unblock bluetooth 2>/dev/null || true; bluetoothctl power on >/dev/null 2>&1 || true"]
            : ["sh", "-c", "bluetoothctl power off >/dev/null 2>&1 || true; rfkill block bluetooth 2>/dev/null || true"];
        toggleActionProc.running = true;
    }

    function openBluetoothSettings() {
        notch.collapseHub();
        notch.bluetoothRequested();
    }

    function toggleCaffeine() {
        if (notch.configStore) {
            notch.configStore.setCaffeineEnabled(!notch.configStore.caffeineEnabled);
        }
    }

    function toggleNightLight() {
        if (notch.configStore) {
            notch.configStore.setNightLightEnabled(!notch.configStore.nightLightEnabled);
            togglesRefreshTimer.restart();
        }
    }

    function toggleDndState() {
        if (notch.notificationService) {
            notch.notificationService.toggleDnd();
            if (notch.configStore) {
                notch.configStore.setDoNotDisturb(notch.notificationService.dndEnabled);
            }
        } else if (notch.configStore) {
            notch.configStore.setDoNotDisturb(!notch.configStore.doNotDisturb);
        }
    }

    onExpandedChanged: {
        if (notch.expanded) {
            notch.refreshSystemStatus();
            if (notch.activeTabIndex === 4 && notch.kdeConnectService) {
                notch.kdeConnectService.scan();
            }
        } else {
            homeTab.clearFocus();
            overviewTab.clearFocus();
        }
    }

    onActiveTabIndexChanged: {
        if (notch.activeTabIndex !== 0) homeTab.clearFocus();
        if (notch.activeTabIndex !== 3) overviewTab.clearFocus();
        if (notch.activeTabIndex === 4 && notch.kdeConnectService) {
            notch.kdeConnectService.scan();
        }
    }

    function applyWeatherJson(rawText, fromDisk) {
        const s = (rawText || "").trim();
        if (s === "") return false;
        try {
            const data = JSON.parse(s);
            if (fromDisk && (!data || data._location_key !== notch.weatherLocationKey)) {
                return false;
            }
            if (data && data.current) {
                if (data.current.temperature_2m !== undefined) {
                    notch.jaipurTempC = Number(data.current.temperature_2m);
                }
                if (data.current.weather_code !== undefined) {
                    notch.jaipurWmoCode = Math.round(Number(data.current.weather_code));
                }
            }
            if (fromDisk && data && data._cached_at_ms !== undefined) {
                const age = Date.now() - Number(data._cached_at_ms);
                return age >= 0 && age < 1800000;
            }
            return true;
        } catch (e) {
            return false;
        }
    }

    function fetchWeatherIfStale(force) {
        if (weatherFetchProc.running) return;
        if (!force) {
            const fresh = notch.applyWeatherJson(weatherCacheFile.text(), true);
            if (fresh) return;
        }
        weatherFetchProc.running = true;
    }

    onWeatherLocationKeyChanged: {
        notch.jaipurTempC = NaN;
        notch.jaipurWmoCode = -1;
        notch.fetchWeatherIfStale(true);
    }

    implicitWidth: pillRect.implicitWidth
    implicitHeight: 26

    Component.onCompleted: {
        ensureDirProc.running = true;
        notch.refreshSystemStatus();
        notch.fetchWeatherIfStale(false);
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // Shared scratchpad file watcher
    Process {
        id: ensureDirProc
        command: ["mkdir", "-p", notch.dataDir]
        running: false
        onExited: padFile.reload()
    }

    FileView {
        id: padFile
        path: notch.scratchpadPath
        watchChanges: true
        printErrors: false
        onFileChanged: padFile.reload()
        onLoaded: {
            const diskText = padFile.text();
            if (diskText !== notch.scratchpadText && !saveTimer.running) {
                notch.scratchpadText = diskText;
                notch.scratchpadDirty = false;
            }
        }
    }

    Timer {
        id: saveTimer
        interval: 400
        repeat: false
        onTriggered: {
            padFile.setText(notch.scratchpadText);
            notch.scratchpadDirty = false;
        }
    }

    // Hero banner profile/uptime probe (run on startup + notch expand)
    Process {
        id: sysInfoProc
        command: [
            "sh",
            "-c",
            "hostname 2>/dev/null || echo linux; awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0; for f in \"$HOME/.face\" \"$HOME/.face.icon\"; do if [ -f \"$f\" ]; then printf '%s' \"$f\"; break; fi; done"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").split("\n");
                if (lines.length >= 1 && lines[0].trim() !== "") {
                    notch.hostName = lines[0].trim();
                }
                if (lines.length >= 2) {
                    const secs = Math.max(0, parseInt(lines[1].trim(), 10) || 0);
                    const days = Math.floor(secs / 86400);
                    const hrs = Math.floor((secs % 86400) / 3600);
                    const mins = Math.floor((secs % 3600) / 60);
                    if (days > 0) notch.uptimeText = days + "d " + hrs + "h";
                    else if (hrs > 0) notch.uptimeText = hrs + "h " + mins + "m";
                    else notch.uptimeText = Math.max(1, mins) + "m";
                }
                const f = lines.length >= 3 ? lines[2].trim() : "";
                notch.faceUrl = f !== "" ? ("file://" + f) : "";
            }
        }
    }

    // Quick-toggle hardware & daemon state probe
    Process {
        id: togglesPollProc
        command: [
            "sh",
            "-c",
            "nmcli radio wifi 2>/dev/null || echo unknown; "
            + "nmcli -t -f TYPE,STATE,CONNECTION device 2>/dev/null | awk -F: '$2==\"connected\"{print $1\":\"$3; exit}'; "
            + "if [ -n \"$(ls -A /sys/class/bluetooth 2>/dev/null)\" ]; then echo 1; rfkill list bluetooth 2>/dev/null | grep -qi 'Soft blocked: yes' && echo 0 || echo 1; else echo 0; echo 0; fi; "
            + "if command -v hyprsunset >/dev/null 2>&1; then echo 1; pgrep -x hyprsunset >/dev/null 2>&1 && echo 1 || echo 0; else echo 0; hyprctl getoption decoration:screen_shader 2>/dev/null | grep -q 'nightlight.glsl' && echo 1 || echo 0; fi"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").split("\n");
                const wifiRadio = lines.length >= 1 ? lines[0].trim() : "unknown";
                const connLine = lines.length >= 2 ? lines[1].trim() : "";
                notch.wifiEnabled = (wifiRadio === "enabled");
                if (!notch.wifiEnabled) {
                    notch.wifiSubtext = "Radio Off";
                } else if (connLine !== "") {
                    const idx = connLine.indexOf(":");
                    notch.wifiSubtext = idx >= 0 ? connLine.slice(idx + 1) : connLine;
                } else {
                    notch.wifiSubtext = "Disconnected";
                }

                notch.bluetoothAvailable = (lines.length >= 3 && lines[2].trim() === "1");
                notch.bluetoothEnabled = (lines.length >= 4 && lines[3].trim() === "1");
                notch.nightLightUseHyprsunset = (lines.length >= 5 && lines[4].trim() === "1");
                notch.nightLightAvailable = true;
            }
        }
    }

    Process {
        id: toggleActionProc
        command: ["true"]
        running: false
        onExited: togglesRefreshTimer.restart()
    }

    Timer {
        id: togglesRefreshTimer
        interval: 260
        repeat: false
        onTriggered: {
            if (!togglesPollProc.running) togglesPollProc.running = true;
        }
    }

    FileView {
        id: weatherCacheFile
        path: notch.weatherCachePath
        watchChanges: false
        printErrors: false
        onLoaded: {
            const fresh = notch.applyWeatherJson(weatherCacheFile.text(), true);
            if (!fresh && !weatherFetchProc.running) {
                weatherFetchProc.running = true;
            }
        }
        onLoadFailed: {
            if (!weatherFetchProc.running) {
                weatherFetchProc.running = true;
            }
        }
    }

    Process {
        id: weatherFetchProc
        command: [
            "sh",
            "-c",
            "mkdir -p \"$1\" && tmp=$(mktemp \"$1/.notch-weather.XXXXXX\") && if curl -fsSL --max-time 8 \"$2\" -o \"$tmp\"; then python3 -c 'import json,sys,time; d=json.load(open(sys.argv[1])); d[\"_cached_at_ms\"]=int(time.time()*1000); d[\"_location_key\"]=sys.argv[3]; open(sys.argv[2],\"w\").write(json.dumps(d)); print(json.dumps(d))' \"$tmp\" \"$3\" \"$4\" && rm -f \"$tmp\"; else rm -f \"$tmp\"; fi",
            "sh",
            notch.weatherCacheDir,
            notch.weatherApiUrl,
            notch.weatherCachePath,
            notch.weatherLocationKey
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                if ((text || "").trim() !== "") {
                    notch.applyWeatherJson(text, false);
                }
            }
        }
    }

    Timer {
        interval: 1800000 // 30 minutes
        running: true
        repeat: true
        onTriggered: notch.fetchWeatherIfStale(true)
    }

    Timer {
        interval: 1000
        running: notch.timerRunning
        repeat: true
        onTriggered: {
            if (notch.timerRemainingSecs > 1) {
                notch.timerRemainingSecs--;
            } else {
                const finishedLabel = notch.activePresetLabel;
                Quickshell.execDetached([
                    "sh",
                    "-c",
                    "paplay /usr/share/sounds/ocean/stereo/alarm-clock-elapsed.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga 2>/dev/null || pw-play /usr/share/sounds/freedesktop/stereo/complete.oga 2>/dev/null || true"
                ]);

                if (notch.autoCycleRounds) {
                    if (finishedLabel === "Focus") {
                        notch.completedFocusRounds++;
                        const isLong = (notch.completedFocusRounds % 4) === 0;
                        notch.activePresetLabel = isLong ? "Long Break" : "Break";
                        notch.timerTotalSecs = isLong ? 900 : 300;
                        notch.timerRemainingSecs = notch.timerTotalSecs;
                        notch.timerRunning = true;
                        notch.timerPaused = false;
                        Quickshell.execDetached([
                            "notify-send",
                            "-a",
                            "ai-native-shell",
                            "Focus Round Complete",
                            "Time for a " + (isLong ? "15m Long Break." : "5m Break.")
                        ]);
                    } else {
                        notch.activePresetLabel = "Focus";
                        notch.timerTotalSecs = 1500;
                        notch.timerRemainingSecs = 1500;
                        notch.timerRunning = true;
                        notch.timerPaused = false;
                        Quickshell.execDetached([
                            "notify-send",
                            "-a",
                            "ai-native-shell",
                            finishedLabel + " Complete",
                            "Starting next 25m Focus round."
                        ]);
                    }
                } else {
                    notch.timerRunning = false;
                    notch.timerPaused = false;
                    notch.timerRemainingSecs = notch.timerTotalSecs;
                    Quickshell.execDetached([
                        "notify-send",
                        "-a",
                        "ai-native-shell",
                        "Focus Timer Complete",
                        finishedLabel + " session finished."
                    ]);
                }
            }
        }
    }

    Timer {
        id: closeGraceTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (!pillHoverHandler.hovered && !hubHoverHandler.hovered) {
                notch._hoverBridge = false;
            }
        }
    }

    // Compact Center Dynamic Island Pill (Notch Clock/Timer + Notification Bell in the same pill)
    Rectangle {
        id: pillRect
        anchors.centerIn: parent
        radius: 12
        color: notch.pinned
               ? Tokens.accent
               : (notch.pillHovered ? Tokens.hover : "transparent")
        implicitHeight: 24
        implicitWidth: pillRow.implicitWidth + Tokens.spaceMd * 2
        scale: pillClickMouse.pressed ? 0.95 : (notch.pillHovered ? 1.03 : 1.0)

        Behavior on scale {
            enabled: !Tokens.reducedMotion
            NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
        }

        Behavior on color {
            enabled: !Tokens.reducedMotion
            ColorAnimation { duration: Tokens.animFast }
        }

        Behavior on implicitWidth {
            enabled: !Tokens.reducedMotion
            NumberAnimation { duration: Tokens.animFast }
        }

        SequentialAnimation {
            id: bellShakeAnim
            NumberAnimation { target: bellIconWrap; property: "rotation"; to: -15; duration: 50; easing.type: Easing.OutQuad }
            NumberAnimation { target: bellIconWrap; property: "rotation"; to: 15; duration: 100; easing.type: Easing.InOutQuad }
            NumberAnimation { target: bellIconWrap; property: "rotation"; to: -10; duration: 80; easing.type: Easing.InOutQuad }
            NumberAnimation { target: bellIconWrap; property: "rotation"; to: 10; duration: 80; easing.type: Easing.InOutQuad }
            NumberAnimation { target: bellIconWrap; property: "rotation"; to: 0; duration: 50; easing.type: Easing.InQuad }
        }

        Connections {
            target: notch.notificationService
            function onActivePopupsChanged() {
                const count = notch.notificationService ? notch.notificationService.activePopups.length : 0;
                if (count > notch._prevPopupCount && !Tokens.reducedMotion) {
                    bellShakeAnim.restart();
                }
                notch._prevPopupCount = count;
            }
        }

        RowLayout {
            id: pillRow
            anchors.centerIn: parent
            spacing: Tokens.spaceSm

            Text {
                text: Qt.formatDateTime(clock.date, notch.clockFormat)
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: notch.pinned ? Tokens.accentForeground : Tokens.textPrimary
            }

            Rectangle {
                visible: notch.timerActiveOrPaused
                Layout.preferredHeight: 18
                Layout.preferredWidth: countdownRow.implicitWidth + 10
                radius: 9
                color: notch.pinned
                       ? Qt.rgba(0, 0, 0, 0.12)
                       : Qt.rgba(1, 1, 1, notch.timerRunning ? 0.16 : 0.08)

                Row {
                    id: countdownRow
                    anchors.centerIn: parent
                    spacing: 4

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 5
                        height: 5
                        radius: 2.5
                        color: notch.pinned
                               ? Tokens.accentForeground
                               : (notch.timerRunning ? Tokens.success : Tokens.warning)
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: notch.formatTimerBadge(notch.timerRemainingSecs)
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                        color: notch.pinned ? Tokens.accentForeground : Tokens.textPrimary
                    }
                }
            }

            // Subtle divider between Notch Clock and Notification Bell inside the shared pill
            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 12
                radius: 0.5
                color: notch.pinned ? Qt.rgba(0, 0, 0, 0.16) : Tokens.hover
            }

            // Notification Bell Icon + Unread Dot inside the same Notch Pill
            Item {
                id: notifBellSlot
                Layout.preferredWidth: 20
                Layout.preferredHeight: 20

                Item {
                    id: bellIconWrap
                    anchors.centerIn: parent
                    width: 14
                    height: 14

                    MonoIcon {
                        anchors.centerIn: parent
                        name: notch.dndActive ? "bell-off" : "bell"
                        size: 14
                        color: notch.pinned
                               ? Tokens.accentForeground
                               : (notch.dndActive
                                  ? Tokens.overlay0
                                  : (notch.pillHovered || notch.unreadCount > 0 ? Tokens.textPrimary : Tokens.textSecondary))
                    }
                }

                Rectangle {
                    visible: !notch.dndActive && notch.unreadCount > 0
                    width: 5
                    height: 5
                    radius: 2.5
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 2
                    anchors.rightMargin: 2
                    color: Tokens.yellow
                }

                MouseArea {
                    id: notifBellMouse
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton) {
                            notch.toggleDndState();
                        } else {
                            notch.pinned = !notch.pinned;
                            if (notch.pinned && notch.notificationService) {
                                notch.notificationService.markAllRead();
                            }
                        }
                    }
                }
            }
        }

        HoverHandler {
            id: pillHoverHandler
            onHoveredChanged: {
                notch.pillHovered = pillHoverHandler.hovered;
                if (pillHoverHandler.hovered) {
                    closeGraceTimer.stop();
                    notch._hoverBridge = true;
                } else {
                    closeGraceTimer.restart();
                }
            }
        }

        MouseArea {
            id: pillClickMouse
            anchors.fill: parent
            z: -1
            cursorShape: Qt.PointingHandCursor
            onClicked: notch.pinned = !notch.pinned
        }
    }

    // Expanded Obsidian Bento Dashboard + Separate Notification Panel side-by-side
    PanelWindow {
        id: hubWindow

        function heightForTab(idx) {
            if (idx === 0) return 454;
            if (idx === 1) return 372;
            if (idx === 2) return 244;
            if (idx === 4) return 316;
            if (idx === 5) return 268;
            return 286;
        }

        readonly property int targetTabHeight: hubWindow.heightForTab(notch.activeTabIndex)
        readonly property int panelGap: 12
        readonly property int hubWidth: Math.min(684, Math.max(500, Math.round((notch.screenWidth - 48) * 0.64)))
        readonly property int notifWidth: Math.min(368, Math.max(280, notch.screenWidth - 48 - hubWidth - panelGap))

        visible: notch.expanded
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        implicitWidth: hubWindow.hubWidth + hubWindow.panelGap + hubWindow.notifWidth
        implicitHeight: 470

        anchors {
            top: true
        }

        margins {
            top: Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
        }

        mask: Region {
            item: cardsContainer
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-notch"
        WlrLayershell.keyboardFocus: notch.expanded ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        Item {
            id: cardsContainer
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: cardsRow.width
            height: hubWindow.targetTabHeight
            focus: notch.expanded

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                notch.collapseHub();
            }

            Behavior on height {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
            }

            HoverHandler {
                id: hubHoverHandler
                onHoveredChanged: {
                    notch.hubHovered = hubHoverHandler.hovered;
                    if (hubHoverHandler.hovered) {
                        closeGraceTimer.stop();
                        notch._hoverBridge = true;
                    } else {
                        closeGraceTimer.restart();
                    }
                }
            }

            Row {
                id: cardsRow
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: hubWindow.panelGap

                Rectangle {
                    id: hubCard
                    width: hubWindow.hubWidth
                    height: hubWindow.targetTabHeight
                    clip: true
                    color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.96)
                    radius: 22
                    border.color: Tokens.border
                    border.width: 1
                    opacity: notch.expanded ? 1.0 : 0.0
                    scale: notch.expanded ? 1.0 : 0.95
                    transformOrigin: Item.Top

                    transform: Translate {
                        y: notch.expanded ? 0 : -10
                        Behavior on y {
                            enabled: !Tokens.reducedMotion
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                    }

                    Behavior on height {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
                    }

                    Behavior on opacity {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: Tokens.animFast }
                    }

                    Behavior on scale {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                    }

                    RowLayout {
                        id: hubLayout
                anchors.fill: parent
                anchors.margins: 12
                spacing: 12

                // LEFT VERTICAL ICON RAIL (50px wide obsidian inset)
                Rectangle {
                    Layout.preferredWidth: 50
                    Layout.fillHeight: true
                    color: Tokens.surface
                    border.color: Tokens.border
                    border.width: 1
                    radius: 16

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.topMargin: 10
                        anchors.bottomMargin: 10
                        spacing: 8

                        Repeater {
                            model: [
                                { idx: 0, icon: "home",       label: "Home" },
                                { idx: 1, icon: "calendar",   label: "Calendar" },
                                { idx: 2, icon: "timer",      label: "Focus" },
                                { idx: 3, icon: "sparkles",   label: "Scratchpad" },
                                { idx: 4, icon: "kdeconnect", label: "KDE Connect" },
                                { idx: 5, icon: "power",      label: "Power" }
                            ]

                            delegate: Item {
                                id: railBtn
                                required property var modelData
                                readonly property bool selected: notch.activeTabIndex === railBtn.modelData.idx
                                Layout.alignment: Qt.AlignHCenter
                                Layout.preferredWidth: 36
                                Layout.preferredHeight: 36
                                scale: railMouse.pressed ? 0.90 : (railMouse.containsMouse ? 1.07 : 1.0)

                                Behavior on scale {
                                    enabled: !Tokens.reducedMotion
                                    NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 11
                                    color: railBtn.selected
                                           ? Tokens.accent
                                           : (railMouse.containsMouse ? Tokens.hover : "transparent")

                                    Behavior on color {
                                        enabled: !Tokens.reducedMotion
                                        ColorAnimation { duration: Tokens.animFast }
                                    }
                                }

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: railBtn.modelData.icon
                                    size: 16
                                    color: railBtn.selected
                                           ? Tokens.accentForeground
                                           : (railMouse.containsMouse ? Tokens.textPrimary : Tokens.textSecondary)
                                }

                                MouseArea {
                                    id: railMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: notch.activeTabIndex = railBtn.modelData.idx
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }

                        // Live timer dot at rail bottom when Focus countdown is running
                        Rectangle {
                            visible: notch.timerActiveOrPaused
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 32
                            Layout.preferredHeight: 20
                            radius: 10
                            color: Tokens.hover

                            Text {
                                anchors.centerIn: parent
                                text: Math.ceil(notch.timerRemainingSecs / 60) + "m"
                                font.family: Tokens.fontSans
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                font.features: ({ "tnum": 1 })
                                color: notch.timerRunning ? Tokens.success : Tokens.warning
                            }
                        }
                    }
                }

                // RIGHT CONTENT PANE: Header Bar + View Stack
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    // Top Header Bar
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        Text {
                            text: notch.activeSectionTitle
                            font.family: Tokens.fontSans
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: Tokens.textPrimary
                        }

                        Item { Layout.fillWidth: true }

                        // Pin toggle
                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13
                            color: notch.pinned
                                   ? Tokens.accent
                                   : (pinMouse.containsMouse ? Tokens.hover : Tokens.surface)
                            scale: pinMouse.pressed ? 0.90 : (pinMouse.containsMouse ? 1.08 : 1.0)

                            Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
                            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "pin"
                                size: 12
                                rotation: notch.pinned ? -28 : 0
                                color: notch.pinned ? Tokens.accentForeground : Tokens.textSecondary

                                Behavior on rotation { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutBack } }
                            }

                            MouseArea {
                                id: pinMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: notch.pinned = !notch.pinned
                            }
                        }

                        // Settings Gear
                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13
                            color: gearMouse.containsMouse ? Tokens.hover : Tokens.surface
                            scale: gearMouse.pressed ? 0.90 : (gearMouse.containsMouse ? 1.08 : 1.0)

                            Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
                            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "settings"
                                size: 12
                                rotation: gearMouse.containsMouse ? 45 : 0
                                color: gearMouse.containsMouse ? Tokens.textPrimary : Tokens.textSecondary

                                Behavior on rotation { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic } }
                            }

                            MouseArea {
                                id: gearMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    notch.collapseHub();
                                    notch.settingsRequested();
                                }
                            }
                        }

                        // Lock Trigger
                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13
                            color: lockBtnMouse.containsMouse ? Tokens.hover : Tokens.surface
                            scale: lockBtnMouse.pressed ? 0.90 : (lockBtnMouse.containsMouse ? 1.08 : 1.0)

                            Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
                            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "lock"
                                size: 12
                                color: lockBtnMouse.containsMouse ? Tokens.textPrimary : Tokens.textSecondary
                            }

                            MouseArea {
                                id: lockBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    notch.collapseHub();
                                    notch.lockRequested();
                                }
                            }
                        }

                        // Close Button
                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13
                            color: closeBtnMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.20) : Tokens.surface
                            scale: closeBtnMouse.pressed ? 0.90 : (closeBtnMouse.containsMouse ? 1.08 : 1.0)

                            Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
                            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "close"
                                size: 11
                                color: closeBtnMouse.containsMouse ? Tokens.danger : Tokens.textSecondary
                            }

                            MouseArea {
                                id: closeBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: notch.collapseHub()
                            }
                        }
                    }

                    // Clipped Viewport keeping each tab at its steady target height while cross-fading cleanly
                    Item {
                        id: tabViewport
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        // 0. Home Asymmetrical Bento View
                        NotchHomeTab {
                            id: homeTab
                            x: 0
                            y: 0
                            width: tabViewport.width
                            height: hubWindow.heightForTab(0) - 60
                            opacity: notch.activeTabIndex === 0 ? 1.0 : 0.0
                            scale: notch.activeTabIndex === 0 ? 1.0 : 0.985
                            visible: opacity > 0.01
                            enabled: notch.activeTabIndex === 0

                            transform: Translate {
                                y: notch.activeTabIndex === 0 ? 0 : 8
                                Behavior on y { enabled: !Tokens.reducedMotion; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            Behavior on opacity {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            wallpaperPath: notch.wallpaperPath
                            faceUrl: notch.faceUrl
                            displayName: notch.displayName
                            hostName: notch.hostName
                            uptimeText: notch.uptimeText

                            clockTimeText: Qt.formatDateTime(clock.date, notch.clockFormat)
                            clockDateText: Qt.formatDateTime(clock.date, "dddd, d MMMM yyyy")
                            weatherText: notch.weatherSummaryText

                            scratchpadText: notch.scratchpadText
                            scratchpadDirty: notch.scratchpadDirty

                            wifiEnabled: notch.wifiEnabled
                            wifiSubtext: notch.wifiSubtext
                            bluetoothAvailable: notch.bluetoothAvailable
                            bluetoothEnabled: notch.bluetoothEnabled
                            caffeineActive: notch.caffeineActive
                            nightLightAvailable: notch.nightLightAvailable
                            nightLightActive: notch.nightLightActive
                            dndActive: notch.dndActive

                            brightnessAvailable: notch.brightnessService ? notch.brightnessService.available : false
                            brightnessPercent: notch.brightnessService ? notch.brightnessService.brightnessPercent : 100
                            brightnessLabel: notch.brightnessService ? notch.brightnessService.backendLabel : "Display"

                            onBrightnessSetRequested: function(pct) {
                                if (notch.brightnessService) notch.brightnessService.setBrightness(pct);
                            }
                            onBrightnessStepRequested: function(delta) {
                                if (notch.brightnessService) notch.brightnessService.stepBrightness(delta);
                            }
                            onBrightnessTogglePresetRequested: {
                                if (notch.brightnessService) notch.brightnessService.toggleComfortDim();
                            }

                            onUpdateScratchpadDraft: function(nextText) {
                                notch.updateScratchpadDraft(nextText);
                            }
                            onClearScratchpadRequested: notch.clearScratchpad()
                            onSendNoteToAiClicked: function(noteText) {
                                notch.flushScratchpadSave();
                                notch.collapseHub();
                                notch.sendNoteToAiRequested(noteText);
                            }
                            onAskAiClicked: {
                                notch.collapseHub();
                                notch.askAiRequested();
                            }
                            onWallpaperShortcutClicked: {
                                notch.collapseHub();
                                notch.settingsBackgroundRequested();
                            }
                            onWifiToggleClicked: notch.toggleWifiRadio()
                            onWifiDetailsClicked: {
                                notch.collapseHub();
                                notch.wifiRequested();
                            }
                            onBluetoothToggleClicked: notch.toggleBluetoothRadio()
                            onBluetoothDetailsClicked: notch.openBluetoothSettings()
                            onCaffeineToggleClicked: notch.toggleCaffeine()
                            onNightLightToggleClicked: notch.toggleNightLight()
                            onDndToggleClicked: notch.toggleDndState()
                            onLockClicked: {
                                notch.collapseHub();
                                notch.lockRequested();
                            }
                            onProfileEditRequested: {
                                notch.collapseHub();
                                notch.settingsTabRequested("profile");
                            }
                        }

                        // 1. Calendar View
                        NotchCalendarTab {
                            x: 0
                            y: 0
                            width: tabViewport.width
                            height: hubWindow.heightForTab(1) - 60
                            opacity: notch.activeTabIndex === 1 ? 1.0 : 0.0
                            scale: notch.activeTabIndex === 1 ? 1.0 : 0.985
                            visible: opacity > 0.01
                            enabled: notch.activeTabIndex === 1

                            transform: Translate {
                                y: notch.activeTabIndex === 1 ? 0 : 8
                                Behavior on y { enabled: !Tokens.reducedMotion; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            Behavior on opacity {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }
                        }

                        // 2. Focus Timer View
                        NotchFocusTab {
                            x: 0
                            y: 0
                            width: tabViewport.width
                            height: hubWindow.heightForTab(2) - 60
                            opacity: notch.activeTabIndex === 2 ? 1.0 : 0.0
                            scale: notch.activeTabIndex === 2 ? 1.0 : 0.985
                            visible: opacity > 0.01
                            enabled: notch.activeTabIndex === 2

                            transform: Translate {
                                y: notch.activeTabIndex === 2 ? 0 : 8
                                Behavior on y { enabled: !Tokens.reducedMotion; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            Behavior on opacity {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            timerRunning: notch.timerRunning
                            timerPaused: notch.timerPaused
                            remainingSecs: notch.timerRemainingSecs
                            totalSecs: notch.timerTotalSecs
                            presetLabel: notch.activePresetLabel
                            autoCycleRounds: notch.autoCycleRounds
                            onSelectPresetRequested: function(label, secs) {
                                notch.selectPreset(label, secs);
                            }
                            onAdjustMinutesRequested: function(deltaMins) {
                                notch.adjustTimerMinutes(deltaMins);
                            }
                            onToggleStartPauseRequested: notch.toggleTimerStartPause()
                            onResetRequested: notch.resetTimer()
                            onToggleAutoCycleRequested: notch.autoCycleRounds = !notch.autoCycleRounds
                        }

                        // 3. Full Scratchpad & AI View
                        NotchOverviewTab {
                            id: overviewTab
                            x: 0
                            y: 0
                            width: tabViewport.width
                            height: hubWindow.heightForTab(3) - 60
                            opacity: notch.activeTabIndex === 3 ? 1.0 : 0.0
                            scale: notch.activeTabIndex === 3 ? 1.0 : 0.985
                            visible: opacity > 0.01
                            enabled: notch.activeTabIndex === 3

                            transform: Translate {
                                y: notch.activeTabIndex === 3 ? 0 : 8
                                Behavior on y { enabled: !Tokens.reducedMotion; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            Behavior on opacity {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            scratchpadText: notch.scratchpadText
                            scratchpadDirty: notch.scratchpadDirty
                            onUpdateScratchpadDraft: function(nextText) {
                                notch.updateScratchpadDraft(nextText);
                            }
                            onClearScratchpadRequested: notch.clearScratchpad()
                            onAskAiClicked: {
                                notch.collapseHub();
                                notch.askAiRequested();
                            }
                            onSendNoteToAiClicked: function(noteText) {
                                notch.flushScratchpadSave();
                                notch.collapseHub();
                                notch.sendNoteToAiRequested(noteText);
                            }
                        }

                        // 4. KDE Connect Phone & Sync View
                        NotchKdeConnectTab {
                            x: 0
                            y: 0
                            width: tabViewport.width
                            height: hubWindow.heightForTab(4) - 60
                            opacity: notch.activeTabIndex === 4 ? 1.0 : 0.0
                            scale: notch.activeTabIndex === 4 ? 1.0 : 0.985
                            visible: opacity > 0.01
                            enabled: notch.activeTabIndex === 4
                            service: notch.kdeConnectService

                            transform: Translate {
                                y: notch.activeTabIndex === 4 ? 0 : 8
                                Behavior on y { enabled: !Tokens.reducedMotion; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            Behavior on opacity {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            onCloseRequested: notch.collapseHub()
                        }

                        // 5. Power Menu with Interactive AI Avatar Animations
                        NotchPowerTab {
                            id: powerTab
                            x: 0
                            y: 0
                            width: tabViewport.width
                            height: hubWindow.heightForTab(5) - 60
                            opacity: notch.activeTabIndex === 5 ? 1.0 : 0.0
                            scale: notch.activeTabIndex === 5 ? 1.0 : 0.985
                            visible: opacity > 0.01
                            enabled: notch.activeTabIndex === 5
                            tabActive: notch.expanded && notch.activeTabIndex === 5
                            displayName: notch.displayName
                            confirmEnabled: notch.configStore ? notch.configStore.confirmSessionActions : true

                            transform: Translate {
                                y: notch.activeTabIndex === 5 ? 0 : 8
                                Behavior on y { enabled: !Tokens.reducedMotion; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            Behavior on opacity {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                enabled: !Tokens.reducedMotion
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            onActionTriggered: notch.collapseHub()
                            onLockClicked: notch.lockRequested()
                        }
                    }
                }
            }
        }

                // Separate Notification Panel Card beside Dashboard with gap between them
                NotchNotificationPanel {
                    id: notifCard
                    width: hubWindow.notifWidth
                    height: hubWindow.targetTabHeight
                    service: notch.notificationService
                    active: notch.expanded
                    opacity: notch.expanded ? 1.0 : 0.0
                    scale: notch.expanded ? 1.0 : 0.95
                    transformOrigin: Item.Top

                    transform: Translate {
                        y: notch.expanded ? 0 : -10
                        Behavior on y {
                            enabled: !Tokens.reducedMotion
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                    }

                    Behavior on height {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
                    }

                    Behavior on opacity {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: Tokens.animFast }
                    }

                    Behavior on scale {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                    }

                    onCloseRequested: notch.collapseHub()
                }
            }
        }
    }
}
