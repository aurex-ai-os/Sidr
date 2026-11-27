pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Mpris
import "../../themes"
import "../../components"

Item {
    id: notch

    property string clockFormat: "HH:mm"
    property bool pinned: false
    property bool pillHovered: false
    property bool hubHovered: false
    property int _posTick: 0

    signal askAiRequested()

    readonly property bool expanded: notch.pinned || notch.pillHovered || notch.hubHovered

    readonly property var activePlayer: {
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool hasPlayer: notch.activePlayer !== null
    readonly property bool isPlaying: notch.hasPlayer && notch.activePlayer.isPlaying

    function formatTime(secs) {
        if (!secs || secs < 0 || !isFinite(secs)) return "0:00";
        const total = Math.floor(secs);
        const m = Math.floor(total / 60);
        const s = total % 60;
        return m + ":" + (s < 10 ? "0" + s : s);
    }

    implicitWidth: pillRect.implicitWidth
    implicitHeight: 26

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    Timer {
        interval: 1000
        running: notch.isPlaying && notch.expanded
        repeat: true
        onTriggered: notch._posTick++
    }

    Timer {
        id: closeGraceTimer
        interval: 240
        repeat: false
    }

    // Compact Center Dynamic Island Pill (flush inside TopPanel center capsule)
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
            ColorAnimation { duration: Tokens.animFast }
        }

        Behavior on implicitWidth {
            NumberAnimation { duration: Tokens.animFast }
        }

        RowLayout {
            id: pillRow
            anchors.centerIn: parent
            spacing: Tokens.spaceSm

            // Live MPRIS audio visualizer bars when media is playing
            Row {
                visible: notch.isPlaying
                spacing: 2
                Layout.alignment: Qt.AlignVCenter

                Repeater {
                    model: 3

                    delegate: Rectangle {
                        id: eqBar
                        required property int index
                        width: 3
                        height: Tokens.reducedMotion ? (eqBar.index === 1 ? 12 : 8) : 6
                        radius: 1.5
                        anchors.bottom: parent.bottom
                        color: notch.pinned ? Tokens.accentText : Tokens.accentMauve

                        SequentialAnimation on height {
                            running: notch.isPlaying && !Tokens.reducedMotion
                            loops: Animation.Infinite
                            PauseAnimation { duration: eqBar.index * 110 }
                            NumberAnimation { to: 13; duration: 280; easing.type: Easing.InOutQuad }
                            NumberAnimation { to: 5; duration: 280; easing.type: Easing.InOutQuad }
                        }
                    }
                }
            }

            Text {
                text: Qt.formatDateTime(clock.date, notch.clockFormat)
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: notch.pinned ? Tokens.accentText : Tokens.text
            }

            Text {
                visible: notch.isPlaying && notch.activePlayer.trackTitle !== ""
                Layout.maximumWidth: 140
                elide: Text.ElideRight
                text: "· " + (notch.activePlayer ? notch.activePlayer.trackTitle : "")
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeXs
                color: notch.pinned ? Tokens.accentText : Tokens.subtext1
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: notch.pillHovered = true
            onExited: {
                notch.pillHovered = false;
                closeGraceTimer.restart();
            }
            onClicked: notch.pinned = !notch.pinned
        }
    }

    // Expanded Mini-Hub Overlay with smooth scale/opacity transition
    PanelWindow {
        id: hubWindow

        visible: notch.expanded
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        implicitWidth: 380
        implicitHeight: Math.max(1, hubCard.implicitHeight)

        anchors {
            top: true
        }

        margins {
            top: Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-notch"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        StyledRect {
            id: hubCard
            width: hubWindow.implicitWidth
            implicitHeight: hubLayout.implicitHeight + Tokens.spaceLg * 2
            variant: "popup"
            opacity: notch.expanded ? 1.0 : 0.0
            scale: notch.expanded ? 1.0 : 0.96

            Behavior on opacity {
                NumberAnimation { duration: Tokens.animNormal }
            }

            Behavior on scale {
                NumberAnimation { duration: Tokens.animNormal }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onEntered: notch.hubHovered = true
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

                RowLayout {
                    Layout.fillWidth: true

                    ColumnLayout {
                        spacing: 1
                        Text {
                            text: Qt.formatDateTime(clock.date, "HH:mm")
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXl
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

                    StyledRect {
                        variant: notch.pinned ? "focus" : "internal"
                        hovered: pinMouse.containsMouse
                        implicitHeight: 26
                        implicitWidth: pinLabel.implicitWidth + Tokens.spaceMd

                        Text {
                            id: pinLabel
                            anchors.centerIn: parent
                            text: notch.pinned ? "󰐃 Pinned" : "󰐄 Pin"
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

                // MPRIS Media Card
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: mediaCol.implicitHeight + Tokens.spaceMd * 2
                    variant: "internal"

                    ColumnLayout {
                        id: mediaCol
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceMd

                            Rectangle {
                                implicitWidth: 46
                                implicitHeight: 46
                                radius: Tokens.radiusMd
                                color: Tokens.surface1
                                clip: true

                                Image {
                                    id: artImg
                                    anchors.fill: parent
                                    fillMode: Image.PreserveAspectCrop
                                    visible: notch.hasPlayer && notch.activePlayer.trackArtUrl !== ""
                                    source: notch.hasPlayer ? notch.activePlayer.trackArtUrl : ""
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !artImg.visible || artImg.status !== Image.Ready
                                    text: "󰎈"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 20
                                    color: Tokens.accentMauve
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: notch.hasPlayer
                                          ? (notch.activePlayer.trackTitle || notch.activePlayer.identity || "Media Player")
                                          : "No Active Media"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeMd
                                    font.weight: Font.Bold
                                    color: Tokens.text
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: notch.hasPlayer
                                          ? (notch.activePlayer.trackArtist || notch.activePlayer.identity || "Ready")
                                          : "Play audio in browser or player to control"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }
                            }
                        }

                        ColumnLayout {
                            id: mediaProgressCol
                            Layout.fillWidth: true
                            visible: notch.hasPlayer
                            spacing: Tokens.spaceXs

                            readonly property real curPos: {
                                void(notch._posTick);
                                return notch.hasPlayer ? (notch.activePlayer.position || 0) : 0;
                            }
                            readonly property real totalLen: notch.hasPlayer ? (notch.activePlayer.length || 0) : 0
                            readonly property real progress: totalLen > 0 ? Math.max(0, Math.min(1, curPos / totalLen)) : 0

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 5
                                radius: Tokens.radiusPill
                                color: Tokens.surface1

                                Rectangle {
                                    height: parent.height
                                    width: mediaProgressCol.progress * parent.width
                                    radius: Tokens.radiusPill
                                    color: Tokens.accentMauve
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true

                                Text {
                                    text: notch.formatTime(mediaProgressCol.curPos)
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.features: ({ "tnum": 1 })
                                    color: Tokens.subtext0
                                }

                                Item { Layout.fillWidth: true }

                                Row {
                                    spacing: Tokens.spaceSm

                                    StyledRect {
                                        variant: "pill"
                                        hovered: prevMouse.containsMouse
                                        implicitWidth: 28
                                        implicitHeight: 26

                                        MonoIcon {
                                            anchors.centerIn: parent
                                            name: "prev"
                                            size: 13
                                            color: (notch.hasPlayer && notch.activePlayer.canGoPrevious) ? Tokens.text : Tokens.overlay0
                                        }

                                        MouseArea {
                                            id: prevMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (notch.hasPlayer && notch.activePlayer.canGoPrevious) {
                                                    notch.activePlayer.previous();
                                                }
                                            }
                                        }
                                    }

                                    StyledRect {
                                        variant: "focus"
                                        hovered: playMouse.containsMouse
                                        implicitWidth: 34
                                        implicitHeight: 26

                                        MonoIcon {
                                            anchors.centerIn: parent
                                            name: notch.isPlaying ? "pause" : "play"
                                            size: 14
                                            color: Tokens.accentText
                                        }

                                        MouseArea {
                                            id: playMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (notch.hasPlayer && notch.activePlayer.canTogglePlaying) {
                                                    notch.activePlayer.togglePlaying();
                                                }
                                            }
                                        }
                                    }

                                    StyledRect {
                                        variant: "pill"
                                        hovered: nextMouse.containsMouse
                                        implicitWidth: 28
                                        implicitHeight: 26

                                        MonoIcon {
                                            anchors.centerIn: parent
                                            name: "next"
                                            size: 13
                                            color: (notch.hasPlayer && notch.activePlayer.canGoNext) ? Tokens.text : Tokens.overlay0
                                        }

                                        MouseArea {
                                            id: nextMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (notch.hasPlayer && notch.activePlayer.canGoNext) {
                                                    notch.activePlayer.next();
                                                }
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: notch.formatTime(mediaProgressCol.totalLen)
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.features: ({ "tnum": 1 })
                                    color: Tokens.subtext0
                                }
                            }
                        }
                    }
                }

                StyledRect {
                    Layout.fillWidth: true
                    variant: "pill"
                    hovered: aiQuickMouse.containsMouse
                    implicitHeight: 34

                    Row {
                        anchors.centerIn: parent
                        spacing: Tokens.spaceSm

                        MonoIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "sparkles"
                            size: 14
                            color: Tokens.accentMauve
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Ask AI"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.DemiBold
                            color: Tokens.text
                        }
                    }

                    MouseArea {
                        id: aiQuickMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            notch.pinned = false;
                            notch.pillHovered = false;
                            notch.hubHovered = false;
                            notch.askAiRequested();
                        }
                    }
                }
            }
        }
    }
}
