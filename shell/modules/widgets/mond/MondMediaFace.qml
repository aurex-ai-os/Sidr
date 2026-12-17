pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import "../../../themes"

Item {
    id: face

    property string titleText: "NOTHING PLAYING"
    property string artistText: "NO ACTIVE PLAYER"
    property real positionSec: 0
    property real lengthSec: 0
    property bool isPlaying: false
    property bool hasPlayer: false
    property bool canGoPrevious: true
    property bool canGoNext: true
    property bool canTogglePlaying: true
    property bool canSeek: true
    property bool showTimes: true
    property bool showControls: true
    property real scaleFactor: 1.0
    property color textColor: "#ffffff"
    property color accentColor: "#e87d1e"
    property bool shadowEnabled: true

    signal seekRequested(real fraction)
    signal previousClicked()
    signal playPauseClicked()
    signal nextClicked()

    readonly property real _s: Math.max(0.5, face.scaleFactor)
    readonly property bool _useShadow: face.shadowEnabled && !Tokens.reducedMotion

    property bool _scrubbing: false
    property real _scrubFraction: 0

    readonly property real progressFraction: {
        if (face._scrubbing) return face._scrubFraction;
        if (!face.hasPlayer || face.lengthSec <= 0.5) return 0.0;
        return Math.max(0.0, Math.min(1.0, face.positionSec / face.lengthSec));
    }

    readonly property string elapsedLabel: {
        if (!face.hasPlayer) return "00:00";
        const pos = face._scrubbing && face.lengthSec > 0
                    ? face._scrubFraction * face.lengthSec
                    : face.positionSec;
        return face.formatClock(pos);
    }

    readonly property string remainingLabel: {
        if (!face.hasPlayer || face.lengthSec <= 0.5) return "-00:00";
        const pos = face._scrubbing
                    ? face._scrubFraction * face.lengthSec
                    : face.positionSec;
        const rem = Math.max(0, face.lengthSec - pos);
        return "-" + face.formatClock(rem);
    }

    function formatClock(sec) {
        const total = Math.max(0, Math.floor(Number(sec) || 0));
        const hrs = Math.floor(total / 3600);
        const mins = Math.floor((total % 3600) / 60);
        const rem = total % 60;
        if (hrs > 0) {
            return hrs + ":" + String(mins).padStart(2, "0") + ":" + String(rem).padStart(2, "0");
        }
        return String(mins).padStart(2, "0") + ":" + String(rem).padStart(2, "0");
    }

    implicitWidth: Math.round(320 * face._s)
    implicitHeight: Math.ceil(mainCol.implicitHeight + 8 * face._s)

    onIsPlayingChanged: playCanvas.requestPaint()
    onHasPlayerChanged: playCanvas.requestPaint()
    onAccentColorChanged: {
        prevCanvas.requestPaint();
        playCanvas.requestPaint();
        nextCanvas.requestPaint();
    }

    ColumnLayout {
        id: mainCol
        anchors.fill: parent
        anchors.margins: Math.round(4 * face._s)
        spacing: Math.round(10 * face._s)

        // Row 1: Elapsed time --- Seekable progress track with glowing knob --- Remaining time
        RowLayout {
            Layout.fillWidth: true
            spacing: Math.round(10 * face._s)

            Item {
                visible: face.showTimes
                implicitWidth: elapsedTxt.implicitWidth
                implicitHeight: elapsedTxt.implicitHeight

                Text {
                    id: elapsedTxt
                    visible: !face._useShadow
                    text: face.elapsedLabel
                    color: face.textColor
                    opacity: 0.90
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(10.5 * face._s)
                    font.weight: Font.Medium
                    font.features: ({ "tnum": 1 })
                }

                MultiEffect {
                    anchors.fill: elapsedTxt
                    source: elapsedTxt
                    visible: face._useShadow
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#b8000000"
                    shadowBlur: 0.35
                    shadowOpacity: 0.65
                    shadowVerticalOffset: 1
                }
            }

            Item {
                id: seekBarArea
                Layout.fillWidth: true
                implicitHeight: Math.round(18 * face._s)

                // Track + glowing knob visual
                Item {
                    id: trackVisual
                    anchors.fill: parent
                    visible: !face._useShadow

                    Rectangle {
                        id: baseTrack
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: Math.max(2, Math.round(2 * face._s))
                        radius: height / 2
                        color: Qt.rgba(face.textColor.r, face.textColor.g, face.textColor.b, 0.28)
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        width: Math.max(0, Math.round(baseTrack.width * face.progressFraction))
                        height: baseTrack.height
                        radius: height / 2
                        color: face.textColor
                        opacity: 0.92
                    }

                    // Soft outer glow halo around knob
                    Rectangle {
                        id: knobGlow
                        width: Math.round(13 * face._s)
                        height: width
                        radius: width / 2
                        anchors.verticalCenter: parent.verticalCenter
                        x: Math.max(0, Math.min(parent.width - width, face.progressFraction * parent.width - width * 0.5))
                        color: Qt.rgba(face.textColor.r, face.textColor.g, face.textColor.b, seekMouse.containsMouse || face._scrubbing ? 0.42 : 0.25)
                        visible: face.hasPlayer
                    }

                    // Core knob dot
                    Rectangle {
                        width: Math.round((seekMouse.containsMouse || face._scrubbing ? 8 : 6.5) * face._s)
                        height: width
                        radius: width / 2
                        anchors.centerIn: knobGlow
                        color: face.textColor
                        visible: face.hasPlayer
                    }
                }

                MultiEffect {
                    anchors.fill: trackVisual
                    source: trackVisual
                    visible: face._useShadow
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#b8000000"
                    shadowBlur: 0.35
                    shadowOpacity: 0.65
                    shadowVerticalOffset: 1
                }

                MouseArea {
                    id: seekMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    enabled: face.hasPlayer && face.canSeek && face.lengthSec > 0.5
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

                    function fracForX(mx) {
                        return Math.max(0.0, Math.min(1.0, mx / Math.max(1, width)));
                    }

                    onPressed: function(mouse) {
                        face._scrubbing = true;
                        face._scrubFraction = fracForX(mouse.x);
                    }
                    onPositionChanged: function(mouse) {
                        if (face._scrubbing) {
                            face._scrubFraction = fracForX(mouse.x);
                        }
                    }
                    onReleased: function(mouse) {
                        const f = fracForX(mouse.x);
                        face._scrubFraction = f;
                        face._scrubbing = false;
                        face.seekRequested(f);
                    }
                    onCanceled: face._scrubbing = false
                }
            }

            Item {
                visible: face.showTimes
                implicitWidth: remTxt.implicitWidth
                implicitHeight: remTxt.implicitHeight

                Text {
                    id: remTxt
                    visible: !face._useShadow
                    text: face.remainingLabel
                    color: face.textColor
                    opacity: 0.90
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(10.5 * face._s)
                    font.weight: Font.Medium
                    font.features: ({ "tnum": 1 })
                }

                MultiEffect {
                    anchors.fill: remTxt
                    source: remTxt
                    visible: face._useShadow
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#b8000000"
                    shadowBlur: 0.35
                    shadowOpacity: 0.65
                    shadowVerticalOffset: 1
                }
            }
        }

        // Row 2: Centered Uppercase Artist & Track Title
        Item {
            Layout.fillWidth: true
            implicitHeight: metaCol.implicitHeight

            ColumnLayout {
                id: metaCol
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: Math.round(3 * face._s)
                visible: !face._useShadow

                Text {
                    Layout.fillWidth: true
                    text: String(face.artistText || "").toUpperCase()
                    color: face.textColor
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(13.5 * face._s)
                    font.weight: Font.DemiBold
                    font.letterSpacing: Math.round(1.6 * face._s)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: String(face.titleText || "").toUpperCase()
                    color: face.textColor
                    opacity: 0.85
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(11 * face._s)
                    font.weight: Font.Normal
                    font.letterSpacing: Math.round(1.1 * face._s)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            MultiEffect {
                anchors.fill: metaCol
                source: metaCol
                visible: face._useShadow
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: "#c0000000"
                shadowBlur: 0.40
                shadowOpacity: 0.65
                shadowVerticalOffset: 2
            }
        }

        // Row 3: Crisp outline transport controls (<<, || / Play, >>) in accentColor
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            visible: face.showControls
            spacing: Math.round(22 * face._s)

            // Previous <<
            Item {
                implicitWidth: Math.round(28 * face._s)
                implicitHeight: Math.round(22 * face._s)
                opacity: (face.hasPlayer && face.canGoPrevious) ? (prevMouse.containsMouse ? 1.0 : 0.90) : 0.35
                scale: prevMouse.pressed ? 0.90 : (prevMouse.containsMouse ? 1.08 : 1.0)

                Canvas {
                    id: prevCanvas
                    anchors.fill: parent
                    visible: !face._useShadow
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        ctx.strokeStyle = face.accentColor;
                        ctx.lineWidth = Math.max(1.4, 1.8 * face._s);
                        ctx.lineJoin = "round";
                        ctx.lineCap = "round";
                        const cy = height * 0.5;
                        const th = height * 0.58;
                        const tw = width * 0.34;
                        // Two left-pointing outline triangles
                        for (let i = 0; i < 2; i++) {
                            const tipX = width * (i === 0 ? 0.16 : 0.50);
                            ctx.beginPath();
                            ctx.moveTo(tipX, cy);
                            ctx.lineTo(tipX + tw, cy - th * 0.5);
                            ctx.lineTo(tipX + tw, cy + th * 0.5);
                            ctx.closePath();
                            ctx.stroke();
                        }
                    }
                }

                MultiEffect {
                    anchors.fill: prevCanvas
                    source: prevCanvas
                    visible: face._useShadow
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#b0000000"
                    shadowBlur: 0.35
                    shadowOpacity: 0.60
                    shadowVerticalOffset: 1
                }

                MouseArea {
                    id: prevMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    enabled: face.hasPlayer && face.canGoPrevious
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: face.previousClicked()
                }
            }

            // Play / Pause
            Item {
                implicitWidth: Math.round(28 * face._s)
                implicitHeight: Math.round(22 * face._s)
                opacity: (face.hasPlayer && face.canTogglePlaying) ? (playMouse.containsMouse ? 1.0 : 0.92) : 0.40
                scale: playMouse.pressed ? 0.90 : (playMouse.containsMouse ? 1.08 : 1.0)

                Canvas {
                    id: playCanvas
                    anchors.fill: parent
                    visible: !face._useShadow
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        ctx.strokeStyle = face.accentColor;
                        ctx.lineWidth = Math.max(1.5, 1.9 * face._s);
                        ctx.lineJoin = "round";
                        ctx.lineCap = "round";
                        if (face.isPlaying) {
                            // Two hollow outline pause bars
                            const barW = width * 0.17;
                            const barH = height * 0.66;
                            const topY = (height - barH) * 0.5;
                            ctx.strokeRect(width * 0.24, topY, barW, barH);
                            ctx.strokeRect(width * 0.59, topY, barW, barH);
                        } else {
                            // Hollow outline play triangle
                            const leftX = width * 0.28;
                            const rightX = width * 0.78;
                            const topY = height * 0.16;
                            const botY = height * 0.84;
                            ctx.beginPath();
                            ctx.moveTo(leftX, topY);
                            ctx.lineTo(rightX, height * 0.5);
                            ctx.lineTo(leftX, botY);
                            ctx.closePath();
                            ctx.stroke();
                        }
                    }
                }

                MultiEffect {
                    anchors.fill: playCanvas
                    source: playCanvas
                    visible: face._useShadow
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#b0000000"
                    shadowBlur: 0.35
                    shadowOpacity: 0.60
                    shadowVerticalOffset: 1
                }

                MouseArea {
                    id: playMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    enabled: face.hasPlayer && face.canTogglePlaying
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: face.playPauseClicked()
                }
            }

            // Next >>
            Item {
                implicitWidth: Math.round(28 * face._s)
                implicitHeight: Math.round(22 * face._s)
                opacity: (face.hasPlayer && face.canGoNext) ? (nextMouse.containsMouse ? 1.0 : 0.90) : 0.35
                scale: nextMouse.pressed ? 0.90 : (nextMouse.containsMouse ? 1.08 : 1.0)

                Canvas {
                    id: nextCanvas
                    anchors.fill: parent
                    visible: !face._useShadow
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        ctx.strokeStyle = face.accentColor;
                        ctx.lineWidth = Math.max(1.4, 1.8 * face._s);
                        ctx.lineJoin = "round";
                        ctx.lineCap = "round";
                        const cy = height * 0.5;
                        const th = height * 0.58;
                        const tw = width * 0.34;
                        // Two right-pointing outline triangles
                        for (let i = 0; i < 2; i++) {
                            const tipX = width * (i === 0 ? 0.50 : 0.84);
                            ctx.beginPath();
                            ctx.moveTo(tipX, cy);
                            ctx.lineTo(tipX - tw, cy - th * 0.5);
                            ctx.lineTo(tipX - tw, cy + th * 0.5);
                            ctx.closePath();
                            ctx.stroke();
                        }
                    }
                }

                MultiEffect {
                    anchors.fill: nextCanvas
                    source: nextCanvas
                    visible: face._useShadow
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#b0000000"
                    shadowBlur: 0.35
                    shadowOpacity: 0.60
                    shadowVerticalOffset: 1
                }

                MouseArea {
                    id: nextMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    enabled: face.hasPlayer && face.canGoNext
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: face.nextClicked()
                }
            }
        }
    }
}
