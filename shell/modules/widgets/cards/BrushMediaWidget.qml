pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Mpris
import "../../../themes"
import "../../../components"

StyledRect {
    id: card

    variant: "popup"
    radius: 22
    implicitWidth: 316
    implicitHeight: mainCol.implicitHeight + 24

    property bool desktopCovered: false
    property real _lastPaintedFrac: -1

    property int _posTick: 0
    property real _trackedPos: 0
    property real _polledLen: 0
    property double _lastPollMs: 0
    property string _cachedTrackKey: ""
    property real _cachedTrackLen: 0
    property real _scrubFraction: 0
    property bool _scrubbing: false

    readonly property var activePlayer: {
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool hasPlayer: card.activePlayer !== null
    readonly property bool isPlaying: card.hasPlayer && card.activePlayer.isPlaying

    readonly property string trackName: {
        if (!card.hasPlayer) return "Quiet Desk";
        const t = card.activePlayer.trackTitle || "";
        return t !== "" ? t : (card.activePlayer.identity || "Playing Media");
    }

    readonly property string artistName: {
        if (!card.hasPlayer) return "Nothing playing right now";
        const a = card.activePlayer.trackArtist || "";
        return a !== "" ? a : (card.activePlayer.identity || "Media");
    }

    readonly property string artUrl: card.hasPlayer ? (card.activePlayer.trackArtUrl || "") : ""

    readonly property real trackLength: {
        if (!card.hasPlayer) return 0;
        if (card._polledLen >= 1.0) return card._polledLen;
        const l = Number(card.activePlayer.length || 0);
        if (l >= 1.0) return l;
        const meta = card.activePlayer.metadata;
        if (meta && meta["mpris:length"] !== undefined) {
            const us = Number(meta["mpris:length"]);
            if (us >= 1000000.0) return us / 1000000.0;
        }
        return card._cachedTrackLen >= 1.0 ? card._cachedTrackLen : 0;
    }

    readonly property real progressFraction: {
        void card._posTick;
        if (!card.hasPlayer) return 0;
        if (card._scrubbing) return card._scrubFraction;
        const len = card.trackLength;
        const pos = Math.max(0, card._trackedPos);
        if (len >= 1.0) {
            return Math.max(0, Math.min(1, pos / len));
        }
        // Streams or browser players omitting mpris:length still advance smoothly
        return Math.max(0.03, Math.min(0.92, pos / (pos + 120.0)));
    }

    function formatTime(secs) {
        if (!secs || secs < 0 || !isFinite(secs)) return "0:00";
        const total = Math.floor(secs);
        const h = Math.floor(total / 3600);
        const m = Math.floor((total % 3600) / 60);
        const s = total % 60;
        if (h > 0) {
            return h + ":" + (m < 10 ? "0" + m : m) + ":" + (s < 10 ? "0" + s : s);
        }
        return m + ":" + (s < 10 ? "0" + s : s);
    }

    function mprisPlayerArg() {
        if (!card.activePlayer) return "";
        const db = String(card.activePlayer.dbusName || "");
        if (db.startsWith("org.mpris.MediaPlayer2.")) {
            return db.slice("org.mpris.MediaPlayer2.".length);
        }
        return "";
    }

    function triggerDbusPoll() {
        if (!card.hasPlayer || mprisPollProc.running) return;
        const pName = card.mprisPlayerArg();
        mprisPollProc.command = pName !== ""
            ? ["playerctl", "-p", pName, "metadata", "--format", "{{position}}|{{mpris:length}}|{{xesam:title}}"]
            : ["playerctl", "metadata", "--format", "{{position}}|{{mpris:length}}|{{xesam:title}}"];
        mprisPollProc.running = true;
    }

    function applyDbusSample(posSec, lenSec, trackKey) {
        const now = Date.now();
        if (trackKey !== "" && trackKey !== card._cachedTrackKey) {
            card._cachedTrackKey = trackKey;
            card._cachedTrackLen = lenSec > 0 ? lenSec : 0;
            card._polledLen = lenSec > 0 ? lenSec : 0;
            card._trackedPos = Math.max(0, posSec);
            card._lastPollMs = now;
            card._posTick++;
            brushBarCanvas.requestPaint();
            return;
        }
        if (lenSec > 0) {
            card._cachedTrackLen = lenSec;
            card._polledLen = lenSec;
        } else if (card._cachedTrackLen > 0) {
            card._polledLen = card._cachedTrackLen;
        }
        if (posSec >= 0) {
            card._trackedPos = card._polledLen > 0
                ? Math.min(card._polledLen, posSec)
                : posSec;
            card._lastPollMs = now;
        }
        card._posTick++;
        brushBarCanvas.requestPaint();
    }

    function syncPosition(resetTrack) {
        const now = Date.now();
        if (!card.hasPlayer) {
            card._trackedPos = 0;
            card._polledLen = 0;
            card._cachedTrackKey = "";
            card._cachedTrackLen = 0;
            card._lastPollMs = now;
            card._posTick++;
            brushBarCanvas.requestPaint();
            return;
        }
        if (resetTrack) {
            card._cachedTrackKey = card.trackName;
            card._cachedTrackLen = 0;
            card._polledLen = 0;
            card._trackedPos = Math.max(0, Number(card.activePlayer.position || 0));
            card._lastPollMs = now;
            card._posTick++;
            card.triggerDbusPoll();
            brushBarCanvas.requestPaint();
            return;
        }
        const dt = card._lastPollMs > 0 ? (now - card._lastPollMs) / 1000.0 : 0;
        const rate = Number(card.activePlayer.rate || 1.0);
        // Advance wall-clock timer smoothly even for length <= 0 streams so elapsed never stalls at 0:00
        if (card.isPlaying && dt > 0 && dt < 2.5) {
            const nextPos = card._trackedPos + dt * rate;
            const len = card.trackLength;
            card._trackedPos = len > 0 ? Math.min(len, nextPos) : nextPos;
            card._lastPollMs = now;
        } else {
            card._lastPollMs = now;
        }
        card._posTick++;
        const frac = card.progressFraction;
        if (Math.abs(frac - card._lastPaintedFrac) > 0.004) {
            card._lastPaintedFrac = frac;
            brushBarCanvas.requestPaint();
        }
    }

    onDesktopCoveredChanged: {
        if (!card.desktopCovered && card.visible && card.hasPlayer) {
            card._lastPollMs = Date.now();
            card.triggerDbusPoll();
        }
    }

    onActivePlayerChanged: card.syncPosition(true)
    onTrackNameChanged: card.syncPosition(true)
    onIsPlayingChanged: {
        card._lastPollMs = Date.now();
        card.triggerDbusPoll();
    }

    Component.onCompleted: card.syncPosition(true)

    Process {
        id: mprisPollProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                if (raw === "") return;
                const firstSep = raw.indexOf("|");
                if (firstSep < 0) return;
                const secondSep = raw.indexOf("|", firstSep + 1);
                const posStr = raw.slice(0, firstSep).trim();
                const lenStr = secondSep >= 0 ? raw.slice(firstSep + 1, secondSep).trim() : raw.slice(firstSep + 1).trim();
                const titleStr = secondSep >= 0 ? raw.slice(secondSep + 1).trim() : card.trackName;
                const posUs = Number(posStr);
                const lenUs = Number(lenStr);
                const posSec = (!isNaN(posUs) && posUs >= 0) ? (posUs / 1000000.0) : -1;
                const lenSec = (!isNaN(lenUs) && lenUs >= 1000000.0) ? (lenUs / 1000000.0) : 0;
                card.applyDbusSample(posSec, lenSec, titleStr);
            }
        }
    }

    Connections {
        target: card.activePlayer
        ignoreUnknownSignals: true

        function onPositionChanged() {
            card.triggerDbusPoll();
        }
        function onMetadataChanged() {
            card.triggerDbusPoll();
        }
    }

    Timer {
        interval: 1000
        running: card.visible && card.isPlaying && !card.desktopCovered
        repeat: true
        onTriggered: card.syncPosition(false)
    }

    Timer {
        interval: 3000
        running: card.visible && card.hasPlayer && !card.desktopCovered
        repeat: true
        onTriggered: card.triggerDbusPoll()
    }

    ColumnLayout {
        id: mainCol
        anchors.fill: parent
        anchors.margins: 12
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            Item {
                id: artStage
                implicitWidth: 68
                implicitHeight: 68
                z: 2

                // Soft album glow when actively playing
                Rectangle {
                    anchors.centerIn: parent
                    width: 74
                    height: 74
                    radius: 17
                    color: Tokens.accentMauve
                    opacity: card.isPlaying ? 0.18 : 0.0

                    Behavior on opacity {
                        NumberAnimation { duration: Tokens.animNormal }
                    }
                }

                // Floating dry-brush music note particle emitter behind top/right edge of artwork
                Item {
                    id: noteEmitter
                    anchors.fill: parent
                    visible: card.isPlaying && !Tokens.reducedMotion && !card.desktopCovered
                    z: 1

                    Repeater {
                        model: 6

                        delegate: Item {
                            id: noteParticle
                            required property int index

                            readonly property var iconCycle: [
                                "brush/brush-note-single",
                                "brush/brush-note-double",
                                "brush/brush-note-beamed",
                                "brush/brush-spark",
                                "brush/brush-note-single",
                                "brush/brush-note-beamed"
                            ]
                            readonly property int spawnX: 34 + (noteParticle.index % 3) * 14
                            readonly property int spawnY: 16 - (noteParticle.index % 2) * 12
                            readonly property real targetRot: (noteParticle.index % 2 === 0 ? -15 : 18)
                            readonly property int riseDuration: 2400 + (noteParticle.index % 3) * 350

                            property real t: 0.0

                            x: noteParticle.spawnX + Math.sin(noteParticle.t * Math.PI * 2.0 + noteParticle.index) * 9.0 + noteParticle.t * 10.0
                            y: noteParticle.spawnY - noteParticle.t * 42.0
                            width: 14
                            height: 14
                            scale: 0.65 + noteParticle.t * 0.40
                            rotation: (noteParticle.targetRot * 0.25) + noteParticle.t * (noteParticle.targetRot * 0.75)
                            opacity: {
                                if (!card.isPlaying || Tokens.reducedMotion) return 0.0;
                                if (noteParticle.t < 0.14) return (noteParticle.t / 0.14) * 0.85;
                                return Math.max(0.0, (1.0 - (noteParticle.t - 0.14) / 0.86) * 0.85);
                            }

                            MonoIcon {
                                anchors.fill: parent
                                name: noteParticle.iconCycle[noteParticle.index]
                                color: (noteParticle.index % 2 === 0) ? Tokens.accentMauve : Tokens.accentBlue
                                size: 14
                            }

                            SequentialAnimation {
                                running: card.visible && card.isPlaying && !Tokens.reducedMotion && !card.desktopCovered
                                loops: Animation.Infinite

                                PauseAnimation {
                                    duration: noteParticle.index * 450
                                }
                                ScriptAction {
                                    script: noteParticle.t = 0.0
                                }
                                NumberAnimation {
                                    target: noteParticle
                                    property: "t"
                                    from: 0.0
                                    to: 1.0
                                    duration: noteParticle.riseDuration
                                    easing.type: Easing.OutSine
                                }
                                PauseAnimation {
                                    duration: 220
                                }
                            }
                        }
                    }
                }

                ClippingRectangle {
                    id: artClip
                    anchors.fill: parent
                    radius: 14
                    color: Tokens.glassRecessed
                    border.width: 1
                    border.color: Tokens.rimHighlight
                    z: 2

                    Image {
                        anchors.fill: parent
                        source: card.artUrl
                        fillMode: Image.PreserveAspectCrop
                        visible: card.artUrl !== ""
                        asynchronous: true
                    }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "brush/brush-note-double"
                        size: 26
                        color: Tokens.subtext0
                        visible: card.artUrl === ""
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: card.trackName
                    color: Tokens.text
                    font.family: Tokens.fontBrushScript
                    font.pixelSize: 22
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: card.artistName
                    color: card.isPlaying ? Tokens.accentMauve : Tokens.subtext1
                    font.family: Tokens.fontBrushScript
                    font.pixelSize: 15
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                // Controls row paired neatly beside the art
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: prevMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                        opacity: (card.hasPlayer && card.activePlayer.canGoPrevious) ? 1.0 : 0.45

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "brush/brush-prev"
                            size: 15
                            color: Tokens.text
                        }

                        MouseArea {
                            id: prevMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (card.hasPlayer && card.activePlayer.canGoPrevious) {
                                    card.activePlayer.previous();
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 28
                        radius: 14
                        color: playMouse.containsMouse ? Tokens.accentMauve : Tokens.accentBlue
                        opacity: card.hasPlayer ? 1.0 : 0.45

                        MonoIcon {
                            anchors.centerIn: parent
                            name: card.isPlaying ? "brush/brush-pause" : "brush/brush-play"
                            size: 16
                            color: Tokens.base
                        }

                        MouseArea {
                            id: playMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (card.hasPlayer && card.activePlayer.canTogglePlaying) {
                                    card.activePlayer.togglePlaying();
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: nextMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                        opacity: (card.hasPlayer && card.activePlayer.canGoNext) ? 1.0 : 0.45

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "brush/brush-next"
                            size: 15
                            color: Tokens.text
                        }

                        MouseArea {
                            id: nextMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (card.hasPlayer && card.activePlayer.canGoNext) {
                                    card.activePlayer.next();
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }
            }
        }

        // Hand-drawn brush-stroke progress bar + timestamps
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: {
                    void card._posTick;
                    return card.hasPlayer ? card.formatTime(card._trackedPos) : "0:00";
                }
                color: Tokens.subtext0
                font.family: Tokens.fontSans
                font.pixelSize: 10
                font.weight: Font.Medium
            }

            Item {
                id: scrubberWrap
                Layout.fillWidth: true
                implicitHeight: 18

                Canvas {
                    id: brushBarCanvas
                    anchors.fill: parent

                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        const cy = height / 2.0;
                        const pad = 7;
                        const usable = Math.max(10, width - pad * 2);
                        const frac = card.progressFraction;
                        const activeX = pad + usable * frac;

                        // Subtle organic ink base track
                        ctx.strokeStyle = Qt.rgba(Tokens.overlay0.r, Tokens.overlay0.g, Tokens.overlay0.b, 0.42);
                        ctx.lineWidth = 2.6;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        for (let x = pad; x <= width - pad; x += 6) {
                            const w = Math.sin(x * 0.08) * 1.1;
                            if (x === pad) ctx.moveTo(x, cy + w);
                            else ctx.lineTo(x, cy + w);
                        }
                        ctx.lineTo(width - pad, cy);
                        ctx.stroke();

                        // Active tapered brush stroke fill
                        if (activeX > pad + 1) {
                            ctx.strokeStyle = Tokens.accentMauve;
                            ctx.lineWidth = 3.2;
                            ctx.lineCap = "round";
                            ctx.beginPath();
                            for (let x = pad; x <= activeX; x += 4) {
                                const w = Math.sin(x * 0.08) * 1.2;
                                if (x === pad) ctx.moveTo(x, cy + w);
                                else ctx.lineTo(x, cy + w);
                            }
                            ctx.lineTo(activeX, cy + Math.sin(activeX * 0.08) * 1.2);
                            ctx.stroke();
                        }
                    }
                }

                MonoIcon {
                    id: brushThumb
                    name: "brush/brush-scrubber-thumb"
                    size: seekMouse.containsMouse || card._scrubbing ? 14 : 11
                    color: Tokens.text
                    x: Math.max(0, Math.min(scrubberWrap.width - width, 7 + (scrubberWrap.width - 14) * card.progressFraction - width / 2))
                    y: (scrubberWrap.height - height) / 2
                    visible: card.hasPlayer

                    Behavior on size {
                        NumberAnimation { duration: Tokens.animFast }
                    }
                }

                MouseArea {
                    id: seekMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: card.hasPlayer ? Qt.PointingHandCursor : Qt.ArrowCursor

                    function updateSeek(mx, commit) {
                        if (!card.hasPlayer) return;
                        const frac = Math.max(0, Math.min(1, (mx - 7) / Math.max(1, scrubberWrap.width - 14)));
                        card._scrubFraction = frac;
                        brushBarCanvas.requestPaint();
                        if (commit && card.activePlayer.canSeek) {
                            const len = card.trackLength;
                            if (len >= 1.0 && card.activePlayer.positionSupported) {
                                card.activePlayer.position = frac * len;
                                card._trackedPos = frac * len;
                            } else if (len >= 1.0) {
                                card.activePlayer.seek(frac * len - card._trackedPos);
                                card._trackedPos = frac * len;
                            } else {
                                card.activePlayer.seek((frac - 0.5) * 30.0);
                            }
                            card._posTick++;
                            card.triggerDbusPoll();
                        }
                    }

                    onPressed: function(mouse) {
                        card._scrubbing = true;
                        updateSeek(mouse.x, false);
                    }
                    onPositionChanged: function(mouse) {
                        if (card._scrubbing) updateSeek(mouse.x, false);
                    }
                    onReleased: function(mouse) {
                        updateSeek(mouse.x, true);
                        card._scrubbing = false;
                    }
                    onCanceled: card._scrubbing = false
                }
            }

            Text {
                text: (card.hasPlayer && card.trackLength >= 1.0) ? card.formatTime(card.trackLength) : "--:--"
                color: Tokens.subtext0
                font.family: Tokens.fontSans
                font.pixelSize: 10
                font.weight: Font.Medium
            }
        }
    }
}
