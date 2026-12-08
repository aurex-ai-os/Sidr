pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import QtMultimedia

Rectangle {
    id: root

    width: 1920
    height: 1080
    color: "#11111b"

    // Theme tokens harmonized with Sidr LockScreen & Nordic/Mokka frosted glass
    readonly property string cfgFontSans: (typeof config !== "undefined" && config.Font) ? config.Font : "Inter"
    readonly property string cfgFontMono: (typeof config !== "undefined" && config.MonoFont) ? config.MonoFont : "JetBrainsMono Nerd Font"
    readonly property string cfgClockFmt: (typeof config !== "undefined" && config.ClockFormat) ? config.ClockFormat : "HH:mm"
    readonly property string cfgWallpaperMode: (typeof config !== "undefined" && config.WallpaperMode) ? String(config.WallpaperMode).toLowerCase() : "static"
    readonly property string cfgLiveBackground: (typeof config !== "undefined" && config.LiveBackground) ? String(config.LiveBackground).trim() : ""
    readonly property bool cfgIsLive: root.cfgWallpaperMode === "live" && root.cfgLiveBackground !== ""
    readonly property bool cfgIsLiveGif: root.cfgIsLive && (root.cfgLiveBackground.toLowerCase().endsWith(".gif") || root.cfgLiveBackground.toLowerCase().endsWith(".apng") || root.cfgLiveBackground.toLowerCase().endsWith(".webp"))
    readonly property real cfgBackgroundBlur: (typeof config !== "undefined" && config.BackgroundBlur !== undefined && config.BackgroundBlur !== "")
                                              ? Math.max(0, Math.min(100, Number(config.BackgroundBlur)))
                                              : -1
    readonly property real cfgBackgroundDim: (typeof config !== "undefined" && config.BackgroundDim !== undefined && config.BackgroundDim !== "")
                                             ? Math.max(0, Math.min(100, Number(config.BackgroundDim)))
                                             : -1
    readonly property color accentPrimary: (typeof config !== "undefined" && config.PrimaryColor) ? config.PrimaryColor : "#cba6f7"
    readonly property color accentCyan: (typeof config !== "undefined" && config.AccentColor) ? config.AccentColor : "#88c0d0"
    readonly property color glassSurface: "#b5161b26"
    readonly property color glassRecessed: "#662e3440"
    readonly property color rimSubtle: "#22ffffff"
    readonly property color rimActive: "#52ffffff"
    readonly property color textPrimary: "#eceff4"
    readonly property color textMuted: "#a5b1c2"
    readonly property color dangerRed: "#f38ba8"

    property date currentNow: new Date()
    property int currentUserIndex: 0
    property int currentSessionIndex: 0
    property bool authenticating: false
    property string errorText: ""
    property string statusText: ""
    property string pendingPowerAction: ""
    property real shakeOffset: 0.0
    property real bubbleOpacity: 0.0
    property real bubbleOffsetY: 16.0
    property bool sessionMenuOpen: false
    property bool userMenuOpen: false
    property bool usePrimaryWallpaper: true

    readonly property bool isInteractive: pwdInput.text.length > 0
                                        || root.authenticating
                                        || root.errorText !== ""
                                        || sessionMenuOpen
                                        || userMenuOpen

    readonly property var currentUserEntry: {
        if (userRepeater.count <= 0) {
            return { name: (typeof userModel !== "undefined" && userModel.lastUser) ? userModel.lastUser : "user", realName: "", icon: "" };
        }
        const safeIdx = Math.max(0, Math.min(root.currentUserIndex, userRepeater.count - 1));
        return userRepeater.itemAt(safeIdx) || { name: "user", realName: "", icon: "" };
    }

    readonly property string rawUserName: root.currentUserEntry ? (root.currentUserEntry.name || "user") : "user"

    readonly property string currentUserIconSource: {
        const rawIcon = (root.currentUserEntry && root.currentUserEntry.icon) ? String(root.currentUserEntry.icon).trim() : "";
        if (rawIcon !== "") {
            if (rawIcon.indexOf("file://") === 0 || rawIcon.indexOf("qrc:") === 0) return rawIcon;
            if (rawIcon.charAt(0) === "/") return "file://" + rawIcon;
        }
        return root.rawUserName ? ("assets/user-" + root.rawUserName + ".face") : "";
    }

    readonly property string friendlyUserName: {
        const rn = root.currentUserEntry && root.currentUserEntry.realName ? root.currentUserEntry.realName.trim() : "";
        const base = rn !== "" ? rn : root.rawUserName;
        if (!base) return "Friend";
        return base.charAt(0).toUpperCase() + base.slice(1);
    }

    readonly property string timeGreeting: {
        const h = root.currentNow.getHours();
        if (h >= 5 && h < 12) return "Good morning";
        if (h >= 12 && h < 17) return "Good afternoon";
        if (h >= 17 && h < 22) return "Good evening";
        return "Hello there";
    }

    readonly property string currentSessionName: {
        if (sessionRepeater.count <= 0) return "Hyprland";
        const safeIdx = Math.max(0, Math.min(root.currentSessionIndex, sessionRepeater.count - 1));
        const it = sessionRepeater.itemAt(safeIdx);
        return it ? it.sessionName : "Hyprland";
    }

    FontLoader {
        id: caveatFont
        source: "assets/Caveat.ttf"
    }

    // Populate user & session items safely from SDDM C++ models
    Repeater {
        id: userRepeater
        model: (typeof userModel !== "undefined") ? userModel : []
        delegate: Item {
            required property int index
            required property string name
            required property string realName
            required property string icon
        }
    }

    Repeater {
        id: sessionRepeater
        model: (typeof sessionModel !== "undefined") ? sessionModel : []
        delegate: Item {
            required property int index
            required property string name
            readonly property string sessionName: name
        }
    }

    function pickInitialIndices() {
        if (typeof userModel !== "undefined" && userModel.lastIndex >= 0 && userModel.lastIndex < userRepeater.count) {
            root.currentUserIndex = userModel.lastIndex;
        } else {
            root.currentUserIndex = 0;
        }

        let preferredSession = -1;
        if (typeof sessionModel !== "undefined" && sessionModel.lastIndex >= 0 && sessionModel.lastIndex < sessionRepeater.count) {
            preferredSession = sessionModel.lastIndex;
        }
        // Prefer Hyprland if no previous selection exists
        if (preferredSession < 0) {
            for (let i = 0; i < sessionRepeater.count; i++) {
                const nm = (sessionRepeater.itemAt(i).sessionName || "").toLowerCase();
                if (nm.indexOf("hyprland") !== -1) {
                    preferredSession = i;
                    break;
                }
            }
        }
        root.currentSessionIndex = Math.max(0, preferredSession);
    }

    function focusPassword() {
        Qt.callLater(function() {
            pwdInput.forceActiveFocus();
        });
    }

    function submitLogin() {
        if (root.authenticating) return;
        if (pwdInput.text.length === 0) {
            root.errorText = "Enter your password first";
            shakeAnim.restart();
            sidrAvatar.triggerErrorShake();
            return;
        }
        root.errorText = "";
        root.statusText = "Unlocking desktop…";
        root.authenticating = true;
        if (typeof sddm !== "undefined") {
            sddm.login(root.rawUserName, pwdInput.text, root.currentSessionIndex);
        }
    }

    Component.onCompleted: {
        pickInitialIndices();
        focusPassword();
        bootChoreoTimer.restart();
    }

    Connections {
        target: (typeof sddm !== "undefined") ? sddm : null
        ignoreUnknownSignals: true

        function onInformationMessage(message) {
            if (message && String(message).trim() !== "") {
                root.statusText = String(message).trim();
            }
        }

        function onErrorMessage(message) {
            if (message && String(message).trim() !== "") {
                root.errorText = String(message).trim();
            }
        }

        function onLoginFailed() {
            root.authenticating = false;
            root.statusText = "";
            root.errorText = "Incorrect password — try again";
            pwdInput.text = "";
            shakeAnim.restart();
            sidrAvatar.triggerErrorShake();
            root.focusPassword();
        }

        function onLoginSucceeded() {
            root.authenticating = false;
            root.errorText = "";
            root.statusText = "Welcome back, " + root.friendlyUserName + "!";
            sidrAvatar.triggerUnlockSuccess();
        }
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: root.currentNow = new Date()
    }

    Timer {
        id: bootChoreoTimer
        interval: 160
        onTriggered: {
            sidrAvatar.triggerPopOutAndGreet();
            bubbleRevealAnim.restart();
        }
    }

    Timer {
        id: powerConfirmResetTimer
        interval: 4000
        onTriggered: root.pendingPowerAction = ""
    }

    ParallelAnimation {
        id: bubbleRevealAnim
        NumberAnimation {
            target: root
            property: "bubbleOpacity"
            from: 0.0
            to: 1.0
            duration: 420
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "bubbleOffsetY"
            from: 18.0
            to: 0.0
            duration: 480
            easing.type: Easing.OutBack
            easing.overshoot: 1.25
        }
    }

    SequentialAnimation {
        id: shakeAnim
        NumberAnimation { target: root; property: "shakeOffset"; to: -10; duration: 48; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: 10;  duration: 64; easing.type: Easing.InOutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: -7;  duration: 56; easing.type: Easing.InOutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: 5;   duration: 48; easing.type: Easing.InOutQuad }
        NumberAnimation { target: root; property: "shakeOffset"; to: 0;   duration: 44; easing.type: Easing.OutQuad }
    }

    // Track cursor across screen so Sidr Avatar playfully follows pointer
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        onPositionChanged: function(mouse) {
            sidrAvatar.pointerActive = true;
            sidrAvatar.lookX = Math.max(-1.0, Math.min(1.0, (mouse.x / Math.max(1, root.width) - 0.5) * 2.1));
            sidrAvatar.lookY = Math.max(-1.0, Math.min(1.0, (mouse.y / Math.max(1, root.height) - 0.5) * 2.1));
        }
    }

    // Wallpaper backdrop (static image or live video/GIF -> fallback vector gradient)
    Item {
        id: backdropStage
        anchors.fill: parent

        Image {
            id: bgImage
            anchors.fill: parent
            source: root.usePrimaryWallpaper && typeof config !== "undefined" && config.Background
                    ? config.Background
                    : "assets/backdrop.svg"
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            onStatusChanged: {
                if (status === Image.Error && root.usePrimaryWallpaper) {
                    root.usePrimaryWallpaper = false;
                }
            }
        }

        AnimatedImage {
            id: bgAnimated
            anchors.fill: parent
            source: root.cfgIsLiveGif ? root.cfgLiveBackground : ""
            playing: root.cfgIsLiveGif
            fillMode: Image.PreserveAspectCrop
            visible: root.cfgIsLiveGif && status === Image.Ready
        }

        Loader {
            id: bgVideoLoader
            anchors.fill: parent
            active: root.cfgIsLive && !root.cfgIsLiveGif
            sourceComponent: Item {
                anchors.fill: parent

                VideoOutput {
                    id: sddmVideoOut
                    anchors.fill: parent
                    fillMode: VideoOutput.PreserveAspectCrop
                }

                MediaPlayer {
                    id: sddmVideoPlayer
                    source: root.cfgLiveBackground
                    videoOutput: sddmVideoOut
                    loops: MediaPlayer.Infinite
                    activeAudioTrack: -1
                    Component.onCompleted: play()
                }
            }
        }
    }

    MultiEffect {
        anchors.fill: parent
        source: backdropStage
        visible: bgImage.status === Image.Ready || bgAnimated.visible || bgVideoLoader.active
        blurEnabled: true
        blurMax: 42
        blur: root.cfgBackgroundBlur >= 0
              ? (root.isInteractive ? Math.min(1.0, (root.cfgBackgroundBlur / 100.0) + 0.22) : (root.cfgBackgroundBlur / 100.0))
              : (root.isInteractive ? 0.52 : 0.24)

        Behavior on blur {
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: root.cfgBackgroundDim >= 0 ? (root.cfgBackgroundDim / 100.0) : 0.0
        visible: opacity > 0
    }

    // Subtle dark atmosphere scrim so frosted glass always remains crisp
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#520d111a" }
            GradientStop { position: 0.55; color: "#420e121c" }
            GradientStop { position: 1.0; color: "#760a0d14" }
        }
    }

    // Dismiss dropdowns if background clicked
    MouseArea {
        anchors.fill: parent
        z: 1
        visible: root.sessionMenuOpen || root.userMenuOpen
        onClicked: {
            root.sessionMenuOpen = false;
            root.userMenuOpen = false;
            root.focusPassword();
        }
    }

    // Top-Left System Status Chip (Hostname / Caps Lock indicator)
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: 24
        anchors.leftMargin: 28
        radius: 16
        height: 32
        width: topLeftRow.implicitWidth + 24
        color: root.glassSurface
        border.width: 1
        border.color: root.rimSubtle

        RowLayout {
            id: topLeftRow
            anchors.centerIn: parent
            spacing: 8

            Rectangle {
                Layout.preferredWidth: 7
                Layout.preferredHeight: 7
                radius: 4
                color: root.accentCyan
            }

            Text {
                text: (typeof sddm !== "undefined" && sddm.hostName) ? ("Sidr · " + sddm.hostName) : "Sidr Desktop"
                font.family: root.cfgFontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: root.textPrimary
            }
        }
    }

    // Top-Center Floating Clock & Date
    ColumnLayout {
        id: clockBlock
        anchors.top: parent.top
        anchors.topMargin: 64
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 2

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: Qt.formatDateTime(root.currentNow, root.cfgClockFmt)
            font.family: root.cfgFontSans
            font.pixelSize: 82
            font.weight: Font.DemiBold
            font.letterSpacing: -2
            font.features: ({ "tnum": 1 })
            color: "#f5ffffff"
        }

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: Qt.formatDateTime(root.currentNow, "dddd, d MMMM yyyy")
            font.family: root.cfgFontSans
            font.pixelSize: 17
            font.weight: Font.Medium
            color: "#d8eceff4"
        }
    }

    // Center Stage: Pop-out Sidr AI Avatar + Personal Greeting + Frosted Login Capsule
    ColumnLayout {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 54
        spacing: 16

        // Soft glowing aura behind Sidr Mochi avatar
        Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 146
            implicitHeight: 146

            Rectangle {
                anchors.centerIn: parent
                width: 126
                height: 126
                radius: 63
                color: "#2288c0d0"
                border.width: 1.5
                border.color: "#38cba6f7"
                opacity: sidrAvatar.popOpacity
                scale: sidrAvatar.popScale
            }

            SidrBuddyAvatar {
                id: sidrAvatar
                anchors.centerIn: parent
                buddySize: 132
                accentColor: root.accentCyan
            }
        }

        // Personalized Speech Bubble ("Good afternoon, Hell!")
        Rectangle {
            id: greetingBubble
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: Math.max(300, greetCol.implicitWidth + 44)
            implicitHeight: greetCol.implicitHeight + 22
            radius: 20
            color: root.glassSurface
            border.width: 1
            border.color: root.rimActive
            opacity: root.bubbleOpacity
            transform: Translate { y: root.bubbleOffsetY }

            ColumnLayout {
                id: greetCol
                anchors.centerIn: parent
                spacing: 4

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 8

                    Text {
                        text: root.timeGreeting + ","
                        font.family: caveatFont.status === FontLoader.Ready ? caveatFont.name : root.cfgFontSans
                        font.pixelSize: caveatFont.status === FontLoader.Ready ? 28 : 22
                        font.weight: Font.Bold
                        color: root.accentPrimary
                    }

                    Text {
                        text: root.friendlyUserName + "!"
                        font.family: root.cfgFontSans
                        font.pixelSize: 22
                        font.weight: Font.Bold
                        color: root.textPrimary
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.statusText !== ""
                          ? root.statusText
                          : (root.errorText !== ""
                             ? root.errorText
                             : ("Sidr is ready to launch " + root.currentSessionName))
                    font.family: root.cfgFontSans
                    font.pixelSize: 12
                    font.weight: root.errorText !== "" ? Font.DemiBold : Font.Normal
                    color: root.errorText !== "" ? root.dangerRed : root.textMuted
                }
            }
        }

        // User Chip (shows active user + click-to-switch when multiple users exist)
        Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: userChip.implicitWidth
            implicitHeight: userChip.implicitHeight
            z: 5

            Rectangle {
                id: userChip
                implicitWidth: userChipRow.implicitWidth + 24
                implicitHeight: 40
                radius: 20
                color: userChipMouse.containsMouse ? root.glassRecessed : "#6e1b212d"
                border.width: 1
                border.color: root.userMenuOpen ? root.accentCyan : root.rimSubtle

                RowLayout {
                    id: userChipRow
                    anchors.centerIn: parent
                    spacing: 9

                    Item {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28

                        Rectangle {
                            anchors.fill: parent
                            radius: 14
                            visible: chipAvatarImg.status !== Image.Ready
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: root.accentPrimary }
                                GradientStop { position: 1.0; color: root.accentCyan }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: root.friendlyUserName.charAt(0)
                                font.family: root.cfgFontSans
                                font.pixelSize: 12
                                font.weight: Font.Bold
                                color: "#11111b"
                            }
                        }

                        Item {
                            id: chipAvatarClipHost
                            anchors.fill: parent
                            visible: chipAvatarImg.status === Image.Ready

                            Image {
                                id: chipAvatarImg
                                anchors.fill: parent
                                source: root.currentUserIconSource
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                                visible: false
                            }

                            Rectangle {
                                id: chipAvatarMask
                                anchors.fill: parent
                                radius: 14
                                color: "#ffffff"
                                layer.enabled: true
                                visible: false
                            }

                            MultiEffect {
                                anchors.fill: parent
                                source: chipAvatarImg
                                maskEnabled: true
                                maskSource: chipAvatarMask
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: 14
                            color: "transparent"
                            border.width: 1
                            border.color: chipAvatarImg.status === Image.Ready ? root.accentCyan : "transparent"
                        }
                    }

                    Text {
                        text: root.rawUserName
                        font.family: root.cfgFontMono
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        color: root.textPrimary
                    }

                    Text {
                        visible: userRepeater.count > 1
                        text: "▾"
                        font.pixelSize: 11
                        color: root.textMuted
                    }
                }

                MouseArea {
                    id: userChipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: userRepeater.count > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (userRepeater.count > 1) {
                            root.userMenuOpen = !root.userMenuOpen;
                            root.sessionMenuOpen = false;
                        }
                    }
                }
            }

            // Multi-user dropdown
            Rectangle {
                visible: root.userMenuOpen && userRepeater.count > 1
                anchors.top: userChip.bottom
                anchors.topMargin: 6
                anchors.horizontalCenter: userChip.horizontalCenter
                width: Math.max(180, userMenuCol.implicitWidth + 16)
                height: userMenuCol.implicitHeight + 12
                radius: 14
                color: "#e6151a24"
                border.width: 1
                border.color: root.rimActive

                ColumnLayout {
                    id: userMenuCol
                    anchors.centerIn: parent
                    width: parent.width - 12
                    spacing: 4

                    Repeater {
                        model: (typeof userModel !== "undefined") ? userModel : []
                        delegate: Rectangle {
                            id: userDelegate
                            required property int index
                            required property string name
                            required property string realName
                            required property string icon

                            readonly property string itemIconUrl: {
                                const ic = userDelegate.icon ? userDelegate.icon.trim() : "";
                                if (ic !== "") {
                                    if (ic.indexOf("file://") === 0 || ic.indexOf("qrc:") === 0) return ic;
                                    if (ic.charAt(0) === "/") return "file://" + ic;
                                }
                                return userDelegate.name ? ("assets/user-" + userDelegate.name + ".face") : "";
                            }

                            Layout.fillWidth: true
                            height: 34
                            radius: 10
                            color: uItemMouse.containsMouse || userDelegate.index === root.currentUserIndex ? "#3388c0d0" : "transparent"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 10
                                spacing: 8

                                Item {
                                    Layout.preferredWidth: 22
                                    Layout.preferredHeight: 22

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 11
                                        visible: uAvImg.status !== Image.Ready
                                        color: "#3888c0d0"

                                        Text {
                                            anchors.centerIn: parent
                                            text: (userDelegate.name || "U").charAt(0).toUpperCase()
                                            font.family: root.cfgFontSans
                                            font.pixelSize: 10
                                            font.weight: Font.Bold
                                            color: root.textPrimary
                                        }
                                    }

                                    Image {
                                        id: uAvImg
                                        anchors.fill: parent
                                        source: userDelegate.itemIconUrl
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        visible: false
                                    }

                                    Rectangle {
                                        id: uAvMask
                                        anchors.fill: parent
                                        radius: 11
                                        color: "#ffffff"
                                        layer.enabled: true
                                        visible: false
                                    }

                                    MultiEffect {
                                        anchors.fill: parent
                                        visible: uAvImg.status === Image.Ready
                                        source: uAvImg
                                        maskEnabled: true
                                        maskSource: uAvMask
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (userDelegate.realName && userDelegate.realName.trim() !== "")
                                          ? (userDelegate.realName + " (" + userDelegate.name + ")")
                                          : userDelegate.name
                                    font.family: root.cfgFontSans
                                    font.pixelSize: 12
                                    color: root.textPrimary
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: uItemMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.currentUserIndex = userDelegate.index;
                                    root.userMenuOpen = false;
                                    root.errorText = "";
                                    pwdInput.text = "";
                                    sidrAvatar.triggerGreet();
                                    root.focusPassword();
                                }
                            }
                        }
                    }
                }
            }
        }

        // Frosted Password Pill (exact sibling of LockScreen.qml)
        Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 304
            implicitHeight: 46

            Rectangle {
                id: passwordPill
                x: root.shakeOffset
                width: parent.width
                height: parent.height
                radius: 23
                color: root.glassSurface
                border.width: 1.5
                border.color: root.errorText !== ""
                              ? root.dangerRed
                              : (pwdInput.activeFocus ? root.accentCyan : root.rimSubtle)

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.focusPassword()
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 18
                    anchors.rightMargin: 7
                    spacing: 8

                    TextInput {
                        id: pwdInput
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        color: root.textPrimary
                        selectionColor: root.accentPrimary
                        selectedTextColor: "#11111b"
                        font.family: root.cfgFontSans
                        font.pixelSize: 14
                        enabled: !root.authenticating
                        clip: true

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: root.authenticating ? "Verifying…" : "Enter Password"
                            font.family: root.cfgFontSans
                            font.pixelSize: 13
                            color: root.textMuted
                            visible: pwdInput.text.length === 0
                        }

                        Keys.onReturnPressed: root.submitLogin()
                        Keys.onEnterPressed: root.submitLogin()
                        Keys.onEscapePressed: {
                            pwdInput.text = "";
                            root.errorText = "";
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: 16
                        color: submitMouse.containsMouse ? root.accentPrimary : "#28ffffff"
                        visible: pwdInput.text.length > 0 || root.authenticating

                        Text {
                            anchors.centerIn: parent
                            text: root.authenticating ? "…" : "→"
                            font.family: root.cfgFontSans
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: submitMouse.containsMouse ? "#11111b" : root.textPrimary
                        }

                        MouseArea {
                            id: submitMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.submitLogin()
                        }
                    }
                }
            }
        }
    }

    // Bottom-Left Desktop Session Selector Pill
    Item {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: 24
        anchors.leftMargin: 28
        implicitWidth: sessionPill.implicitWidth
        implicitHeight: sessionPill.implicitHeight
        z: 5

        Rectangle {
            visible: root.sessionMenuOpen && sessionRepeater.count > 0
            anchors.bottom: sessionPill.top
            anchors.bottomMargin: 8
            anchors.left: sessionPill.left
            width: Math.max(210, sessionMenuCol.implicitWidth + 16)
            height: sessionMenuCol.implicitHeight + 12
            radius: 14
            color: "#e6151a24"
            border.width: 1
            border.color: root.rimActive

            ColumnLayout {
                id: sessionMenuCol
                anchors.centerIn: parent
                width: parent.width - 12
                spacing: 4

                Repeater {
                    model: (typeof sessionModel !== "undefined") ? sessionModel : []
                    delegate: Rectangle {
                        id: sessionDelegate
                        required property int index
                        required property string name

                        Layout.fillWidth: true
                        height: 30
                        radius: 10
                        color: sItemMouse.containsMouse || sessionDelegate.index === root.currentSessionIndex ? "#33cba6f7" : "transparent"

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            text: sessionDelegate.name
                            font.family: root.cfgFontSans
                            font.pixelSize: 12
                            font.weight: sessionDelegate.index === root.currentSessionIndex ? Font.DemiBold : Font.Normal
                            color: root.textPrimary
                        }

                        MouseArea {
                            id: sItemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.currentSessionIndex = sessionDelegate.index;
                                root.sessionMenuOpen = false;
                                root.focusPassword();
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: sessionPill
            implicitWidth: sessionPillRow.implicitWidth + 24
            implicitHeight: 34
            radius: 17
            color: sessionMouse.containsMouse ? root.glassRecessed : root.glassSurface
            border.width: 1
            border.color: root.sessionMenuOpen ? root.accentPrimary : root.rimSubtle

            RowLayout {
                id: sessionPillRow
                anchors.centerIn: parent
                spacing: 8

                Text {
                    text: "Session:"
                    font.family: root.cfgFontSans
                    font.pixelSize: 11
                    color: root.textMuted
                }

                Text {
                    text: root.currentSessionName
                    font.family: root.cfgFontSans
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: root.textPrimary
                }

                Text {
                    text: "▴"
                    font.pixelSize: 10
                    color: root.textMuted
                }
            }

            MouseArea {
                id: sessionMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.sessionMenuOpen = !root.sessionMenuOpen;
                    root.userMenuOpen = false;
                }
            }
        }
    }

    // Bottom-Right Power Controls (Sleep, 2-click Confirm Restart & Shut Down)
    RowLayout {
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.bottomMargin: 24
        anchors.rightMargin: 28
        spacing: 8
        z: 5

        Rectangle {
            visible: typeof sddm === "undefined" || sddm.canSuspend
            radius: 16
            implicitHeight: 32
            implicitWidth: sleepLabel.implicitWidth + 24
            color: sleepArea.containsMouse ? root.glassRecessed : root.glassSurface
            border.width: 1
            border.color: root.rimSubtle

            Text {
                id: sleepLabel
                anchors.centerIn: parent
                text: "Sleep"
                font.family: root.cfgFontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: root.textPrimary
            }

            MouseArea {
                id: sleepArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.pendingPowerAction = "";
                    if (typeof sddm !== "undefined") sddm.suspend();
                }
            }
        }

        Rectangle {
            id: rebootBtn
            visible: typeof sddm === "undefined" || sddm.canReboot
            readonly property bool confirming: root.pendingPowerAction === "reboot"
            radius: 16
            implicitHeight: 32
            implicitWidth: rebootLabel.implicitWidth + 24
            color: confirming ? root.accentPrimary : (rebootArea.containsMouse ? root.glassRecessed : root.glassSurface)
            border.width: 1
            border.color: confirming ? root.accentPrimary : root.rimSubtle

            Text {
                id: rebootLabel
                anchors.centerIn: parent
                text: rebootBtn.confirming ? "Confirm Restart?" : "Restart"
                font.family: root.cfgFontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: rebootBtn.confirming ? "#11111b" : root.textPrimary
            }

            MouseArea {
                id: rebootArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.pendingPowerAction === "reboot") {
                        root.pendingPowerAction = "";
                        if (typeof sddm !== "undefined") sddm.reboot();
                    } else {
                        root.pendingPowerAction = "reboot";
                        powerConfirmResetTimer.restart();
                    }
                }
            }
        }

        Rectangle {
            id: powerBtn
            visible: typeof sddm === "undefined" || sddm.canPowerOff
            readonly property bool confirming: root.pendingPowerAction === "poweroff"
            radius: 16
            implicitHeight: 32
            implicitWidth: powerLabel.implicitWidth + 24
            color: confirming ? root.dangerRed : (powerArea.containsMouse ? root.glassRecessed : root.glassSurface)
            border.width: 1
            border.color: confirming ? root.dangerRed : root.rimSubtle

            Text {
                id: powerLabel
                anchors.centerIn: parent
                text: powerBtn.confirming ? "Confirm Shut Down?" : "Shut Down"
                font.family: root.cfgFontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: powerBtn.confirming ? "#11111b" : root.dangerRed
            }

            MouseArea {
                id: powerArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.pendingPowerAction === "poweroff") {
                        root.pendingPowerAction = "";
                        if (typeof sddm !== "undefined") sddm.powerOff();
                    } else {
                        root.pendingPowerAction = "poweroff";
                        powerConfirmResetTimer.restart();
                    }
                }
            }
        }
    }
}
