pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Coucou-inspired expressive QML Canvas companion avatar with 5 kinetic states
// ("idle" | "thinking" | "tool" | "approval" | "done" | "error") and reducedMotion fallback.
Item {
    id: buddy

    property string stateName: "idle"
    property string toolName: ""
    property bool reducedMotion: Tokens.reducedMotion
    property real buddySize: 32
    property color accentColor: Tokens.accentMauve

    // Normalized Coucou tool category ("Terminal" | "Edit" | "Search" | "Web" | "")
    readonly property string normalizedToolBadge: {
        const raw = (buddy.toolName || "").trim().toLowerCase();
        if (raw === "") return "";
        if (/bash|sh|zsh|term|shell|run_shell|exec|cmd/.test(raw)) return "Terminal";
        if (/edit|write|patch|replace|create|format/.test(raw)) return "Edit";
        if (/web|fetch|url|browser|http|duckduck|curl/.test(raw)) return "Web";
        return "Search";
    }

    readonly property color stateTint: {
        if (buddy.stateName === "approval") return Tokens.yellow;
        if (buddy.stateName === "error") return Tokens.red;
        if (buddy.stateName === "done") return Tokens.green;
        if (buddy.stateName === "tool") {
            const badge = buddy.normalizedToolBadge;
            if (badge === "Terminal") return Tokens.green;
            if (badge === "Edit") return Tokens.peach;
            if (badge === "Web") return Tokens.teal;
            return Tokens.accentBlue;
        }
        return buddy.accentColor;
    }

    // Internal kinetic animation properties
    property real breatheScale: 1.0
    property real bounceY: 0.0
    property real shakeX: 0.0
    property real eyeOffsetX: 0.0
    property real blinkScale: 1.0
    property real waveAngle: 0.0
    property real waveDotPhase: 0.0
    property real auraPulse: 0.25

    implicitWidth: buddy.buddySize
    implicitHeight: buddy.buddySize

    onStateNameChanged: {
        if (buddy.reducedMotion) {
            buddy.bounceY = 0;
            buddy.shakeX = 0;
            buddy.eyeOffsetX = 0;
            buddy.blinkScale = 1.0;
            buddy.waveAngle = 0;
            buddy.breatheScale = 1.0;
            buddy.auraPulse = buddy.stateName === "approval" ? 0.55 : 0.25;
            buddyCanvas.requestPaint();
            return;
        }
        if (buddy.stateName === "done") {
            doneNodAnim.restart();
        } else if (buddy.stateName === "error") {
            errorShakeAnim.restart();
        }
        buddyCanvas.requestPaint();
    }

    onReducedMotionChanged: buddyCanvas.requestPaint()
    onStateTintChanged: buddyCanvas.requestPaint()
    onToolNameChanged: buddyCanvas.requestPaint()

    // Calm breathing in idle
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "idle"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "breatheScale"; to: 1.05; duration: 1500; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "breatheScale"; to: 0.98; duration: 1500; easing.type: Easing.InOutSine }
    }

    // Periodic natural blink in idle
    Timer {
        interval: 3800
        repeat: true
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "idle"
        onTriggered: blinkAnim.restart()
    }

    SequentialAnimation {
        id: blinkAnim
        NumberAnimation { target: buddy; property: "blinkScale"; to: 0.12; duration: 85; easing.type: Easing.InQuad }
        NumberAnimation { target: buddy; property: "blinkScale"; to: 1.0; duration: 110; easing.type: Easing.OutQuad }
    }

    // Kinetic bouncing & eye scanning while thinking
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "thinking"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "bounceY"; to: -2.4; duration: 280; easing.type: Easing.OutQuad }
        NumberAnimation { target: buddy; property: "bounceY"; to: 0.6; duration: 280; easing.type: Easing.InQuad }
    }

    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "thinking"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: -2.2; duration: 360; easing.type: Easing.InOutQuad }
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: 2.2; duration: 360; easing.type: Easing.InOutQuad }
    }

    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "thinking"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "waveDotPhase"; from: 0.0; to: 3.0; duration: 900 }
    }

    // Focused visor shimmer in tool execution
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "tool"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: 1.5; duration: 320; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: -1.5; duration: 320; easing.type: Easing.InOutSine }
    }

    // Waving alert arm & warm amber pulse in approval state
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "approval"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "waveAngle"; to: 1.0; duration: 260; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "waveAngle"; to: -0.6; duration: 260; easing.type: Easing.InOutSine }
    }

    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.stateName === "approval"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "auraPulse"; to: 0.78; duration: 480; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "auraPulse"; to: 0.25; duration: 480; easing.type: Easing.InOutSine }
    }

    // Celebratory spring nod for "done"
    SequentialAnimation {
        id: doneNodAnim
        NumberAnimation { target: buddy; property: "bounceY"; to: -4.0; duration: 150; easing.type: Easing.OutBack }
        NumberAnimation { target: buddy; property: "bounceY"; to: 0.0; duration: 220; easing.type: Easing.OutBounce }
    }

    // Crisp horizontal shake for "error"
    SequentialAnimation {
        id: errorShakeAnim
        NumberAnimation { target: buddy; property: "shakeX"; to: -3.5; duration: 60 }
        NumberAnimation { target: buddy; property: "shakeX"; to: 3.5; duration: 60 }
        NumberAnimation { target: buddy; property: "shakeX"; to: -2.0; duration: 55 }
        NumberAnimation { target: buddy; property: "shakeX"; to: 0.0; duration: 75; easing.type: Easing.OutQuad }
    }

    onBreatheScaleChanged: buddyCanvas.requestPaint()
    onBounceYChanged: buddyCanvas.requestPaint()
    onShakeXChanged: buddyCanvas.requestPaint()
    onEyeOffsetXChanged: buddyCanvas.requestPaint()
    onBlinkScaleChanged: buddyCanvas.requestPaint()
    onWaveAngleChanged: buddyCanvas.requestPaint()
    onWaveDotPhaseChanged: buddyCanvas.requestPaint()
    onAuraPulseChanged: buddyCanvas.requestPaint()

    Canvas {
        id: buddyCanvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d");
            const w = width;
            const h = height;
            ctx.clearRect(0, 0, w, h);
            if (w <= 4 || h <= 4) return;

            const tint = buddy.stateTint;
            const cx = w / 2 + buddy.shakeX;
            const cy = h / 2 + buddy.bounceY + 1;
            const sc = buddy.reducedMotion ? 1.0 : buddy.breatheScale;

            ctx.save();
            ctx.translate(cx, cy);
            ctx.scale(sc, sc);

            const bodyW = w * 0.68;
            const bodyH = h * 0.56;
            const bx = -bodyW / 2;
            const by = -bodyH / 2 + 1;
            const rad = Math.max(4, bodyH * 0.34);

            // Outer ambient halo for approval/thinking/tool
            if (buddy.stateName === "approval" || buddy.stateName === "thinking" || buddy.stateName === "tool") {
                ctx.beginPath();
                ctx.roundedRect(bx - 2, by - 2, bodyW + 4, bodyH + 4, rad + 2, rad + 2);
                ctx.strokeStyle = Qt.rgba(tint.r, tint.g, tint.b, buddy.stateName === "approval" ? buddy.auraPulse : 0.42);
                ctx.lineWidth = buddy.stateName === "approval" ? 2.0 : 1.3;
                ctx.stroke();
            }

            // Little antenna stem + glowing bulb
            ctx.beginPath();
            ctx.moveTo(0, by);
            ctx.lineTo(0, by - h * 0.12);
            ctx.strokeStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.85);
            ctx.lineWidth = Math.max(1.4, w * 0.05);
            ctx.stroke();

            ctx.beginPath();
            ctx.arc(0, by - h * 0.14, Math.max(1.8, w * 0.068), 0, Math.PI * 2);
            ctx.fillStyle = tint;
            ctx.fill();

            // Waving arm on "approval" posture
            if (buddy.stateName === "approval") {
                ctx.save();
                ctx.translate(bx + bodyW - 1, by + bodyH * 0.45);
                ctx.rotate(-0.65 + buddy.waveAngle * 0.35);
                ctx.beginPath();
                ctx.moveTo(0, 0);
                ctx.lineTo(w * 0.16, -h * 0.16);
                ctx.strokeStyle = Tokens.yellow;
                ctx.lineWidth = Math.max(2.0, w * 0.075);
                ctx.lineCap = "round";
                ctx.stroke();
                ctx.restore();
            } else {
                // Cute side ear nubs
                ctx.fillStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.72);
                ctx.beginPath();
                ctx.roundedRect(bx - w * 0.07, by + bodyH * 0.30, w * 0.07, bodyH * 0.40, 2, 2);
                ctx.roundedRect(bx + bodyW, by + bodyH * 0.30, w * 0.07, bodyH * 0.40, 2, 2);
                ctx.fill();
            }

            // Frosted companion head shell
            ctx.beginPath();
            ctx.roundedRect(bx, by, bodyW, bodyH, rad, rad);
            ctx.fillStyle = Qt.rgba(Tokens.surface0.r, Tokens.surface0.g, Tokens.surface0.b, 0.92);
            ctx.fill();
            ctx.strokeStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.88);
            ctx.lineWidth = Math.max(1.4, w * 0.05);
            ctx.stroke();

            // Dark inner visor cutout
            const vx = bx + bodyW * 0.12;
            const vy = by + bodyH * 0.17;
            const vw = bodyW * 0.76;
            const vh = bodyH * 0.66;
            ctx.beginPath();
            ctx.roundedRect(vx, vy, vw, vh, Math.max(3, rad * 0.55), Math.max(3, rad * 0.55));
            ctx.fillStyle = "#11111b";
            ctx.fill();

            // Eyes / Expression inside visor
            const exLeft = (buddy.reducedMotion ? 0 : buddy.eyeOffsetX) - vw * 0.20;
            const exRight = (buddy.reducedMotion ? 0 : buddy.eyeOffsetX) + vw * 0.20;
            const ey = vy + vh * 0.48;

            if (buddy.stateName === "done") {
                // Celebratory ^ ^ happy eyes
                ctx.strokeStyle = Tokens.green;
                ctx.lineWidth = Math.max(1.6, w * 0.06);
                ctx.lineCap = "round";
                ctx.beginPath();
                ctx.moveTo(exLeft - vw * 0.11, ey + 1.2);
                ctx.lineTo(exLeft, ey - 2.0);
                ctx.lineTo(exLeft + vw * 0.11, ey + 1.2);
                ctx.moveTo(exRight - vw * 0.11, ey + 1.2);
                ctx.lineTo(exRight, ey - 2.0);
                ctx.lineTo(exRight + vw * 0.11, ey + 1.2);
                ctx.stroke();
            } else if (buddy.stateName === "error") {
                // Crisp X X eyes on error
                ctx.strokeStyle = Tokens.red;
                ctx.lineWidth = Math.max(1.5, w * 0.055);
                ctx.lineCap = "round";
                const xr = Math.max(1.8, vw * 0.09);
                ctx.beginPath();
                ctx.moveTo(exLeft - xr, ey - xr); ctx.lineTo(exLeft + xr, ey + xr);
                ctx.moveTo(exLeft + xr, ey - xr); ctx.lineTo(exLeft - xr, ey + xr);
                ctx.moveTo(exRight - xr, ey - xr); ctx.lineTo(exRight + xr, ey + xr);
                ctx.moveTo(exRight + xr, ey - xr); ctx.lineTo(exRight - xr, ey + xr);
                ctx.stroke();
            } else if (buddy.stateName === "tool") {
                // Focused glowing visor bar + scanner dot
                ctx.fillStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.24);
                ctx.fillRect(vx + 2, ey - vh * 0.18, vw - 4, vh * 0.36);
                ctx.fillStyle = tint;
                const ew = Math.max(2.6, vw * 0.18);
                const eh = Math.max(2.2, vh * 0.22);
                ctx.beginPath();
                ctx.roundedRect(exLeft - ew / 2, ey - eh / 2, ew, eh, 1.5, 1.5);
                ctx.roundedRect(exRight - ew / 2, ey - eh / 2, ew, eh, 1.5, 1.5);
                ctx.fill();
            } else {
                // Idle / Thinking / Approval rounded expressive eyes
                const ew = Math.max(2.2, vw * 0.14);
                const ehBase = Math.max(2.8, vh * 0.36);
                const eh = Math.max(1.2, ehBase * (buddy.stateName === "idle" ? buddy.blinkScale : 1.0));
                ctx.fillStyle = tint;
                ctx.beginPath();
                ctx.roundedRect(exLeft - ew / 2, ey - eh / 2, ew, eh, ew / 2, ew / 2);
                ctx.roundedRect(exRight - ew / 2, ey - eh / 2, ew, eh, ew / 2, ew / 2);
                ctx.fill();

                // Subtle thinking waveform dots under visor eyes
                if (buddy.stateName === "thinking") {
                    for (let d = 0; d < 3; d++) {
                        const dx = (d - 1) * (vw * 0.18);
                        const activeDot = !buddy.reducedMotion && Math.floor(buddy.waveDotPhase) === d;
                        ctx.beginPath();
                        ctx.arc(dx, vy + vh * 0.80, activeDot ? 1.5 : 1.0, 0, Math.PI * 2);
                        ctx.fillStyle = activeDot ? tint : Qt.rgba(tint.r, tint.g, tint.b, 0.35);
                        ctx.fill();
                    }
                }
            }

            ctx.restore();
        }
    }
}
