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

    property var mediaService: null
    property bool desktopCovered: false

    property real _vizRms: 0.0
    property real _vizBeat: 0.0
    property real _vizPhase: 0.0
    property var _vizBands: [0, 0, 0, 0, 0, 0, 0, 0]
    readonly property string _beatProbeScript: Qt.resolvedUrl("audio_beat_probe.py").toString().replace(/^file:\/\//, "")

    readonly property var activePlayer: {
        if (card.mediaService) return card.mediaService.activePlayer;
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool hasPlayer: card.mediaService ? card.mediaService.hasPlayer : (card.activePlayer !== null)
    readonly property bool isPlaying: card.mediaService ? card.mediaService.isPlaying : (card.hasPlayer && card.activePlayer.isPlaying)

    readonly property string trackName: {
        if (card.mediaService) return card.mediaService.trackName;
        if (!card.hasPlayer) return "Quiet Desk";
        const t = card.activePlayer.trackTitle || "";
        return t !== "" ? t : (card.activePlayer.identity || "Playing Media");
    }

    readonly property string artistName: {
        if (card.mediaService) return card.mediaService.artistName;
        if (!card.hasPlayer) return "Nothing playing right now";
        const a = card.activePlayer.trackArtist || "";
        return a !== "" ? a : (card.activePlayer.identity || "Media");
    }

    readonly property string artUrl: card.mediaService ? card.mediaService.artUrl : (card.hasPlayer ? (card.activePlayer.trackArtUrl || "") : "")

    function resetVisualizer() {
        card._vizRms = 0.0;
        card._vizBeat = 0.0;
        card._vizBands = [0, 0, 0, 0, 0, 0, 0, 0];
        vizCanvas.requestPaint();
    }

    function applyBeatSample(line) {
        const s = String(line || "").trim();
        if (s === "") return;
        const parts = s.split(",");
        if (parts.length < 10) return;
        const rms = Number(parts[0]);
        const beat = Number(parts[1]);
        if (!isFinite(rms) || !isFinite(beat)) return;
        const bands = [];
        for (let i = 0; i < 8; i++) {
            const v = Number(parts[2 + i]);
            bands.push(isFinite(v) ? Math.max(0, Math.min(1, v)) : 0);
        }
        card._vizRms = Math.max(0, Math.min(1, rms));
        card._vizBeat = Math.max(0, Math.min(1, beat));
        card._vizBands = bands;
        card._vizPhase = (card._vizPhase + 0.14 + card._vizRms * 0.24 + card._vizBeat * 0.34) % (Math.PI * 200);
        vizCanvas.requestPaint();
    }

    onIsPlayingChanged: {
        if (!card.isPlaying) card.resetVisualizer();
    }
    onDesktopCoveredChanged: {
        if (card.desktopCovered) {
            card.resetVisualizer();
        } else if (card.visible) {
            vizCanvas.requestPaint();
        }
    }
    onVisibleChanged: {
        if (!card.visible) card.resetVisualizer();
        else vizCanvas.requestPaint();
    }
    Component.onCompleted: vizCanvas.requestPaint()

    Process {
        id: beatProbeProc
        command: ["python3", card._beatProbeScript]
        running: card.visible && card.isPlaying && !card.desktopCovered && !Tokens.reducedMotion

        stdout: SplitParser {
            onRead: function(data) {
                card.applyBeatSample(data);
            }
        }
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
                        id: artImage
                        anchors.fill: parent
                        source: card.artUrl
                        fillMode: Image.PreserveAspectCrop
                        visible: card.artUrl !== "" && status === Image.Ready
                        asynchronous: true
                        cache: false
                        onStatusChanged: {
                            if (status === Image.Error && card.artUrl !== "" && card.mediaService) {
                                card.mediaService.notifyArtLoadError(card.artUrl);
                            }
                        }
                    }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "brush/brush-note-double"
                        size: 26
                        color: Tokens.subtext0
                        visible: !artImage.visible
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
                        opacity: (card.activePlayer && card.activePlayer.canGoPrevious) ? 1.0 : 0.45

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
                                if (card.activePlayer && card.activePlayer.canGoPrevious) {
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
                                if (card.activePlayer && card.activePlayer.canTogglePlaying) {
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
                        opacity: (card.activePlayer && card.activePlayer.canGoNext) ? 1.0 : 0.45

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
                                if (card.activePlayer && card.activePlayer.canGoNext) {
                                    card.activePlayer.next();
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }
            }
        }

        // Live audio-reactive wavy brush visualizer synced to playback audio & beats
        Item {
            id: vizWrap
            Layout.fillWidth: true
            implicitHeight: 26

            Canvas {
                id: vizCanvas
                anchors.fill: parent

                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const cy = height / 2.0;
                    const pad = 6;
                    const usable = Math.max(12, width - pad * 2);
                    const bands = card._vizBands || [0, 0, 0, 0, 0, 0, 0, 0];
                    const rms = card.isPlaying ? card._vizRms : 0.0;
                    const beat = card.isPlaying ? card._vizBeat : 0.0;
                    const phase = card._vizPhase;
                    const activeAudio = card.isPlaying && rms > 0.008;

                    function sampleBand(t) {
                        const pos = Math.max(0, Math.min(7, t * 7.0));
                        const i0 = Math.floor(pos);
                        const i1 = Math.min(7, i0 + 1);
                        const f = pos - i0;
                        return (bands[i0] || 0) * (1.0 - f) + (bands[i1] || 0) * f;
                    }

                    // Subtle ink baseline when idle/silent
                    if (!activeAudio) {
                        ctx.strokeStyle = Qt.rgba(Tokens.overlay0.r, Tokens.overlay0.g, Tokens.overlay0.b, card.hasPlayer ? 0.44 : 0.28);
                        ctx.lineWidth = 2.4;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        for (let x = pad; x <= width - pad; x += 6) {
                            const w = Math.sin(x * 0.065) * 1.1;
                            if (x === pad) ctx.moveTo(x, cy + w);
                            else ctx.lineTo(x, cy + w);
                        }
                        ctx.lineTo(width - pad, cy);
                        ctx.stroke();
                        return;
                    }

                    const steps = Math.max(36, Math.floor(usable / 3));
                    const maxAmp = (height * 0.42);

                    // Secondary harmonic echo wave (mids/treble)
                    ctx.strokeStyle = Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.34 + beat * 0.28);
                    ctx.lineWidth = 1.9 + beat * 0.8;
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    ctx.beginPath();
                    for (let s = 0; s <= steps; s++) {
                        const t = s / steps;
                        const x = pad + usable * t;
                        const env = Math.pow(Math.sin(t * Math.PI), 0.85);
                        const bSym = sampleBand(Math.abs(t - 0.5) * 2.0);
                        const hi = (bands[4] + bands[5] + bands[6]) / 3.0;
                        const yOff = (Math.sin(t * 15.0 - phase * 1.35) * (0.28 + bSym * 0.72)
                                      + Math.cos(t * 25.0 + phase * 0.9) * (hi * 0.42))
                                     * maxAmp * 0.72 * env * (0.25 + rms * 0.75 + beat * 0.25);
                        const y = cy + yOff;
                        if (s === 0) ctx.moveTo(x, y);
                        else ctx.lineTo(x, y);
                    }
                    ctx.stroke();

                    // Primary beat-reactive brush wave
                    ctx.strokeStyle = Tokens.accentMauve;
                    ctx.lineWidth = 2.5 + rms * 1.2 + beat * 1.1;
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    ctx.beginPath();
                    for (let s = 0; s <= steps; s++) {
                        const t = s / steps;
                        const x = pad + usable * t;
                        const env = Math.pow(Math.sin(t * Math.PI), 0.78);
                        const band = sampleBand(t);
                        const bass = (bands[0] * 0.6 + bands[1] * 0.4);
                        const carrier = Math.sin(t * 11.0 + phase) * (0.35 + band * 0.65)
                                        + Math.sin(t * 21.0 - phase * 1.6) * (band * 0.38);
                        const pulse = 0.28 + rms * 0.58 + bass * 0.28 + beat * 0.36;
                        const y = cy + carrier * maxAmp * env * Math.min(1.15, pulse);
                        if (s === 0) ctx.moveTo(x, y);
                        else ctx.lineTo(x, y);
                    }
                    ctx.stroke();
                }
            }
        }
    }
}
