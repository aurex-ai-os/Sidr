pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Mpris
import "../../themes"
import "../../components"

// Floating music player island anchored immediately to the left of the main Dock pill.
PanelWindow {
    id: islandWin

    property var configStore: null
    property bool revealed: true
    property int iconPx: 32
    property real dockCardWidth: 260

    readonly property bool enabled: islandWin.configStore ? islandWin.configStore.dockEnabled : true
    readonly property bool hovered: islandHover.hovered || musicEdgeHover.hovered
    readonly property real islandWidth: islandCard.width

    readonly property var activePlayer: {
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool hasPlayer: islandWin.activePlayer !== null
    readonly property bool isPlaying: islandWin.hasPlayer && islandWin.activePlayer.isPlaying
    readonly property string trackName: {
        if (!islandWin.hasPlayer) return "No Media";
        const t = islandWin.activePlayer.trackTitle || "";
        return t !== "" ? t : (islandWin.activePlayer.identity || "Playing Media");
    }
    readonly property string artistName: {
        if (!islandWin.hasPlayer) return "Nothing playing";
        const a = islandWin.activePlayer.trackArtist || "";
        return a !== "" ? a : (islandWin.activePlayer.identity || "Media");
    }
    readonly property string artUrl: islandWin.hasPlayer ? (islandWin.activePlayer.trackArtUrl || "") : ""
    readonly property int diskSize: Math.max(32, islandWin.iconPx + 8)
    readonly property int pillHeight: islandWin.iconPx + 24

    visible: islandWin.enabled
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitHeight: islandWin.iconPx + 58

    anchors {
        bottom: true
        left: true
        right: true
    }

    margins {
        bottom: 0
    }

    mask: Region {
        item: islandWin.revealed ? musicHitArea : musicEdgeHotspot
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-dock-music"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Item {
        id: musicEdgeHotspot
        anchors.bottom: parent.bottom
        height: 6
        width: islandCard.width + 8
        x: Math.max(8, Math.round((islandWin.width - islandWin.dockCardWidth) / 2) - width - 8)

        HoverHandler {
            id: musicEdgeHover
        }
    }

    Item {
        id: musicHitArea
        anchors.bottom: parent.bottom
        height: islandWin.iconPx + 56
        width: islandCard.width + 8
        x: Math.max(8, Math.round((islandWin.width - islandWin.dockCardWidth) / 2) - width - 8)

        HoverHandler {
            id: islandHover
        }

        StyledRect {
            id: islandCard
            anchors.right: parent.right
            anchors.rightMargin: 4
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            variant: "bar"
            radius: Math.round(islandWin.pillHeight / 2)
            implicitHeight: islandWin.pillHeight
            implicitWidth: islandRow.implicitWidth + 18
            opacity: islandWin.revealed ? 1.0 : 0.0
            scale: islandWin.revealed ? 1.0 : 0.94

            transform: Translate {
                y: islandWin.revealed ? 0 : (islandWin.iconPx + 54)

                Behavior on y {
                    NumberAnimation {
                        duration: Tokens.reducedMotion ? 0 : 280
                        easing.type: islandWin.revealed ? Easing.OutExpo : Easing.InCubic
                    }
                }
            }

            Behavior on implicitWidth {
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }

            Behavior on scale {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 240
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on opacity {
                NumberAnimation { duration: Tokens.reducedMotion ? 0 : 180 }
            }

            RowLayout {
                id: islandRow
                anchors.centerIn: parent
                spacing: 10

                // Spinning vinyl disk with album artwork
                Item {
                    id: diskSlot
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: islandWin.diskSize
                    implicitHeight: islandWin.diskSize

                    ClippingRectangle {
                        id: diskClip
                        anchors.fill: parent
                        radius: Math.round(islandWin.diskSize / 2)
                        color: "#12131c"
                        border.width: islandWin.isPlaying ? 2 : 1
                        border.color: islandWin.isPlaying ? Tokens.accentMauve : Tokens.rimHighlight

                        Item {
                            id: spinLayer
                            anchors.fill: parent

                            // Smooth continuous spin synced to frames; holds exact angle on pause
                            FrameAnimation {
                                running: islandWin.isPlaying && !Tokens.reducedMotion && islandWin.revealed
                                onTriggered: spinLayer.rotation = (spinLayer.rotation + frameTime * 54) % 360
                            }

                            // Vinyl groove rings visible behind/without art
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 4
                                radius: width / 2
                                color: "transparent"
                                border.width: 1
                                border.color: "#22ffffff"
                            }

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 9
                                radius: width / 2
                                color: "transparent"
                                border.width: 1
                                border.color: "#1affffff"
                            }

                            Image {
                                id: diskArt
                                anchors.fill: parent
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                visible: islandWin.artUrl !== "" && status === Image.Ready
                                source: islandWin.artUrl
                            }

                            // Fallback vinyl label when track has no artwork URL
                            Rectangle {
                                anchors.centerIn: parent
                                visible: !diskArt.visible
                                width: Math.round(islandWin.diskSize * 0.56)
                                height: width
                                radius: width / 2
                                color: islandWin.hasPlayer ? "#30cba6f7" : "#1affffff"
                                border.width: 1
                                border.color: islandWin.isPlaying ? Tokens.accentMauve : "#2affffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰎈"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 13
                                    color: islandWin.hasPlayer ? Tokens.accentMauve : Tokens.subtext0
                                }
                            }
                        }

                        // Vinyl center spindle hole overlay (stays crisp above spinning layer)
                        Rectangle {
                            anchors.centerIn: parent
                            width: 10
                            height: 10
                            radius: 5
                            color: "#11121b"
                            border.width: 1.5
                            border.color: islandWin.isPlaying ? "#d8ffffff" : "#66ffffff"
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (islandWin.hasPlayer && islandWin.activePlayer.canRaise) {
                                islandWin.activePlayer.raise();
                            } else if (islandWin.hasPlayer && islandWin.activePlayer.canTogglePlaying) {
                                islandWin.activePlayer.togglePlaying();
                            }
                        }
                    }
                }

                // Track title & artist/player subtitle (click raises player or toggles play/pause)
                Item {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: Math.min(islandWin.hasPlayer ? 148 : 88, Math.max(trackTitleTxt.implicitWidth, artistTxt.implicitWidth))
                    implicitHeight: titleCol.implicitHeight

                    ColumnLayout {
                        id: titleCol
                        anchors.fill: parent
                        spacing: 1

                        Text {
                            id: trackTitleTxt
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: islandWin.trackName
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: islandWin.hasPlayer ? Tokens.text : Tokens.subtext0
                        }

                        Text {
                            id: artistTxt
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: islandWin.artistName
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: islandWin.isPlaying ? Tokens.accentMauve : Tokens.overlay0
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: islandWin.hasPlayer ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (islandWin.hasPlayer && islandWin.activePlayer.canRaise) {
                                islandWin.activePlayer.raise();
                            } else if (islandWin.hasPlayer && islandWin.activePlayer.canTogglePlaying) {
                                islandWin.activePlayer.togglePlaying();
                            }
                        }
                    }
                }

                // Playback controls: Previous / Play-Pause / Next
                Row {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 3

                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: prevMouse.containsMouse ? Tokens.pillHover : "transparent"

                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "prev"
                            size: 12
                            color: (islandWin.hasPlayer && islandWin.activePlayer.canGoPrevious)
                                   ? Tokens.text
                                   : Tokens.overlay0
                        }

                        MouseArea {
                            id: prevMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (islandWin.hasPlayer && islandWin.activePlayer.canGoPrevious) {
                                    islandWin.activePlayer.previous();
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: 28
                        height: 28
                        radius: 14
                        color: playMouse.containsMouse
                               ? (islandWin.isPlaying ? Tokens.accentMauve : Tokens.pillHover)
                               : (islandWin.isPlaying ? Tokens.accentMauve : "#20ffffff")

                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                        MonoIcon {
                            anchors.centerIn: parent
                            name: islandWin.isPlaying ? "pause" : "play"
                            size: 13
                            color: islandWin.isPlaying
                                   ? Tokens.accentText
                                   : (islandWin.hasPlayer ? Tokens.text : Tokens.overlay0)
                        }

                        MouseArea {
                            id: playMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (islandWin.hasPlayer && islandWin.activePlayer.canTogglePlaying) {
                                    islandWin.activePlayer.togglePlaying();
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: 26
                        height: 26
                        radius: 13
                        color: nextMouse.containsMouse ? Tokens.pillHover : "transparent"

                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "next"
                            size: 12
                            color: (islandWin.hasPlayer && islandWin.activePlayer.canGoNext)
                                   ? Tokens.text
                                   : Tokens.overlay0
                        }

                        MouseArea {
                            id: nextMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (islandWin.hasPlayer && islandWin.activePlayer.canGoNext) {
                                    islandWin.activePlayer.next();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
