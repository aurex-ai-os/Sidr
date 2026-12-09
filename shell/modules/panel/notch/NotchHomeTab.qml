pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell.Widgets
import "../../../themes"
import "../../../components"

ColumnLayout {
    id: root

    property string wallpaperPath: ""
    property string faceUrl: ""
    property string displayName: "User"
    property string hostName: "localhost"
    property string uptimeText: "0m"

    property string clockTimeText: "00:00"
    property string clockDateText: ""
    property string weatherText: "—°C"

    property string scratchpadText: ""
    property bool scratchpadDirty: false

    property bool wifiEnabled: true
    property string wifiSubtext: "Connected"
    property bool bluetoothAvailable: false
    property bool bluetoothEnabled: false
    property bool caffeineActive: false
    property bool nightLightAvailable: false
    property bool nightLightActive: false
    property bool dndActive: false

    property bool brightnessAvailable: true
    property int brightnessPercent: 100
    property string brightnessLabel: "Display"

    signal updateScratchpadDraft(string nextText)
    signal clearScratchpadRequested()
    signal sendNoteToAiClicked(string noteText)
    signal askAiClicked()
    signal wallpaperShortcutClicked()
    signal brightnessSetRequested(int percent)
    signal brightnessStepRequested(int delta)
    signal brightnessTogglePresetRequested()

    signal wifiToggleClicked()
    signal wifiDetailsClicked()
    signal bluetoothToggleClicked()
    signal bluetoothDetailsClicked()
    signal caffeineToggleClicked()
    signal nightLightToggleClicked()
    signal dndToggleClicked()
    signal lockClicked()
    signal profileEditRequested()

    property bool _syncingFromParent: false
    readonly property bool editorActiveFocus: scratchArea.activeFocus

    function clearFocus() {
        if (scratchArea.activeFocus) {
            scratchArea.focus = false;
        }
    }

    onScratchpadTextChanged: {
        if (scratchArea.text !== root.scratchpadText) {
            root._syncingFromParent = true;
            scratchArea.text = root.scratchpadText;
            root._syncingFromParent = false;
        }
    }

    spacing: 10

    // 1. Top Hero Profile Banner Card
    ClippingRectangle {
        id: heroBanner
        Layout.fillWidth: true
        Layout.preferredHeight: 96
        radius: 16
        color: Tokens.glassRecessed
        border.width: 1
        border.color: profileBannerHover.hovered ? Tokens.accentMauve : Tokens.rimHighlight
        scale: profileBannerHover.hovered ? 1.005 : 1.0

        Behavior on border.color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
        Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

        HoverHandler { id: profileBannerHover }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.profileEditRequested()
        }

        // Hover shimmer
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(1, 1, 1, profileBannerHover.hovered ? 0.04 : 0.0)
            Behavior on color { ColorAnimation { duration: 120 } }
        }

        Image {
            id: heroBgImg
            anchors.fill: parent
            source: root.wallpaperPath !== "" ? ("file://" + root.wallpaperPath) : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: Tokens.reducedMotion
        }

        MultiEffect {
            anchors.fill: heroBgImg
            source: heroBgImg
            visible: !Tokens.reducedMotion && heroBgImg.status === Image.Ready
            blurEnabled: true
            blurMax: 28
            blur: 0.36
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#aa11111b" }
                GradientStop { position: 1.0; color: "#6611111b" }
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 12
            spacing: 12

            ClippingRectangle {
                Layout.preferredWidth: 52
                Layout.preferredHeight: 52
                radius: 26
                color: Tokens.glassElevated
                border.width: 2
                border.color: "#44ffffff"

                Image {
                    anchors.fill: parent
                    source: root.faceUrl
                    fillMode: Image.PreserveAspectCrop
                    visible: root.faceUrl !== ""
                    asynchronous: true
                }

                Rectangle {
                    anchors.fill: parent
                    visible: root.faceUrl === ""
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Tokens.accentMauve }
                        GradientStop { position: 1.0; color: Tokens.accentBlue }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: root.displayName.length > 0 ? root.displayName.charAt(0).toUpperCase() : "U"
                        font.family: Tokens.fontSans
                        font.pixelSize: 20
                        font.weight: Font.Bold
                        color: Tokens.accentText
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3

                RowLayout {
                    spacing: 8

                    Text {
                        text: root.displayName
                        font.family: Tokens.fontSans
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        color: "#FFFFFF"
                    }

                    Rectangle {
                        radius: 8
                        implicitHeight: 18
                        implicitWidth: buildTagTxt.implicitWidth + 12
                        color: Qt.rgba(1, 1, 1, 0.16)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.30)

                        Text {
                            id: buildTagTxt
                            anchors.centerIn: parent
                            text: "ai-native-shell · Phase 3.5"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            color: "#FFFFFF"
                        }
                    }
                }

                Text {
                    text: "@" + root.hostName + "  ·  up " + root.uptimeText
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.features: ({ "tnum": 1 })
                    color: Qt.rgba(1, 1, 1, 0.80)
                }
            }

            // Bottom-right wallpaper-picker shortcut button
            StyledRect {
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 10
                variant: "popup"
                hovered: wpShortcutMouse.containsMouse
                radius: 10
                implicitWidth: 28
                implicitHeight: 28
                scale: wpShortcutMouse.pressed ? 0.90 : (wpShortcutMouse.containsMouse ? 1.08 : 1.0)

                Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                MonoIcon {
                    anchors.centerIn: parent
                    name: "image"
                    size: 14
                    color: wpShortcutMouse.containsMouse ? Tokens.accentMauve : Tokens.text
                }

                MouseArea {
                    id: wpShortcutMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.wallpaperShortcutClicked()
                }
            }
        }
    }

    // 1.5 Animated Display Brightness Pill Slider
    Rectangle {
        id: brightPill
        visible: root.brightnessAvailable
        Layout.fillWidth: true
        Layout.preferredHeight: 36
        radius: 14
        color: Tokens.surface
        border.width: 1
        border.color: (brightPill.dragging || brightHover.hovered)
                      ? Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.55)
                      : Tokens.border
        clip: true

        property bool dragging: false
        readonly property real frac: Math.max(0, Math.min(1, root.brightnessPercent / 100.0))

        Behavior on border.color {
            enabled: !Tokens.reducedMotion
            ColorAnimation { duration: Tokens.animFast }
        }

        HoverHandler { id: brightHover }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function(event) {
                const delta = event.angleDelta.y > 0 ? 5 : (event.angleDelta.y < 0 ? -5 : 0);
                if (delta !== 0) {
                    root.brightnessStepRequested(delta);
                    event.accepted = true;
                }
            }
        }

        // Animated progress fill pill
        Rectangle {
            id: brightFill
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.margins: 3
            radius: 11
            width: Math.max(30, 30 + brightPill.frac * Math.max(0, brightPill.width - 6 - 30))
            color: Tokens.accent

            Behavior on width {
                enabled: !brightPill.dragging && !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }

            // Subtle specular sheen along fill top edge
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 1
                radius: 1
                color: Qt.rgba(1, 1, 1, 0.24)
            }

            // Animated Sun Canvas inside left cap (click to toggle comfort dim)
            Item {
                id: sunBtnWrap
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                scale: sunClickMouse.pressed ? 0.86 : (sunClickMouse.containsMouse ? 1.12 : 1.0)

                Behavior on scale {
                    enabled: !Tokens.reducedMotion
                    NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutBack }
                }

                Canvas {
                    id: sunCanvas
                    anchors.centerIn: parent
                    width: 18
                    height: 18
                    rotation: (brightPill.frac - 0.5) * 90

                    readonly property real level: brightPill.frac
                    readonly property color iconTint: Tokens.accentForeground

                    Behavior on rotation {
                        enabled: !Tokens.reducedMotion
                        NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                    }

                    onLevelChanged: requestPaint()
                    onIconTintChanged: requestPaint()
                    Component.onCompleted: requestPaint()

                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        const col = String(sunCanvas.iconTint);
                        ctx.strokeStyle = col;
                        ctx.fillStyle = col;
                        ctx.lineCap = "round";
                        ctx.lineWidth = 1.6;

                        const cx = 9.0;
                        const cy = 9.0;
                        const coreR = 2.4 + sunCanvas.level * 1.3;
                        ctx.beginPath();
                        ctx.arc(cx, cy, coreR, 0, Math.PI * 2);
                        ctx.fill();

                        const innerR = coreR + 1.8;
                        const rayLen = 1.1 + sunCanvas.level * 1.9;
                        for (let i = 0; i < 8; i++) {
                            const ang = (i * Math.PI) / 4.0;
                            ctx.beginPath();
                            ctx.moveTo(cx + Math.cos(ang) * innerR, cy + Math.sin(ang) * innerR);
                            ctx.lineTo(cx + Math.cos(ang) * (innerR + rayLen), cy + Math.sin(ang) * (innerR + rayLen));
                            ctx.stroke();
                        }
                    }
                }

                MouseArea {
                    id: sunClickMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    z: 3
                    onClicked: root.brightnessTogglePresetRequested()
                }
            }
        }

        // Right-aligned live readout ("Display · 85%")
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            z: 2
            scale: brightPill.dragging ? 1.05 : 1.0

            Behavior on scale {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }

            readonly property bool badgeOverFill: brightFill.width > (brightPill.width - 96)

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.brightnessLabel
                font.family: Tokens.fontSans
                font.pixelSize: 10
                font.weight: Font.Medium
                color: parent.badgeOverFill
                       ? Qt.rgba(Tokens.accentForeground.r, Tokens.accentForeground.g, Tokens.accentForeground.b, 0.85)
                       : Tokens.subtext1

                Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.brightnessPercent + "%"
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.Bold
                font.features: ({ "tnum": 1 })
                color: parent.badgeOverFill ? Tokens.accentForeground : Tokens.textPrimary

                Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
            }
        }

        MouseArea {
            id: brightDragArea
            anchors.fill: parent
            anchors.leftMargin: 32
            cursorShape: Qt.PointingHandCursor
            z: 1

            function applyFromX(mx) {
                const totalX = mx + 32;
                const usable = Math.max(1, brightPill.width - 36);
                const frac = Math.max(0, Math.min(1, (totalX - 30) / usable));
                root.brightnessSetRequested(Math.round(frac * 100));
            }

            onPressed: function(mouse) {
                brightPill.dragging = true;
                applyFromX(mouse.x);
            }
            onPositionChanged: function(mouse) {
                if (pressed) applyFromX(mouse.x);
            }
            onReleased: brightPill.dragging = false
            onCanceled: brightPill.dragging = false
        }
    }

    // 2. Bottom Asymmetrical Bento Split (~62% Left Cards / ~38% Right 2x3 Toggles)
    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 10

        // Bottom-Left (~62%): Upper Scratchpad + Lower Big Clock/Weather Card
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: 382
            spacing: 10

            // Upper Card: Quick Scratchpad & AI Handoff
            StyledRect {
                Layout.fillWidth: true
                Layout.fillHeight: true
                variant: "internal"
                radius: 16

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        MonoIcon {
                            name: "sparkles"
                            size: 13
                            color: Tokens.accentMauve
                        }

                        Text {
                            text: "Quick Scratchpad"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: root.scratchpadDirty ? "Saving…" : (scratchArea.text.length + " chars")
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            font.features: ({ "tnum": 1 })
                            color: root.scratchpadDirty ? Tokens.yellow : Tokens.subtext0
                        }

                        StyledRect {
                            variant: "pill"
                            hovered: clearMouse.containsMouse
                            implicitHeight: 20
                            implicitWidth: clearTxt.implicitWidth + 12
                            radius: 9
                            opacity: scratchArea.text.length > 0 ? 1.0 : 0.45

                            Text {
                                id: clearTxt
                                anchors.centerIn: parent
                                text: "Clear"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                color: Tokens.subtext1
                            }

                            MouseArea {
                                id: clearMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (scratchArea.text.length > 0) {
                                        root.clearScratchpadRequested();
                                    }
                                }
                            }
                        }
                    }

                    Flickable {
                        id: padFlick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: width
                        contentHeight: scratchArea.paintedHeight + 6
                        clip: true

                        TextArea.flickable: TextArea {
                            id: scratchArea
                            width: padFlick.width
                            wrapMode: TextEdit.Wrap
                            cursorVisible: scratchArea.activeFocus
                            placeholderText: "Capture quick ideas, snippets, or AI prompts…"
                            placeholderTextColor: Tokens.overlay0
                            color: Tokens.text
                            selectionColor: Tokens.accentMauve
                            selectedTextColor: Tokens.base
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            padding: 0
                            background: Item {}

                            Keys.onEscapePressed: function(event) {
                                event.accepted = true;
                                root.clearFocus();
                            }

                            onTextChanged: {
                                if (root._syncingFromParent) return;
                                root.updateScratchpadDraft(scratchArea.text);
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        StyledRect {
                            Layout.fillWidth: true
                            variant: "pill"
                            hovered: sendMouse.containsMouse
                            implicitHeight: 28
                            radius: 10
                            opacity: scratchArea.text.trim().length > 0 ? 1.0 : 0.65
                            scale: sendMouse.pressed ? 0.96 : (sendMouse.containsMouse ? 1.02 : 1.0)

                            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                            Row {
                                anchors.centerIn: parent
                                spacing: 5

                                MonoIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "sparkles"
                                    size: 12
                                    color: Tokens.accentBlue
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Send to AI"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    color: Tokens.text
                                }
                            }

                            MouseArea {
                                id: sendMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.sendNoteToAiClicked(scratchArea.text.trim())
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: askRow.implicitWidth + 20
                            color: askMouse.containsMouse ? Tokens.accentHover : Tokens.accent
                            implicitHeight: 28
                            radius: 14
                            scale: askMouse.pressed ? 0.95 : (askMouse.containsMouse ? 1.04 : 1.0)

                            Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
                            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

                            Row {
                                id: askRow
                                anchors.centerIn: parent
                                spacing: 5

                                MonoIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "sparkles"
                                    size: 12
                                    color: Tokens.accentForeground
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Ask AI"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    color: Tokens.accentForeground
                                }
                            }

                            MouseArea {
                                id: askMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.askAiClicked()
                            }
                        }
                    }
                }
            }

            // Lower Card: Big Clock, Date & Live Weather
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 80
                color: Tokens.surface
                border.color: Tokens.border
                border.width: 1
                radius: 16

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 14

                    Text {
                        text: root.clockTimeText
                        font.family: Tokens.fontSans
                        font.pixelSize: 38
                        font.weight: Font.Light
                        font.letterSpacing: -1.0
                        font.features: ({ "tnum": 1 })
                        color: Tokens.textPrimary
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 42
                        color: Tokens.rimHighlight
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: root.clockDateText
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: root.weatherText
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.features: ({ "tnum": 1 })
                            color: Tokens.subtext1
                        }
                    }
                }
            }
        }

        // Bottom-Right (~38%): 2x3 Quick-Toggle Tile Grid
        component ToggleTile: Rectangle {
            id: tile
            property string iconName: ""
            property string labelText: ""
            property string subText: ""
            property bool toggled: false
            property bool enabledTile: true
            signal leftClicked()
            signal rightClicked()

            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 14
            color: tile.toggled
                   ? (tileMouse.containsMouse ? Tokens.accentHover : Tokens.accent)
                   : (tileMouse.containsMouse ? Tokens.hover : Tokens.surface)
            opacity: tile.enabledTile ? 1.0 : 0.55
            border.width: 1
            border.color: tile.toggled ? "transparent" : Tokens.border
            scale: tileMouse.pressed ? 0.94 : (tileMouse.containsMouse ? 1.03 : 1.0)

            Behavior on color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
            Behavior on border.color { enabled: !Tokens.reducedMotion; ColorAnimation { duration: Tokens.animFast } }
            Behavior on opacity { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast } }
            Behavior on scale { enabled: !Tokens.reducedMotion; NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

            Column {
                anchors.centerIn: parent
                spacing: 3

                MonoIcon {
                    id: tileIcon
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: tile.iconName
                    size: 16
                    color: tile.toggled ? Tokens.accentForeground : Tokens.textPrimary

                    SequentialAnimation {
                        id: tilePopAnim
                        NumberAnimation { target: tileIcon; property: "scale"; to: 1.24; duration: 90; easing.type: Easing.OutQuad }
                        NumberAnimation { target: tileIcon; property: "scale"; to: 1.0; duration: 140; easing.type: Easing.OutBack }
                    }

                    Connections {
                        target: tile
                        function onToggledChanged() {
                            if (!Tokens.reducedMotion) tilePopAnim.restart();
                        }
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: tile.labelText
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: tile.toggled ? Tokens.accentForeground : Tokens.textPrimary
                }

                Text {
                    visible: tile.subText !== ""
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(implicitWidth, 92)
                    elide: Text.ElideRight
                    text: tile.subText
                    font.family: Tokens.fontSans
                    font.pixelSize: 9
                    color: tile.toggled
                           ? Qt.rgba(Tokens.accentForeground.r, Tokens.accentForeground.g, Tokens.accentForeground.b, 0.86)
                           : Tokens.textSecondary
                }
            }

            MouseArea {
                id: tileMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                    if (mouse.button === Qt.RightButton) {
                        tile.rightClicked();
                    } else {
                        tile.leftClicked();
                    }
                }
            }
        }

        GridLayout {
            Layout.preferredWidth: 230
            Layout.fillHeight: true
            columns: 2
            rows: 3
            columnSpacing: 8
            rowSpacing: 8

            ToggleTile {
                iconName: root.wifiEnabled ? "wifi" : "wifi-off"
                labelText: "Wi-Fi"
                subText: root.wifiEnabled ? root.wifiSubtext : "Off"
                toggled: root.wifiEnabled
                onLeftClicked: root.wifiToggleClicked()
                onRightClicked: root.wifiDetailsClicked()
            }

            ToggleTile {
                iconName: "bluetooth"
                labelText: "Bluetooth"
                subText: !root.bluetoothAvailable ? "No Adapter" : (root.bluetoothEnabled ? "On" : "Off")
                toggled: root.bluetoothAvailable && root.bluetoothEnabled
                onLeftClicked: root.bluetoothToggleClicked()
                onRightClicked: root.bluetoothDetailsClicked()
            }

            ToggleTile {
                iconName: "coffee"
                labelText: "Caffeine"
                subText: root.caffeineActive ? "Awake" : "Idle OK"
                toggled: root.caffeineActive
                onLeftClicked: root.caffeineToggleClicked()
            }

            ToggleTile {
                iconName: "moon"
                labelText: "Night Light"
                subText: root.nightLightActive ? "4200K On" : "Off"
                toggled: root.nightLightActive
                onLeftClicked: root.nightLightToggleClicked()
            }

            ToggleTile {
                iconName: root.dndActive ? "bell-off" : "bell"
                labelText: "DND"
                subText: root.dndActive ? "Silenced" : "Alerts On"
                toggled: root.dndActive
                onLeftClicked: root.dndToggleClicked()
            }

            ToggleTile {
                iconName: "lock"
                labelText: "Lock"
                subText: "Super + L"
                toggled: false
                onLeftClicked: root.lockClicked()
            }
        }
    }
}
