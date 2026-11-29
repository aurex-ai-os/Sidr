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
    property bool expanded: false
    property bool pinned: false
    property int _posTick: 0

    signal askAiRequested()

    readonly property bool enabled: islandWin.configStore ? islandWin.configStore.dockEnabled : true
    readonly property bool popupVisible: islandWin.expanded || islandWin.pinned
    readonly property bool hovered: islandHover.hovered || musicEdgeHover.hovered || popupHover.hovered
    readonly property real islandWidth: islandCard.width

    function formatTime(secs) {
        if (!secs || secs < 0 || !isFinite(secs)) return "0:00";
        const total = Math.floor(secs);
        const m = Math.floor(total / 60);
        const s = total % 60;
        return m + ":" + (s < 10 ? "0" + s : s);
    }

    function togglePopup() {
        if (islandWin.popupVisible) {
            islandWin.expanded = false;
            islandWin.pinned = false;
        } else {
            islandWin.expanded = true;
        }
    }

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

    SystemClock {
        id: islandClock
        precision: SystemClock.Minutes
    }

    Timer {
        interval: 1000
        running: islandWin.isPlaying && islandWin.popupVisible
        repeat: true
        onTriggered: islandWin._posTick++
    }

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

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: islandWin.togglePopup()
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
                        onClicked: islandWin.togglePopup()
                    }
                }

                // Track title & artist/player subtitle (click expands/collapses media hub)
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
                        cursorShape: Qt.PointingHandCursor
                        onClicked: islandWin.togglePopup()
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

    // Expanded Mini-Hub Card above the Dock Music Island
    PanelWindow {
        id: popupWin

        visible: islandWin.popupVisible
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        // When pinned, only the popup card captures pointer events so desktop apps stay clickable.
        mask: Region {
            item: islandWin.pinned ? popupCard : popupBackdrop
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-dock-music-popup"
        WlrLayershell.keyboardFocus: (islandWin.popupVisible && !islandWin.pinned)
                                     ? WlrKeyboardFocus.OnDemand
                                     : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible && !islandWin.pinned) {
                Qt.callLater(function() { popupFocusRoot.forceActiveFocus(); });
            }
        }

        Item {
            id: popupFocusRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                islandWin.expanded = false;
                islandWin.pinned = false;
            }

            MouseArea {
                id: popupBackdrop
                anchors.fill: parent
                enabled: !islandWin.pinned
                onClicked: islandWin.expanded = false
            }

            StyledRect {
                id: popupCard
                width: 380
                implicitHeight: popupLayout.implicitHeight + Tokens.spaceLg * 2
                variant: "popup"
                anchors.bottom: parent.bottom
                anchors.bottomMargin: islandWin.iconPx + 42
                x: Math.max(Tokens.spaceLg, Math.min(parent.width - width - Tokens.spaceLg, Math.round(musicHitArea.x + musicHitArea.width / 2 - width / 2)))
                opacity: islandWin.popupVisible ? 1.0 : 0.0
                scale: islandWin.popupVisible ? 1.0 : 0.96
                transformOrigin: Item.Bottom

                Behavior on opacity {
                    NumberAnimation { duration: Tokens.animNormal }
                }

                Behavior on scale {
                    NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                }

                HoverHandler {
                    id: popupHover
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: function(mouse) { mouse.accepted = true; }
                }

                ColumnLayout {
                    id: popupLayout
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceMd

                    // Header: Clock / Date + Pin button
                    RowLayout {
                        Layout.fillWidth: true

                        ColumnLayout {
                            spacing: 1
                            Text {
                                text: Qt.formatDateTime(islandClock.date, "HH:mm")
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXl
                                font.weight: Font.Light
                                font.features: ({ "tnum": 1 })
                                color: Tokens.text
                            }
                            Text {
                                text: Qt.formatDateTime(islandClock.date, "dddd, d MMMM yyyy")
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.subtext1
                            }
                        }

                        Item { Layout.fillWidth: true }

                        StyledRect {
                            variant: islandWin.pinned ? "focus" : "internal"
                            hovered: pinBtnMouse.containsMouse
                            implicitHeight: 26
                            implicitWidth: pinBtnLabel.implicitWidth + Tokens.spaceMd

                            Text {
                                id: pinBtnLabel
                                anchors.centerIn: parent
                                text: islandWin.pinned ? "󰐃 Pinned" : "󰐄 Pin"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: islandWin.pinned ? Tokens.accentText : Tokens.subtext1
                            }

                            MouseArea {
                                id: pinBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    islandWin.pinned = !islandWin.pinned;
                                    islandWin.expanded = islandWin.pinned;
                                }
                            }
                        }
                    }

                    // MPRIS Media Card
                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: mediaCardCol.implicitHeight + Tokens.spaceMd * 2
                        variant: "internal"

                        ColumnLayout {
                            id: mediaCardCol
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceMd
                            spacing: Tokens.spaceSm

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Tokens.spaceMd

                                ClippingRectangle {
                                    implicitWidth: 46
                                    implicitHeight: 46
                                    radius: Tokens.radiusMd
                                    color: Tokens.surface1

                                    Image {
                                        id: popArtImg
                                        anchors.fill: parent
                                        fillMode: Image.PreserveAspectCrop
                                        visible: islandWin.artUrl !== ""
                                        source: islandWin.artUrl
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: !popArtImg.visible || popArtImg.status !== Image.Ready
                                        text: "󰎈"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 20
                                        color: Tokens.accentMauve
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: (islandWin.hasPlayer && islandWin.activePlayer.canRaise)
                                                     ? Qt.PointingHandCursor
                                                     : Qt.ArrowCursor
                                        onClicked: {
                                            if (islandWin.hasPlayer && islandWin.activePlayer.canRaise) {
                                                islandWin.activePlayer.raise();
                                            }
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: islandWin.hasPlayer ? islandWin.trackName : "No Active Media"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeMd
                                        font.weight: Font.Bold
                                        color: Tokens.text
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: islandWin.hasPlayer
                                              ? islandWin.artistName
                                              : "Play audio in browser or player to control"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: Tokens.subtext0
                                    }
                                }
                            }

                            ColumnLayout {
                                id: popProgressCol
                                Layout.fillWidth: true
                                visible: islandWin.hasPlayer
                                spacing: Tokens.spaceXs

                                readonly property real curPos: {
                                    void(islandWin._posTick);
                                    return islandWin.hasPlayer ? (islandWin.activePlayer.position || 0) : 0;
                                }
                                readonly property real totalLen: islandWin.hasPlayer ? (islandWin.activePlayer.length || 0) : 0
                                readonly property real progress: totalLen > 0 ? Math.max(0, Math.min(1, curPos / totalLen)) : 0

                                Rectangle {
                                    id: seekTrack
                                    Layout.fillWidth: true
                                    implicitHeight: 5
                                    radius: Tokens.radiusPill
                                    color: Tokens.surface1

                                    Rectangle {
                                        height: parent.height
                                        width: popProgressCol.progress * parent.width
                                        radius: Tokens.radiusPill
                                        color: Tokens.accentMauve
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.topMargin: -4
                                        anchors.bottomMargin: -4
                                        cursorShape: (islandWin.hasPlayer && islandWin.activePlayer.canSeek && popProgressCol.totalLen > 0)
                                                     ? Qt.PointingHandCursor
                                                     : Qt.ArrowCursor
                                        onClicked: function(mouse) {
                                            if (islandWin.hasPlayer && islandWin.activePlayer.canSeek && popProgressCol.totalLen > 0) {
                                                const frac = Math.max(0, Math.min(1, mouse.x / Math.max(1, seekTrack.width)));
                                                islandWin.activePlayer.position = frac * popProgressCol.totalLen;
                                                islandWin._posTick++;
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true

                                    Text {
                                        text: islandWin.formatTime(popProgressCol.curPos)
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
                                            hovered: popPrevMouse.containsMouse
                                            implicitWidth: 28
                                            implicitHeight: 26

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: "prev"
                                                size: 13
                                                color: (islandWin.hasPlayer && islandWin.activePlayer.canGoPrevious) ? Tokens.text : Tokens.overlay0
                                            }

                                            MouseArea {
                                                id: popPrevMouse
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

                                        StyledRect {
                                            variant: "focus"
                                            hovered: popPlayMouse.containsMouse
                                            implicitWidth: 34
                                            implicitHeight: 26

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: islandWin.isPlaying ? "pause" : "play"
                                                size: 14
                                                color: Tokens.accentText
                                            }

                                            MouseArea {
                                                id: popPlayMouse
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

                                        StyledRect {
                                            variant: "pill"
                                            hovered: popNextMouse.containsMouse
                                            implicitWidth: 28
                                            implicitHeight: 26

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: "next"
                                                size: 13
                                                color: (islandWin.hasPlayer && islandWin.activePlayer.canGoNext) ? Tokens.text : Tokens.overlay0
                                            }

                                            MouseArea {
                                                id: popNextMouse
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

                                    Item { Layout.fillWidth: true }

                                    Text {
                                        text: islandWin.formatTime(popProgressCol.totalLen)
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        font.features: ({ "tnum": 1 })
                                        color: Tokens.subtext0
                                    }
                                }
                            }
                        }
                    }

                    // Bottom Ask AI Button
                    StyledRect {
                        Layout.fillWidth: true
                        variant: "pill"
                        hovered: popAiMouse.containsMouse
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
                            id: popAiMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                islandWin.expanded = false;
                                islandWin.pinned = false;
                                islandWin.askAiRequested();
                            }
                        }
                    }
                }
            }
        }
    }
}
