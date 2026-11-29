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
    property int _posTick: 0
    property real _trackedPos: 0
    property real _lastPlayerPos: 0
    property double _lastPollMs: 0

    readonly property bool enabled: islandWin.configStore ? islandWin.configStore.dockEnabled : true
    readonly property bool popupVisible: islandWin.expanded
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
        islandWin.expanded = !islandWin.expanded;
    }

    function syncPosition(resetTrack) {
        const now = Date.now();
        if (!islandWin.hasPlayer) {
            islandWin._trackedPos = 0;
            islandWin._lastPlayerPos = 0;
            islandWin._lastPollMs = now;
            return;
        }
        const pPos = Number(islandWin.activePlayer.position || 0);
        if (resetTrack) {
            islandWin._trackedPos = Math.max(0, pPos);
            islandWin._lastPlayerPos = pPos;
            islandWin._lastPollMs = now;
            return;
        }
        if (Math.abs(pPos - islandWin._lastPlayerPos) > 0.05) {
            islandWin._trackedPos = Math.max(0, pPos);
            islandWin._lastPlayerPos = pPos;
            islandWin._lastPollMs = now;
        } else if (islandWin.isPlaying && islandWin._lastPollMs > 0) {
            const dt = (now - islandWin._lastPollMs) / 1000.0;
            const rate = Number(islandWin.activePlayer.rate || 1.0);
            islandWin._trackedPos = Math.max(0, islandWin._trackedPos + dt * rate);
            islandWin._lastPollMs = now;
        } else {
            islandWin._lastPollMs = now;
        }
        const len = islandWin.trackLength;
        if (len > 0 && islandWin._trackedPos > len) {
            islandWin._trackedPos = len;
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
    readonly property real trackLength: {
        if (!islandWin.hasPlayer) return 0;
        const l = Number(islandWin.activePlayer.length || 0);
        if (l > 0) return l;
        const meta = islandWin.activePlayer.metadata;
        if (meta && meta["mpris:length"] !== undefined) {
            const us = Number(meta["mpris:length"]);
            if (us > 0) return us / 1000000.0;
        }
        return 0;
    }
    readonly property int diskSize: Math.max(32, islandWin.iconPx + 8)
    readonly property int pillHeight: islandWin.iconPx + 24

    onActivePlayerChanged: islandWin.syncPosition(true)
    onTrackNameChanged: islandWin.syncPosition(true)
    onExpandedChanged: {
        if (islandWin.expanded) {
            islandWin.syncPosition(false);
            islandWin._posTick++;
        }
    }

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

    Connections {
        target: islandWin.activePlayer
        ignoreUnknownSignals: true
        function onPositionChanged() {
            islandWin.syncPosition(false);
            islandWin._posTick++;
        }
    }

    Timer {
        interval: 250
        running: islandWin.popupVisible && islandWin.hasPlayer
        repeat: true
        onTriggered: {
            islandWin.syncPosition(false);
            islandWin._posTick++;
        }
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

    // Expanded Player Card above the Dock Music Island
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

        mask: Region {
            item: popupBackdrop
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-dock-music-popup"
        WlrLayershell.keyboardFocus: islandWin.popupVisible
                                     ? WlrKeyboardFocus.OnDemand
                                     : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                Qt.callLater(function() {
                    popupFocusRoot.forceActiveFocus();
                    waveCanvas.requestPaint();
                });
            }
        }

        Item {
            id: popupFocusRoot
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                islandWin.expanded = false;
            }

            MouseArea {
                id: popupBackdrop
                anchors.fill: parent
                onClicked: islandWin.expanded = false
            }

            StyledRect {
                id: popupCard
                width: 360
                implicitHeight: mediaCardCol.implicitHeight + Tokens.spaceLg * 2
                variant: "popup"
                radius: 20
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
                    id: mediaCardCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceMd

                    // Artwork + Track Info
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceMd

                        ClippingRectangle {
                            implicitWidth: 52
                            implicitHeight: 52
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
                                font.pixelSize: 22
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

                    // Wavy Progress Slider + Circle Knob + Transport Row
                    ColumnLayout {
                        id: popProgressCol
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs

                        property bool scrubbing: false
                        property real scrubFrac: 0

                        readonly property real curPos: {
                            void(islandWin._posTick);
                            return islandWin._trackedPos;
                        }
                        readonly property real totalLen: islandWin.trackLength
                        readonly property real actualFrac: {
                            if (!islandWin.hasPlayer) return 0;
                            if (totalLen > 0) return Math.max(0, Math.min(1, curPos / totalLen));
                            return Math.max(0.24, Math.min(0.92, (curPos + 15) / (curPos + 65)));
                        }
                        readonly property real displayFrac: popProgressCol.scrubbing
                                                            ? popProgressCol.scrubFrac
                                                            : popProgressCol.actualFrac

                        onDisplayFracChanged: waveCanvas.requestPaint()

                        Item {
                            id: waveSliderBox
                            Layout.fillWidth: true
                            implicitHeight: 22

                            readonly property real thumbR: (seekMouse.containsMouse || popProgressCol.scrubbing) ? 7 : 6
                            readonly property real thumbX: Math.max(thumbR + 1, Math.min(width - thumbR - 1, popProgressCol.displayFrac * Math.max(1, width)))

                            Canvas {
                                id: waveCanvas
                                anchors.fill: parent
                                property real wavePhase: 0

                                FrameAnimation {
                                    running: islandWin.isPlaying && islandWin.popupVisible && !Tokens.reducedMotion
                                    onTriggered: {
                                        waveCanvas.wavePhase = (waveCanvas.wavePhase + frameTime * 4.4) % (Math.PI * 2);
                                        waveCanvas.requestPaint();
                                    }
                                }

                                onWidthChanged: requestPaint()
                                onHeightChanged: requestPaint()

                                Connections {
                                    target: islandWin
                                    function onIsPlayingChanged() { waveCanvas.requestPaint(); }
                                    function onPopupVisibleChanged() { waveCanvas.requestPaint(); }
                                }

                                onPaint: {
                                    const ctx = getContext("2d");
                                    ctx.clearRect(0, 0, width, height);
                                    if (width <= 8) return;

                                    const cy = height / 2;
                                    const r = waveSliderBox.thumbR;
                                    const tx = waveSliderBox.thumbX;
                                    const playedEnd = Math.max(0, tx - r - 2);
                                    const trackStart = Math.min(width - 2, tx + r + 2);

                                    // Unplayed flat track on right of circle thumb
                                    if (width - trackStart > 2) {
                                        ctx.beginPath();
                                        ctx.moveTo(trackStart, cy);
                                        ctx.lineTo(width - 2, cy);
                                        ctx.strokeStyle = "#48ffffff";
                                        ctx.lineWidth = 2.5;
                                        ctx.lineCap = "round";
                                        ctx.stroke();
                                    }

                                    // Played wavy squiggle track on left of circle thumb
                                    if (playedEnd > 2) {
                                        const amp = islandWin.isPlaying ? 3.2 : 1.8;
                                        const freq = 0.28;
                                        ctx.beginPath();
                                        for (let x = 2; x <= playedEnd; x += 2) {
                                            const fade = Math.min(1.0, (x - 2) / 6.0, (playedEnd - x) / 4.0);
                                            const y = cy + Math.sin(x * freq - waveCanvas.wavePhase) * amp * Math.max(0.2, fade);
                                            if (x === 2) ctx.moveTo(x, y);
                                            else ctx.lineTo(x, y);
                                        }
                                        ctx.strokeStyle = String(Tokens.accentMauve);
                                        ctx.lineWidth = 2.6;
                                        ctx.lineCap = "round";
                                        ctx.lineJoin = "round";
                                        ctx.stroke();
                                    }
                                }
                            }

                            // Slider Circle Thumb
                            Rectangle {
                                id: thumbCircle
                                x: Math.round(waveSliderBox.thumbX - width / 2)
                                anchors.verticalCenter: parent.verticalCenter
                                width: waveSliderBox.thumbR * 2
                                height: waveSliderBox.thumbR * 2
                                radius: width / 2
                                color: Tokens.text
                                border.width: 2
                                border.color: Tokens.accentMauve

                                Behavior on width { NumberAnimation { duration: Tokens.animFast } }
                                Behavior on height { NumberAnimation { duration: Tokens.animFast } }
                            }

                            MouseArea {
                                id: seekMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: (islandWin.hasPlayer && islandWin.activePlayer.canSeek)
                                             ? Qt.PointingHandCursor
                                             : Qt.ArrowCursor

                                function updateScrub(mx) {
                                    popProgressCol.scrubFrac = Math.max(0, Math.min(1, mx / Math.max(1, waveSliderBox.width)));
                                    waveCanvas.requestPaint();
                                }

                                onPressed: function(mouse) {
                                    if (!islandWin.hasPlayer || !islandWin.activePlayer.canSeek) return;
                                    popProgressCol.scrubbing = true;
                                    updateScrub(mouse.x);
                                }
                                onPositionChanged: function(mouse) {
                                    if (popProgressCol.scrubbing) {
                                        updateScrub(mouse.x);
                                    }
                                }
                                onReleased: function(mouse) {
                                    if (!popProgressCol.scrubbing) return;
                                    const oldFrac = popProgressCol.actualFrac;
                                    updateScrub(mouse.x);
                                    const len = popProgressCol.totalLen;
                                    if (islandWin.hasPlayer) {
                                        if (len > 0) {
                                            const target = popProgressCol.scrubFrac * len;
                                            const delta = target - popProgressCol.curPos;
                                            islandWin._trackedPos = target;
                                            islandWin._lastPollMs = Date.now();
                                            if (islandWin.activePlayer.positionSupported) {
                                                islandWin.activePlayer.position = target;
                                            } else {
                                                islandWin.activePlayer.seek(delta);
                                            }
                                        } else {
                                            const delta = (popProgressCol.scrubFrac - oldFrac) * 60.0;
                                            islandWin._trackedPos = Math.max(0, popProgressCol.curPos + delta);
                                            islandWin._lastPollMs = Date.now();
                                            islandWin.activePlayer.seek(delta);
                                        }
                                        islandWin._posTick++;
                                    }
                                    popProgressCol.scrubbing = false;
                                    waveCanvas.requestPaint();
                                }
                                onCanceled: {
                                    popProgressCol.scrubbing = false;
                                    waveCanvas.requestPaint();
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true

                            Text {
                                text: popProgressCol.scrubbing && popProgressCol.totalLen > 0
                                      ? islandWin.formatTime(popProgressCol.scrubFrac * popProgressCol.totalLen)
                                      : islandWin.formatTime(popProgressCol.curPos)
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
                                text: popProgressCol.totalLen > 0 ? islandWin.formatTime(popProgressCol.totalLen) : "--:--"
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.features: ({ "tnum": 1 })
                                color: Tokens.subtext0
                            }
                        }
                    }
                }
            }
        }
    }
}
