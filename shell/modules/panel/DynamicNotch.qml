pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"
import "./notch"

Item {
    id: notch

    property string clockFormat: "HH:mm"
    property bool pinned: false
    property bool pillHovered: false
    property bool hubHovered: false
    property bool _hoverBridge: false
    property int activeTabIndex: 0 // 0: Overview, 1: Calendar, 2: Focus

    // Focus timer state (shared with collapsed top-center pill)
    property bool timerRunning: false
    property bool timerPaused: false
    property int timerTotalSecs: 1500
    property int timerRemainingSecs: 1500
    property string activePresetLabel: "Focus"

    // Cached Jaipur weather header pill
    readonly property string weatherCacheDir: (Quickshell.env("HOME") || "/home/hell") + "/.cache/ai-native-shell"
    readonly property string weatherCachePath: notch.weatherCacheDir + "/notch-weather.json"
    readonly property string weatherApiUrl: "https://api.open-meteo.com/v1/forecast?latitude=26.9124&longitude=75.7873&current=temperature_2m,weather_code&timezone=auto"
    property real jaipurTempC: NaN
    property int jaipurWmoCode: -1

    signal askAiRequested()
    signal sendNoteToAiRequested(string noteText)

    readonly property bool expanded: notch.pinned || notch.pillHovered || notch.hubHovered || notch._hoverBridge
    readonly property bool timerActiveOrPaused: notch.timerRunning || notch.timerPaused

    readonly property string weatherBadgeText: {
        const tempPart = isNaN(notch.jaipurTempC) ? "—°C" : (Math.round(notch.jaipurTempC) + "°C");
        const c = notch.jaipurWmoCode;
        let cond = "";
        if (c === 0) cond = "Clear";
        else if (c > 0 && c <= 2) cond = "Partly";
        else if (c === 3) cond = "Cloudy";
        else if (c === 45 || c === 48) cond = "Fog";
        else if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) cond = "Rain";
        else if (c >= 95) cond = "Storm";
        return cond !== "" ? ("Jaipur · " + tempPart + " · " + cond) : ("Jaipur · " + tempPart);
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

    function collapseHub() {
        overviewTab.clearFocus();
        notch.pinned = false;
        notch.pillHovered = false;
        notch.hubHovered = false;
        notch._hoverBridge = false;
    }

    onExpandedChanged: {
        if (!notch.expanded) {
            overviewTab.clearFocus();
        }
    }

    onActiveTabIndexChanged: {
        if (notch.activeTabIndex !== 0) {
            overviewTab.clearFocus();
        }
    }

    function applyWeatherJson(rawText, fromDisk) {
        const s = (rawText || "").trim();
        if (s === "") return false;
        try {
            const data = JSON.parse(s);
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

    implicitWidth: pillRect.implicitWidth
    implicitHeight: 26

    Component.onCompleted: notch.fetchWeatherIfStale(false)

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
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
            "mkdir -p \"$1\" && tmp=$(mktemp \"$1/.notch-weather.XXXXXX\") && if curl -fsSL --max-time 8 \"$2\" -o \"$tmp\"; then python3 -c 'import json,sys,time; d=json.load(open(sys.argv[1])); d[\"_cached_at_ms\"]=int(time.time()*1000); open(sys.argv[2],\"w\").write(json.dumps(d)); print(json.dumps(d))' \"$tmp\" \"$3\" && rm -f \"$tmp\"; else rm -f \"$tmp\"; fi",
            "sh",
            notch.weatherCacheDir,
            notch.weatherApiUrl,
            notch.weatherCachePath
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
                notch.timerRunning = false;
                notch.timerPaused = false;
                notch.timerRemainingSecs = notch.timerTotalSecs;
                Quickshell.execDetached([
                    "notify-send",
                    "-a",
                    "ai-native-shell",
                    "Focus Timer Complete",
                    notch.activePresetLabel + " session finished."
                ]);
            }
        }
    }

    Timer {
        id: closeGraceTimer
        interval: 220
        repeat: false
        onTriggered: notch._hoverBridge = false
    }

    // Compact Center Dynamic Island Pill (media-free: Clock + optional Focus countdown)
    Rectangle {
        id: pillRect
        anchors.centerIn: parent
        radius: 12
        color: notch.pinned
               ? Tokens.accentMauve
               : (notch.pillHovered ? Tokens.pillHover : "transparent")
        implicitHeight: 24
        implicitWidth: pillRow.implicitWidth + Tokens.spaceMd * 2

        Behavior on color {
            enabled: !Tokens.reducedMotion
            ColorAnimation { duration: Tokens.animFast }
        }

        Behavior on implicitWidth {
            enabled: !Tokens.reducedMotion
            NumberAnimation { duration: Tokens.animFast }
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
                color: notch.pinned ? Tokens.accentText : Tokens.text
            }

            Rectangle {
                visible: notch.timerActiveOrPaused
                Layout.preferredHeight: 18
                Layout.preferredWidth: countdownRow.implicitWidth + 10
                radius: 9
                color: notch.pinned
                       ? Qt.rgba(Tokens.accentText.r, Tokens.accentText.g, Tokens.accentText.b, 0.16)
                       : Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, notch.timerRunning ? 0.22 : 0.12)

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
                               ? Tokens.accentText
                               : (notch.timerRunning ? Tokens.green : Tokens.yellow)
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: notch.formatTimerBadge(notch.timerRemainingSecs)
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                        color: notch.pinned ? Tokens.accentText : Tokens.text
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: {
                closeGraceTimer.stop();
                notch.pillHovered = true;
                notch._hoverBridge = true;
            }
            onExited: {
                notch.pillHovered = false;
                closeGraceTimer.restart();
            }
            onClicked: notch.pinned = !notch.pinned
        }
    }

    // Expanded Mini-Hub Overlay
    PanelWindow {
        id: hubWindow

        visible: notch.expanded
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        implicitWidth: 400
        implicitHeight: Math.max(1, hubCard.implicitHeight)

        anchors {
            top: true
        }

        margins {
            top: Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-notch"
        WlrLayershell.keyboardFocus: notch.expanded ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        StyledRect {
            id: hubCard
            width: hubWindow.implicitWidth
            implicitHeight: hubLayout.implicitHeight + Tokens.spaceLg * 2
            variant: "popup"
            opacity: notch.expanded ? 1.0 : 0.0
            scale: notch.expanded ? 1.0 : 0.96

            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal }
            }

            Behavior on scale {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onEntered: {
                    closeGraceTimer.stop();
                    notch.hubHovered = true;
                    notch._hoverBridge = true;
                }
                onExited: {
                    notch.hubHovered = false;
                    closeGraceTimer.restart();
                }
            }

            ColumnLayout {
                id: hubLayout
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd

                // Top Header Row: Large 32px Tabular Clock + Date + Jaipur Weather Pill + Pin
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    ColumnLayout {
                        spacing: 1

                        Text {
                            text: Qt.formatDateTime(clock.date, notch.clockFormat)
                            font.family: Tokens.fontSans
                            font.pixelSize: 32
                            font.weight: Font.Light
                            font.features: ({ "tnum": 1 })
                            color: Tokens.text
                        }

                        Text {
                            text: Qt.formatDateTime(clock.date, "dddd, d MMMM yyyy")
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.subtext1
                        }
                    }

                    Item { Layout.fillWidth: true }

                    ColumnLayout {
                        Layout.alignment: Qt.AlignTop | Qt.AlignRight
                        spacing: 6

                        RowLayout {
                            Layout.alignment: Qt.AlignRight
                            spacing: 6

                            StyledRect {
                                variant: "internal"
                                hovered: weatherMouse.containsMouse
                                implicitHeight: 26
                                implicitWidth: weatherBadgeTxt.implicitWidth + 16
                                radius: 13

                                Text {
                                    id: weatherBadgeTxt
                                    anchors.centerIn: parent
                                    text: notch.weatherBadgeText
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    font.features: ({ "tnum": 1 })
                                    color: Tokens.subtext1
                                }

                                MouseArea {
                                    id: weatherMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: notch.fetchWeatherIfStale(true)
                                }
                            }

                            StyledRect {
                                variant: notch.pinned ? "focus" : "internal"
                                hovered: pinMouse.containsMouse
                                implicitHeight: 26
                                implicitWidth: pinLabel.implicitWidth + 16
                                radius: 13

                                Text {
                                    id: pinLabel
                                    anchors.centerIn: parent
                                    text: notch.pinned ? "Pinned" : "Pin"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.DemiBold
                                    color: notch.pinned ? Tokens.accentText : Tokens.subtext1
                                }

                                MouseArea {
                                    id: pinMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: notch.pinned = !notch.pinned
                                }
                            }
                        }
                    }
                }

                // Segmented 3-Tab Bar: Overview | Calendar | Focus
                StyledRect {
                    id: tabBarBg
                    Layout.fillWidth: true
                    implicitHeight: 34
                    variant: "internal"
                    radius: 11

                    readonly property real cellWidth: (tabBarBg.width - 8) / 3.0

                    Rectangle {
                        id: tabIndicator
                        y: 4
                        x: 4 + notch.activeTabIndex * tabBarBg.cellWidth
                        width: tabBarBg.cellWidth
                        height: tabBarBg.height - 8
                        radius: 8
                        color: Tokens.accentMauve

                        Behavior on x {
                            enabled: !Tokens.reducedMotion
                            NumberAnimation {
                                duration: Tokens.reducedMotion ? 0 : Tokens.animFast
                                easing.type: Easing.OutCubic
                            }
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 4
                        spacing: 0

                        Repeater {
                            model: [
                                { idx: 0, label: "Overview" },
                                { idx: 1, label: "Calendar" },
                                { idx: 2, label: "Focus" }
                            ]

                            delegate: Item {
                                id: tabBtn
                                required property var modelData
                                readonly property bool selected: notch.activeTabIndex === tabBtn.modelData.idx
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                Text {
                                    anchors.centerIn: parent
                                    text: tabBtn.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: tabBtn.selected ? Font.Bold : Font.Medium
                                    color: tabBtn.selected ? Tokens.accentText : Tokens.subtext1
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: notch.activeTabIndex = tabBtn.modelData.idx
                                }
                            }
                        }
                    }
                }

                // Active Tab Body
                NotchOverviewTab {
                    id: overviewTab
                    visible: notch.activeTabIndex === 0
                    Layout.fillWidth: true
                    onAskAiClicked: {
                        notch.collapseHub();
                        notch.askAiRequested();
                    }
                    onSendNoteToAiClicked: function(noteText) {
                        notch.collapseHub();
                        notch.sendNoteToAiRequested(noteText);
                    }
                }

                NotchCalendarTab {
                    visible: notch.activeTabIndex === 1
                    Layout.fillWidth: true
                }

                NotchFocusTab {
                    visible: notch.activeTabIndex === 2
                    Layout.fillWidth: true
                    timerRunning: notch.timerRunning
                    timerPaused: notch.timerPaused
                    remainingSecs: notch.timerRemainingSecs
                    totalSecs: notch.timerTotalSecs
                    presetLabel: notch.activePresetLabel
                    onSelectPresetRequested: function(label, secs) {
                        notch.selectPreset(label, secs);
                    }
                    onAdjustMinutesRequested: function(deltaMins) {
                        notch.adjustTimerMinutes(deltaMins);
                    }
                    onToggleStartPauseRequested: notch.toggleTimerStartPause()
                    onResetRequested: notch.resetTimer()
                }
            }
        }
    }
}
