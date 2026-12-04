pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Pam
import Quickshell.Services.Mpris
import "../../themes"
import "../../components"
import "../dock"

Item {
    id: lockRoot

    property var configStore: null
    property var mediaService: null
    property bool locked: false
    property bool aiPendingApproval: false
    property int aiPendingApprovalCount: 0
    property string aiBuddyState: "idle"
    property string aiBuddyTool: ""
    property bool authenticating: false
    property string statusText: ""
    property string errorText: ""
    property int shakeCounter: 0
    property string _pendingPassword: ""

    readonly property string weatherCityName: (lockRoot.configStore && lockRoot.configStore.weatherLocation !== "")
                                              ? lockRoot.configStore.weatherLocation
                                              : "Udaipur"
    property string weatherBadge: lockRoot.weatherCityName + " · —°C"
    property string networkIconName: "wifi"
    property string networkLabel: "Connected"
    property string faceUrl: ""

    readonly property string userName: Quickshell.env("USER") || "hell"
    readonly property string homeDir: Quickshell.env("HOME") || ("/home/" + lockRoot.userName)
    readonly property string displayName: lockRoot.userName.length > 0
                                          ? (lockRoot.userName.charAt(0).toUpperCase() + lockRoot.userName.slice(1))
                                          : "User"
    readonly property string timeFmt: (lockRoot.configStore && lockRoot.configStore.clockFormat)
                                      ? lockRoot.configStore.clockFormat
                                      : "HH:mm"
    readonly property string wallpaperPath: (lockRoot.configStore && lockRoot.configStore.wallpaperPath !== "")
                                            ? lockRoot.configStore.wallpaperPath
                                            : "/usr/share/wallpapers/City-Horizon/contents/images/1920x1080.jpg"

    readonly property var activePlayer: {
        if (lockRoot.mediaService) return lockRoot.mediaService.activePlayer;
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        for (let j = 0; j < list.length; j++) {
            if (list[j] && (list[j].trackTitle || "") !== "") return list[j];
        }
        return null;
    }

    readonly property string mediaArtUrl: lockRoot.mediaService
        ? lockRoot.mediaService.artUrl
        : (lockRoot.activePlayer ? (lockRoot.activePlayer.trackArtUrl || "") : "")

    function lock() {
        if (lockRoot.locked) return;
        lockRoot.errorText = "";
        lockRoot.statusText = "";
        lockRoot.authenticating = false;
        lockRoot._pendingPassword = "";
        weatherCacheFile.reload();
        if (!envCheckProc.running) envCheckProc.running = true;
        if (!netCheckProc.running) netCheckProc.running = true;
        lockRoot.locked = true;
    }

    function submitPassword(rawPwd) {
        if (lockRoot.authenticating) return;
        const candidate = rawPwd || "";
        if (candidate === "") {
            lockRoot.errorText = "Enter password";
            lockRoot.shakeCounter++;
            return;
        }
        lockRoot.errorText = "";
        lockRoot.statusText = "Unlocking…";
        lockRoot.authenticating = true;
        lockRoot._pendingPassword = candidate;

        if (pamCtx.active) {
            if (pamCtx.responseRequired) {
                const resp = lockRoot._pendingPassword;
                lockRoot._pendingPassword = "";
                pamCtx.respond(resp);
            }
        } else {
            if (!pamCtx.start()) {
                lockRoot._pendingPassword = "";
                lockRoot.authenticating = false;
                lockRoot.statusText = "";
                lockRoot.errorText = "Unable to start PAM session";
                lockRoot.shakeCounter++;
            }
        }
    }

    onLockedChanged: {
        if (!lockRoot.locked) {
            lockRoot._pendingPassword = "";
            lockRoot.authenticating = false;
            lockRoot.statusText = "";
            lockRoot.errorText = "";
            if (pamCtx.active) {
                pamCtx.abort();
            }
        }
    }

    function parseWeatherText(rawText) {
        const s = (rawText || "").trim();
        if (s === "") return;
        try {
            const data = JSON.parse(s);
            const cur = data && data.current ? data.current : null;
            if (!cur || cur.temperature_2m === undefined) return;
            const tempStr = Math.round(Number(cur.temperature_2m)) + "°C";
            const c = cur.weather_code !== undefined ? Math.round(Number(cur.weather_code)) : -1;
            let cond = "";
            if (c === 0) cond = "Clear";
            else if (c > 0 && c <= 2) cond = "Partly Cloudy";
            else if (c === 3) cond = "Overcast";
            else if (c === 45 || c === 48) cond = "Fog";
            else if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) cond = "Rain";
            else if (c >= 95) cond = "Thunderstorm";
            lockRoot.weatherBadge = cond !== ""
                ? (lockRoot.weatherCityName + " · " + tempStr + " · " + cond)
                : (lockRoot.weatherCityName + " · " + tempStr);
        } catch (e) {
            // Leave fallback badge on malformed cache
        }
    }

    Component.onCompleted: {
        lockRoot.parseWeatherText(weatherCacheFile.text());
        if (!envCheckProc.running) envCheckProc.running = true;
    }

    SystemClock {
        id: lockClock
        precision: SystemClock.Minutes
    }

    FileView {
        id: weatherCacheFile
        path: lockRoot.homeDir + "/.cache/ai-native-shell/notch-weather.json"
        watchChanges: false
        printErrors: false
        onLoaded: lockRoot.parseWeatherText(weatherCacheFile.text())
        onLoadFailed: fallbackWeatherFile.reload()
    }

    FileView {
        id: fallbackWeatherFile
        path: lockRoot.homeDir + "/.cache/ai-native-shell/weather.json"
        watchChanges: false
        printErrors: false
        onLoaded: lockRoot.parseWeatherText(fallbackWeatherFile.text())
    }

    Process {
        id: envCheckProc
        command: [
            "sh",
            "-c",
            "for f in \"$HOME/.face\" \"$HOME/.face.icon\"; do if [ -f \"$f\" ]; then printf '%s' \"$f\"; exit 0; fi; done"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const p = (text || "").trim();
                lockRoot.faceUrl = p !== "" ? ("file://" + p) : "";
            }
        }
    }

    Process {
        id: netCheckProc
        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "device"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").trim().split("\n");
                let icon = "wifi-off";
                let label = "Offline";
                for (let i = 0; i < lines.length; i++) {
                    const parts = lines[i].split(":");
                    if (parts.length >= 3 && parts[1] === "connected") {
                        const devType = parts[0];
                        const conn = parts[2] || devType;
                        if (devType === "ethernet") {
                            icon = "monitor";
                            label = conn;
                            break;
                        } else if (devType === "wifi") {
                            icon = "wifi";
                            label = conn;
                            break;
                        }
                    }
                }
                lockRoot.networkIconName = icon;
                lockRoot.networkLabel = label;
            }
        }
    }

    PamContext {
        id: pamCtx
        config: "login"
        user: lockRoot.userName

        onPamMessage: {
            if (pamCtx.responseRequired && lockRoot._pendingPassword !== "") {
                const resp = lockRoot._pendingPassword;
                lockRoot._pendingPassword = "";
                pamCtx.respond(resp);
            } else if (pamCtx.messageIsError && (pamCtx.message || "") !== "") {
                lockRoot.errorText = pamCtx.message;
            }
        }

        onCompleted: function(result) {
            lockRoot._pendingPassword = "";
            lockRoot.authenticating = false;
            if (result === PamResult.Success) {
                lockRoot.statusText = "";
                lockRoot.errorText = "";
                lockRoot.locked = false;
            } else {
                lockRoot.statusText = "";
                lockRoot.errorText = (result === PamResult.MaxTries)
                    ? "Too many attempts — wait a moment"
                    : "Incorrect password";
                lockRoot.shakeCounter++;
            }
        }

        onError: function(err) {
            lockRoot._pendingPassword = "";
            lockRoot.authenticating = false;
            lockRoot.statusText = "";
            lockRoot.errorText = err === PamError.StartFailed
                ? "PAM unavailable"
                : "Authentication error";
            lockRoot.shakeCounter++;
        }
    }

    WlSessionLock {
        id: sessionLock
        locked: lockRoot.locked

        surface: Component {
            WlSessionLockSurface {
                id: surface
                color: Tokens.crust

                property string pendingPowerAction: ""
                property real shakeOffset: 0

                readonly property bool isInteractive: pwdInput.text.length > 0
                                                    || lockRoot.authenticating
                                                    || pillHover.containsMouse
                                                    || lockRoot.errorText !== ""

                function focusInput() {
                    Qt.callLater(function() {
                        if (surface.visible) {
                            pwdInput.forceActiveFocus();
                        }
                    });
                }

                Component.onCompleted: surface.focusInput()
                onVisibleChanged: {
                    if (surface.visible) surface.focusInput();
                }

                Connections {
                    target: lockRoot
                    function onShakeCounterChanged() {
                        pwdInput.text = "";
                        surface.focusInput();
                        if (!Tokens.reducedMotion) {
                            shakeAnim.restart();
                        }
                    }
                    function onLockedChanged() {
                        if (!lockRoot.locked) {
                            pwdInput.text = "";
                            surface.pendingPowerAction = "";
                        } else {
                            surface.focusInput();
                        }
                    }
                }

                Timer {
                    id: confirmResetTimer
                    interval: 4000
                    repeat: false
                    onTriggered: surface.pendingPowerAction = ""
                }

                SequentialAnimation {
                    id: shakeAnim
                    NumberAnimation { target: surface; property: "shakeOffset"; to: -10; duration: 48; easing.type: Easing.OutQuad }
                    NumberAnimation { target: surface; property: "shakeOffset"; to: 10;  duration: 64; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: surface; property: "shakeOffset"; to: -7;  duration: 56; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: surface; property: "shakeOffset"; to: 5;   duration: 48; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: surface; property: "shakeOffset"; to: 0;   duration: 44; easing.type: Easing.OutQuad }
                }

                // Opaque solid base underneath wallpaper so compositor lock compositing never exposes desktop frames
                Rectangle {
                    anchors.fill: parent
                    color: Tokens.crust
                }

                Image {
                    id: wallpaperImg
                    anchors.fill: parent
                    source: "file://" + lockRoot.wallpaperPath
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: Tokens.reducedMotion
                }

                MultiEffect {
                    anchors.fill: wallpaperImg
                    source: wallpaperImg
                    visible: !Tokens.reducedMotion && wallpaperImg.status === Image.Ready
                    blurEnabled: true
                    blurMax: 42
                    blur: surface.isInteractive ? 0.56 : 0.20

                    Behavior on blur {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: 260; easing.type: Easing.OutCubic }
                    }
                }

                // Subtle atmospheric gradient scrim for legibility across bright/dark wallpapers
                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: surface.isInteractive ? "#6a090910" : "#42090910" }
                        GradientStop { position: 0.45; color: surface.isInteractive ? "#48090910" : "#22090910" }
                        GradientStop { position: 1.0; color: surface.isInteractive ? "#9408080e" : "#7008080e" }
                    }
                }

                // Clicking background refocuses password field (cancels pending power confirm too)
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        surface.pendingPowerAction = "";
                        surface.focusInput();
                    }
                }

                // Top-Right Minimal Status Capsule
                StyledRect {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 24
                    anchors.rightMargin: 28
                    variant: "popup"
                    radius: 16
                    implicitHeight: 32
                    implicitWidth: statusPillRow.implicitWidth + 24

                    RowLayout {
                        id: statusPillRow
                        anchors.centerIn: parent
                        spacing: 8

                        MonoIcon {
                            name: lockRoot.networkIconName
                            size: 14
                            color: lockRoot.networkIconName === "wifi-off" ? Tokens.red : Tokens.text
                        }

                        Text {
                            text: lockRoot.networkLabel
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: Tokens.subtext1
                        }

                        Rectangle {
                            Layout.preferredWidth: 3
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Tokens.overlay0
                        }

                        MonoIcon {
                            name: "lock"
                            size: 13
                            color: Tokens.accentMauve
                        }

                        Rectangle {
                            visible: lockRoot.aiPendingApproval || lockRoot.aiBuddyState === "thinking" || lockRoot.aiBuddyState === "tool"
                            Layout.preferredWidth: lockAiRow.implicitWidth + 14
                            Layout.preferredHeight: 24
                            radius: 12
                            color: lockRoot.aiPendingApproval
                                   ? Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.22)
                                   : Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.20)
                            border.color: lockRoot.aiPendingApproval
                                          ? Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.45)
                                          : Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.45)
                            border.width: 1

                            RowLayout {
                                id: lockAiRow
                                anchors.centerIn: parent
                                spacing: 5

                                AiBuddyAvatar {
                                    Layout.alignment: Qt.AlignVCenter
                                    buddySize: 18
                                    stateName: lockRoot.aiPendingApproval ? "approval" : lockRoot.aiBuddyState
                                    toolName: lockRoot.aiBuddyTool
                                    reducedMotion: Tokens.reducedMotion
                                }

                                Text {
                                    text: {
                                        if (lockRoot.aiPendingApprovalCount > 1)
                                            return lockRoot.aiPendingApprovalCount + " AI Approvals Pending";
                                        if (lockRoot.aiPendingApproval)
                                            return "AI Approval Pending";
                                        if (lockRoot.aiBuddyState === "tool")
                                            return "AI Running Tool";
                                        return "AI Active";
                                    }
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                    color: lockRoot.aiPendingApproval ? Tokens.yellow : Tokens.accentMauve
                                }
                            }
                        }
                    }
                }

                // Top-Center Editorial Clock, Date & Jaipur Weather Pill
                Item {
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.topMargin: 64
                    width: clockCol.implicitWidth
                    height: clockCol.implicitHeight

                    ColumnLayout {
                        id: clockCol
                        spacing: 4
                        visible: Tokens.reducedMotion

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: Qt.formatDateTime(lockClock.date, lockRoot.timeFmt)
                            font.family: Tokens.fontSans
                            font.pixelSize: 96
                            font.weight: Font.Light
                            font.letterSpacing: -2.0
                            font.features: ({ "tnum": 1 })
                            color: "#f5ffffff"
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: Qt.formatDateTime(lockClock.date, "dddd, d MMMM yyyy")
                            font.family: Tokens.fontSans
                            font.pixelSize: 18
                            font.weight: Font.Medium
                            color: "#e0ffffff"
                        }
                    }

                    MultiEffect {
                        anchors.fill: clockCol
                        source: clockCol
                        visible: !Tokens.reducedMotion
                        shadowEnabled: true
                        shadowColor: "#b8000000"
                        shadowBlur: 0.65
                        shadowOpacity: 0.62
                        shadowVerticalOffset: 4
                    }

                    StyledRect {
                        anchors.top: clockCol.bottom
                        anchors.topMargin: 12
                        anchors.horizontalCenter: parent.horizontalCenter
                        variant: "popup"
                        radius: 14
                        implicitHeight: 28
                        implicitWidth: weatherRow.implicitWidth + 20

                        Row {
                            id: weatherRow
                            anchors.centerIn: parent
                            spacing: 6

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6
                                height: 6
                                radius: 3
                                color: Tokens.yellow
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: lockRoot.weatherBadge
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                                color: Tokens.text
                            }
                        }
                    }
                }

                // Bottom-Center Now Playing Mini-Card + User Avatar + Frosted Password Capsule
                ColumnLayout {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: 56
                    spacing: 14

                    // Conditional Now Playing Mini-Card
                    StyledRect {
                        visible: lockRoot.activePlayer !== null
                        Layout.alignment: Qt.AlignHCenter
                        variant: "popup"
                        radius: 18
                        implicitWidth: 308
                        implicitHeight: (lockRoot.activePlayer && lockRoot.activePlayer.isPlaying && !Tokens.reducedMotion) ? 90 : 68

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            ClippingRectangle {
                                Layout.preferredWidth: 44
                                Layout.preferredHeight: 44
                                radius: 11
                                color: Tokens.glassRecessed
                                border.width: 1
                                border.color: Tokens.rimHighlight

                                Image {
                                    id: lockArtImg
                                    anchors.fill: parent
                                    source: lockRoot.mediaArtUrl
                                    fillMode: Image.PreserveAspectCrop
                                    visible: lockRoot.mediaArtUrl !== "" && status === Image.Ready
                                    asynchronous: true
                                    cache: false
                                }

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: "brush/brush-note-double"
                                    size: 18
                                    color: Tokens.subtext0
                                    visible: !lockArtImg.visible
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: lockRoot.mediaService
                                        ? lockRoot.mediaService.trackName
                                        : (lockRoot.activePlayer ? (lockRoot.activePlayer.trackTitle || lockRoot.activePlayer.identity || "Media") : "")
                                    elide: Text.ElideRight
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    font.weight: Font.DemiBold
                                    color: Tokens.text
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: lockRoot.mediaService
                                        ? lockRoot.mediaService.artistName
                                        : (lockRoot.activePlayer ? (lockRoot.activePlayer.trackArtist || lockRoot.activePlayer.identity || "") : "")
                                    elide: Text.ElideRight
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext1
                                }
                            }

                            Row {
                                spacing: 4

                                StyledRect {
                                    variant: "pill"
                                    hovered: lockPrevMouse.containsMouse
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: 13

                                    MonoIcon {
                                        anchors.centerIn: parent
                                        name: "prev"
                                        size: 12
                                        color: Tokens.text
                                    }

                                    MouseArea {
                                        id: lockPrevMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (lockRoot.activePlayer && lockRoot.activePlayer.canGoPrevious) {
                                                lockRoot.activePlayer.previous();
                                            }
                                            surface.focusInput();
                                        }
                                    }
                                }

                                StyledRect {
                                    variant: "focus"
                                    hovered: lockPlayMouse.containsMouse
                                    implicitWidth: 30
                                    implicitHeight: 26
                                    radius: 13

                                    MonoIcon {
                                        anchors.centerIn: parent
                                        name: (lockRoot.activePlayer && lockRoot.activePlayer.isPlaying) ? "pause" : "play"
                                        size: 13
                                        color: Tokens.accentText
                                    }

                                    MouseArea {
                                        id: lockPlayMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (lockRoot.activePlayer && lockRoot.activePlayer.canTogglePlaying) {
                                                lockRoot.activePlayer.togglePlaying();
                                            }
                                            surface.focusInput();
                                        }
                                    }
                                }

                                StyledRect {
                                    variant: "pill"
                                    hovered: lockNextMouse.containsMouse
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: 13

                                    MonoIcon {
                                        anchors.centerIn: parent
                                        name: "next"
                                        size: 12
                                        color: Tokens.text
                                    }

                                    MouseArea {
                                        id: lockNextMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (lockRoot.activePlayer && lockRoot.activePlayer.canGoNext) {
                                                lockRoot.activePlayer.next();
                                            }
                                            surface.focusInput();
                                        }
                                    }
                                }
                            }
                        }

                        AudioSpectrum {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 16
                            visible: lockRoot.locked && lockRoot.activePlayer !== null && lockRoot.activePlayer.isPlaying && !Tokens.reducedMotion
                            playing: lockRoot.locked && lockRoot.activePlayer !== null && lockRoot.activePlayer.isPlaying
                            barsPerSide: 18
                            barColor: Tokens.accentMauve
                        }
                        }
                    }

                    // Avatar + Name
                    ColumnLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 8

                        ClippingRectangle {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 74
                            Layout.preferredHeight: 74
                            radius: 37
                            color: Tokens.glassElevated
                            border.width: 2
                            border.color: "#38ffffff"

                            Image {
                                anchors.fill: parent
                                source: lockRoot.faceUrl
                                fillMode: Image.PreserveAspectCrop
                                visible: lockRoot.faceUrl !== ""
                                asynchronous: true
                            }

                            Rectangle {
                                anchors.fill: parent
                                visible: lockRoot.faceUrl === ""
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: Tokens.accentMauve }
                                    GradientStop { position: 1.0; color: Tokens.accentBlue }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: lockRoot.displayName.charAt(0)
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 28
                                    font.weight: Font.Bold
                                    color: Tokens.accentText
                                }
                            }
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: lockRoot.displayName
                            font.family: Tokens.fontSans
                            font.pixelSize: 17
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                    }

                    // Password Pill Wrapper (animated horizontal shake on failed PAM check)
                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 272
                        implicitHeight: 44

                        StyledRect {
                            id: passwordPill
                            x: surface.shakeOffset
                            width: parent.width
                            height: parent.height
                            variant: "popup"
                            radius: 22
                            border.width: 1.5
                            border.color: lockRoot.errorText !== ""
                                          ? Tokens.red
                                          : (pwdInput.activeFocus ? "#40ffffff" : Tokens.rimHighlight)

                            MouseArea {
                                id: pillHover
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: surface.focusInput()
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                anchors.rightMargin: 6
                                spacing: 8

                                TextInput {
                                    id: pwdInput
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    echoMode: TextInput.Password
                                    passwordCharacter: "•"
                                    color: Tokens.text
                                    selectionColor: Tokens.accentMauve
                                    selectedTextColor: Tokens.base
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeMd
                                    enabled: !lockRoot.authenticating
                                    clip: true

                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        text: lockRoot.authenticating ? "Verifying…" : "Enter Password"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        color: Tokens.subtext0
                                        visible: pwdInput.text.length === 0
                                    }

                                    Keys.onReturnPressed: lockRoot.submitPassword(pwdInput.text)
                                    Keys.onEnterPressed: lockRoot.submitPassword(pwdInput.text)
                                    Keys.onEscapePressed: {
                                        pwdInput.text = "";
                                        lockRoot.errorText = "";
                                    }
                                }

                                // Unlock arrow / authenticating pulse button
                                Rectangle {
                                    Layout.preferredWidth: 32
                                    Layout.preferredHeight: 32
                                    radius: 16
                                    color: submitMouse.containsMouse ? Tokens.accentMauve : "#26ffffff"
                                    visible: pwdInput.text.length > 0 || lockRoot.authenticating

                                    Text {
                                        anchors.centerIn: parent
                                        text: lockRoot.authenticating ? "…" : "→"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 15
                                        font.weight: Font.Bold
                                        color: submitMouse.containsMouse ? Tokens.accentText : Tokens.text
                                    }

                                    MouseArea {
                                        id: submitMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: lockRoot.submitPassword(pwdInput.text)
                                    }
                                }
                            }
                        }
                    }

                    // Subtle Auth Status / Hint Line
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: lockRoot.errorText !== ""
                              ? lockRoot.errorText
                              : (lockRoot.statusText !== "" ? lockRoot.statusText : "Press Enter to unlock")
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: lockRoot.errorText !== "" ? Font.DemiBold : Font.Normal
                        color: lockRoot.errorText !== "" ? Tokens.red : Tokens.subtext0
                    }
                }

                // Bottom-Right Power Controls (Sleep, 2-click Confirm Restart & Shut Down)
                RowLayout {
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    anchors.bottomMargin: 24
                    anchors.rightMargin: 28
                    spacing: 8

                    StyledRect {
                        variant: "popup"
                        hovered: sleepMouse.containsMouse
                        radius: 16
                        implicitHeight: 32
                        implicitWidth: sleepTxt.implicitWidth + 24

                        Text {
                            id: sleepTxt
                            anchors.centerIn: parent
                            text: "Sleep"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: Tokens.text
                        }

                        MouseArea {
                            id: sleepMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                surface.pendingPowerAction = "";
                                Quickshell.execDetached(["systemctl", "suspend"]);
                            }
                        }
                    }

                    StyledRect {
                        id: rebootBtn
                        readonly property bool confirming: surface.pendingPowerAction === "reboot"
                        variant: rebootBtn.confirming ? "focus" : "popup"
                        hovered: rebootMouse.containsMouse
                        radius: 16
                        implicitHeight: 32
                        implicitWidth: rebootTxt.implicitWidth + 24

                        Text {
                            id: rebootTxt
                            anchors.centerIn: parent
                            text: rebootBtn.confirming ? "Confirm Restart?" : "Restart"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: rebootBtn.confirming ? Tokens.accentText : Tokens.text
                        }

                        MouseArea {
                            id: rebootMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (surface.pendingPowerAction === "reboot") {
                                    surface.pendingPowerAction = "";
                                    Quickshell.execDetached(["systemctl", "reboot"]);
                                } else {
                                    surface.pendingPowerAction = "reboot";
                                    confirmResetTimer.restart();
                                }
                            }
                        }
                    }

                    StyledRect {
                        id: powerBtn
                        readonly property bool confirming: surface.pendingPowerAction === "poweroff"
                        variant: powerBtn.confirming ? "focus" : "popup"
                        hovered: powerMouse.containsMouse
                        radius: 16
                        implicitHeight: 32
                        implicitWidth: powerTxt.implicitWidth + 24
                        border.color: powerBtn.confirming ? Tokens.red : Tokens.rimHighlight

                        Text {
                            id: powerTxt
                            anchors.centerIn: parent
                            text: powerBtn.confirming ? "Confirm Shut Down?" : "Shut Down"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: powerBtn.confirming ? Tokens.accentText : Tokens.red
                        }

                        MouseArea {
                            id: powerMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (surface.pendingPowerAction === "poweroff") {
                                    surface.pendingPowerAction = "";
                                    Quickshell.execDetached(["systemctl", "poweroff"]);
                                } else {
                                    surface.pendingPowerAction = "poweroff";
                                    confirmResetTimer.restart();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
