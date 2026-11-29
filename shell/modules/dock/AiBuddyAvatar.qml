pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Expressive Sidr AI squircle-robot companion with Coucou-style tactile squash-and-stretch
// springs, cursor-tracking pupils, poke/dizzy & happy greet reactions, sleeping Zzzs,
// and reducedMotion/potatoMode graceful fallback (original Sidr artwork & identity).
Item {
    id: buddy

    property string stateName: "idle" // "idle"|"thinking"|"tool"|"approval"|"done"|"error"|"sleeping"|"dizzy"
    property string toolName: ""
    property bool reducedMotion: Tokens.reducedMotion
    property real buddySize: 32
    property color accentColor: Tokens.accentMauve

    // Normalized cursor look vector (-1.0 .. 1.0) driven by dock/card pointer tracking
    property real lookX: 0.0
    property real lookY: 0.0
    property bool asleep: false
    property real busyLevel: 0.0 // 0.0 .. 1.0 machine vitals sweat/stress hint

    // Normalized tool category ("Terminal" | "Edit" | "Search" | "Web" | "")
    readonly property string normalizedToolBadge: {
        const raw = (buddy.toolName || "").trim().toLowerCase();
        if (raw === "") return "";
        if (/bash|sh|zsh|term|shell|run_shell|exec|cmd/.test(raw)) return "Terminal";
        if (/edit|write|patch|replace|create|format/.test(raw)) return "Edit";
        if (/web|fetch|url|browser|http|duckduck|curl/.test(raw)) return "Web";
        return "Search";
    }

    readonly property string effectiveState: {
        if (buddy.pokeDizzyActive && (buddy.stateName === "idle" || buddy.stateName === "done")) {
            return "dizzy";
        }
        if (buddy.asleep && buddy.stateName === "idle") {
            return "sleeping";
        }
        return buddy.stateName;
    }

    readonly property color stateTint: {
        const st = buddy.effectiveState;
        if (st === "approval") return Tokens.yellow;
        if (st === "error" || st === "dizzy") return Tokens.red;
        if (st === "done") return Tokens.green;
        if (st === "sleeping") return Tokens.accentLavender;
        if (st === "tool") {
            const badge = buddy.normalizedToolBadge;
            if (badge === "Terminal") return Tokens.green;
            if (badge === "Edit") return Tokens.peach;
            if (badge === "Web") return Tokens.teal;
            return Tokens.accentBlue;
        }
        return buddy.accentColor;
    }

    // Internal kinetic spring & expression state
    property real sx: 1.0
    property real sy: 1.0
    property real tiltDeg: 0.0
    property real breatheScale: 1.0
    property real bounceY: 0.0
    property real shakeX: 0.0
    property real eyeOffsetX: 0.0
    property real eyeOffsetY: 0.0
    property real blinkScale: 1.0
    property real waveAngle: 0.0
    property real waveDotPhase: 0.0
    property real auraPulse: 0.25
    property real dizzyPhase: 0.0
    property real zzzPhase: 0.0
    property real sweatPhase: 0.0

    // Transient emotes from tactile interactions (poke, slap, greet)
    property string eyeOverride: "" // "" | "line" | "happy" | "wink"
    property bool pokeDizzyActive: false
    property var _pokeTimestamps: []

    Behavior on sx {
        enabled: !buddy.reducedMotion
        SpringAnimation { spring: 6.2; damping: 0.44; epsilon: 0.005 }
    }
    Behavior on sy {
        enabled: !buddy.reducedMotion
        SpringAnimation { spring: 6.2; damping: 0.44; epsilon: 0.005 }
    }
    Behavior on tiltDeg {
        enabled: !buddy.reducedMotion
        SpringAnimation { spring: 4.5; damping: 0.50; epsilon: 0.1 }
    }
    Behavior on eyeOffsetX {
        enabled: !buddy.reducedMotion
        NumberAnimation { duration: 95; easing.type: Easing.OutCubic }
    }
    Behavior on eyeOffsetY {
        enabled: !buddy.reducedMotion
        NumberAnimation { duration: 95; easing.type: Easing.OutCubic }
    }

    implicitWidth: buddy.buddySize
    implicitHeight: buddy.buddySize

    function squash(widthStretch, heightSquash, tilt) {
        if (buddy.reducedMotion) return;
        buddy.sx = widthStretch !== undefined ? widthStretch : 1.20;
        buddy.sy = heightSquash !== undefined ? heightSquash : 0.80;
        if (tilt !== undefined) buddy.tiltDeg = tilt;
        squashRestoreTimer.restart();
    }

    function triggerGreet() {
        if (buddy.reducedMotion) return;
        buddy.eyeOverride = "happy";
        eyeOverrideClearTimer.interval = 950;
        eyeOverrideClearTimer.restart();
        greetHopAnim.restart();
    }

    function triggerPoke() {
        if (buddy.reducedMotion) return;
        const now = Date.now();
        const recent = buddy._pokeTimestamps.filter(ts => (now - ts) < 1700);
        recent.push(now);
        buddy._pokeTimestamps = recent;

        if (recent.length >= 3) {
            buddy._pokeTimestamps = [];
            buddy.pokeDizzyActive = true;
            buddy.squash(1.26, 0.74, (Math.random() > 0.5 ? 14 : -14));
            dizzyRecoverTimer.restart();
        } else {
            buddy.eyeOverride = "line";
            eyeOverrideClearTimer.interval = 820;
            eyeOverrideClearTimer.restart();
            buddy.squash(1.22, 0.78, (recent.length % 2 === 0 ? -9 : 9));
        }
        buddyCanvas.requestPaint();
    }

    onLookXChanged: {
        if (!buddy.reducedMotion && buddy.effectiveState === "idle") {
            buddy.eyeOffsetX = Math.max(-1.0, Math.min(1.0, buddy.lookX)) * 2.4;
            buddy.tiltDeg = Math.max(-1.0, Math.min(1.0, buddy.lookX)) * 5.0;
        }
    }

    onLookYChanged: {
        if (!buddy.reducedMotion && buddy.effectiveState === "idle") {
            buddy.eyeOffsetY = Math.max(-1.0, Math.min(1.0, buddy.lookY)) * 1.6;
        }
    }

    onEffectiveStateChanged: {
        if (buddy.reducedMotion) {
            buddy.bounceY = 0;
            buddy.shakeX = 0;
            buddy.eyeOffsetX = 0;
            buddy.eyeOffsetY = 0;
            buddy.blinkScale = 1.0;
            buddy.waveAngle = 0;
            buddy.breatheScale = 1.0;
            buddy.sx = 1.0;
            buddy.sy = 1.0;
            buddy.tiltDeg = 0.0;
            buddy.auraPulse = buddy.effectiveState === "approval" ? 0.55 : 0.25;
            buddyCanvas.requestPaint();
            return;
        }
        const st = buddy.effectiveState;
        if (st === "done") {
            buddy.squash(0.86, 1.18, 0);
            doneNodAnim.restart();
        } else if (st === "error") {
            buddy.squash(1.16, 0.86, 0);
            errorShakeAnim.restart();
        } else if (st === "approval") {
            buddy.squash(0.90, 1.12, -5);
        } else if (st === "sleeping") {
            buddy.eyeOffsetX = 0;
            buddy.eyeOffsetY = 0.8;
            buddy.tiltDeg = -6;
        } else if (st === "idle") {
            buddy.tiltDeg = 0;
        }
        buddyCanvas.requestPaint();
    }

    onReducedMotionChanged: buddyCanvas.requestPaint()
    onStateTintChanged: buddyCanvas.requestPaint()
    onToolNameChanged: buddyCanvas.requestPaint()
    onEyeOverrideChanged: buddyCanvas.requestPaint()
    onBusyLevelChanged: buddyCanvas.requestPaint()

    Timer {
        id: squashRestoreTimer
        interval: 130
        onTriggered: {
            buddy.sx = 1.0;
            buddy.sy = 1.0;
            if (buddy.effectiveState === "idle" && Math.abs(buddy.lookX) < 0.05) {
                buddy.tiltDeg = 0.0;
            }
        }
    }

    Timer {
        id: eyeOverrideClearTimer
        interval: 850
        onTriggered: buddy.eyeOverride = ""
    }

    Timer {
        id: dizzyRecoverTimer
        interval: 2300
        onTriggered: {
            buddy.pokeDizzyActive = false;
            buddy.tiltDeg = 0;
            buddy.squash(1.12, 0.90, 0);
        }
    }

    // Calm breathing in idle
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && (buddy.effectiveState === "idle" || buddy.effectiveState === "sleeping")
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "breatheScale"; to: 1.045; duration: 1550; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "breatheScale"; to: 0.975; duration: 1550; easing.type: Easing.InOutSine }
    }

    // Periodic natural blink + occasional cheeky wink in idle
    Timer {
        interval: 3600
        repeat: true
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "idle" && buddy.eyeOverride === ""
        onTriggered: blinkAnim.restart()
    }

    SequentialAnimation {
        id: blinkAnim
        NumberAnimation { target: buddy; property: "blinkScale"; to: 0.12; duration: 85; easing.type: Easing.InQuad }
        NumberAnimation { target: buddy; property: "blinkScale"; to: 1.0; duration: 110; easing.type: Easing.OutQuad }
    }

    // Greet hop (double click / drawer summon)
    SequentialAnimation {
        id: greetHopAnim
        NumberAnimation { target: buddy; property: "bounceY"; to: -5.0; duration: 140; easing.type: Easing.OutQuad }
        NumberAnimation { target: buddy; property: "bounceY"; to: 1.0; duration: 150; easing.type: Easing.InQuad }
        NumberAnimation { target: buddy; property: "bounceY"; to: 0.0; duration: 140; easing.type: Easing.OutBack }
    }

    // Kinetic bouncing & eye scanning while thinking
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "thinking"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "bounceY"; to: -2.6; duration: 270; easing.type: Easing.OutQuad }
        NumberAnimation { target: buddy; property: "bounceY"; to: 0.7; duration: 270; easing.type: Easing.InQuad }
    }

    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "thinking"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: -2.4; duration: 350; easing.type: Easing.InOutQuad }
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: 2.4; duration: 350; easing.type: Easing.InOutQuad }
    }

    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "thinking"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "waveDotPhase"; from: 0.0; to: 3.0; duration: 900 }
    }

    // Focused visor shimmer in tool execution
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "tool"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: 1.8; duration: 300; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "eyeOffsetX"; to: -1.8; duration: 300; easing.type: Easing.InOutSine }
    }

    // Waving alert arm & warm amber pulse in approval state
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "approval"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "waveAngle"; to: 1.05; duration: 250; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "waveAngle"; to: -0.65; duration: 250; easing.type: Easing.InOutSine }
    }

    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "approval"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "auraPulse"; to: 0.80; duration: 480; easing.type: Easing.InOutSine }
        NumberAnimation { target: buddy; property: "auraPulse"; to: 0.25; duration: 480; easing.type: Easing.InOutSine }
    }

    // Dizzy head swirl when poked rapidly
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "dizzy"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "dizzyPhase"; from: 0.0; to: 6.283; duration: 650 }
    }

    // Floating Zzz animation when sleeping
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.effectiveState === "sleeping"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "zzzPhase"; from: 0.0; to: 1.0; duration: 1800 }
    }

    // Busy vitals sweat drop loop when CPU/system load is high
    SequentialAnimation {
        running: buddy.visible && !buddy.reducedMotion && buddy.busyLevel > 0.65 && buddy.effectiveState !== "sleeping"
        loops: Animation.Infinite
        NumberAnimation { target: buddy; property: "sweatPhase"; from: 0.0; to: 1.0; duration: 950 }
    }

    // Celebratory spring nod for "done"
    SequentialAnimation {
        id: doneNodAnim
        NumberAnimation { target: buddy; property: "bounceY"; to: -4.2; duration: 150; easing.type: Easing.OutBack }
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

    onSxChanged: buddyCanvas.requestPaint()
    onSyChanged: buddyCanvas.requestPaint()
    onTiltDegChanged: buddyCanvas.requestPaint()
    onBreatheScaleChanged: buddyCanvas.requestPaint()
    onBounceYChanged: buddyCanvas.requestPaint()
    onShakeXChanged: buddyCanvas.requestPaint()
    onEyeOffsetXChanged: buddyCanvas.requestPaint()
    onEyeOffsetYChanged: buddyCanvas.requestPaint()
    onBlinkScaleChanged: buddyCanvas.requestPaint()
    onWaveAngleChanged: buddyCanvas.requestPaint()
    onWaveDotPhaseChanged: buddyCanvas.requestPaint()
    onAuraPulseChanged: buddyCanvas.requestPaint()
    onDizzyPhaseChanged: buddyCanvas.requestPaint()
    onZzzPhaseChanged: buddyCanvas.requestPaint()
    onSweatPhaseChanged: buddyCanvas.requestPaint()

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

            const st = buddy.effectiveState;
            const tint = buddy.stateTint;
            const cx = w / 2 + buddy.shakeX;
            const cy = h / 2 + buddy.bounceY + 1;
            const bScale = buddy.reducedMotion ? 1.0 : buddy.breatheScale;
            const sx = buddy.reducedMotion ? 1.0 : buddy.sx * bScale;
            const sy = buddy.reducedMotion ? 1.0 : buddy.sy * bScale;

            ctx.save();
            ctx.translate(cx, cy);
            if (!buddy.reducedMotion && buddy.tiltDeg !== 0.0) {
                ctx.rotate(buddy.tiltDeg * Math.PI / 180.0);
            }
            ctx.scale(sx, sy);

            const bodyW = w * 0.68;
            const bodyH = h * 0.56;
            const bx = -bodyW / 2;
            const by = -bodyH / 2 + 1;
            const rad = Math.max(4, bodyH * 0.34);

            // Outer ambient halo for approval / thinking / tool / dizzy
            if (st === "approval" || st === "thinking" || st === "tool" || st === "dizzy") {
                ctx.beginPath();
                ctx.roundedRect(bx - 2, by - 2, bodyW + 4, bodyH + 4, rad + 2, rad + 2);
                ctx.strokeStyle = Qt.rgba(tint.r, tint.g, tint.b, st === "approval" ? buddy.auraPulse : 0.42);
                ctx.lineWidth = st === "approval" ? 2.0 : 1.3;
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
            if (st === "approval") {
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

            // Frosted companion squircle shell
            ctx.beginPath();
            ctx.roundedRect(bx, by, bodyW, bodyH, rad, rad);
            ctx.fillStyle = Qt.rgba(Tokens.surface0.r, Tokens.surface0.g, Tokens.surface0.b, 0.94);
            ctx.fill();
            ctx.strokeStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.90);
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

            // Cursor-tracked pupil offset clamped inside visor
            const ox = buddy.reducedMotion ? 0 : buddy.eyeOffsetX;
            const oy = buddy.reducedMotion ? 0 : buddy.eyeOffsetY;
            const exLeft = ox - vw * 0.21;
            const exRight = ox + vw * 0.21;
            const ey = vy + vh * 0.48 + oy;

            const eyeMode = buddy.eyeOverride !== "" ? buddy.eyeOverride : st;

            if (eyeMode === "done" || eyeMode === "happy") {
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
            } else if (eyeMode === "error") {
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
            } else if (eyeMode === "dizzy") {
                // Rotating spiral/ring eyes when poked 3x quickly
                const dOff = Math.cos(buddy.dizzyPhase) * 1.4;
                const dOffY = Math.sin(buddy.dizzyPhase) * 1.4;
                const dr = Math.max(1.6, vw * 0.09);
                ctx.strokeStyle = Tokens.red;
                ctx.lineWidth = Math.max(1.3, w * 0.045);
                ctx.beginPath();
                ctx.arc(exLeft + dOff, ey + dOffY, dr, 0, Math.PI * 1.5);
                ctx.stroke();
                ctx.beginPath();
                ctx.arc(exRight - dOff, ey - dOffY, dr, 0, Math.PI * 1.5);
                ctx.stroke();
            } else if (eyeMode === "line" || eyeMode === "sleeping") {
                // Annoyed flat line or cozy sleeping slit eyelids
                ctx.strokeStyle = tint;
                ctx.lineWidth = Math.max(1.6, w * 0.055);
                ctx.lineCap = "round";
                const lw = vw * 0.12;
                ctx.beginPath();
                ctx.moveTo(exLeft - lw, ey); ctx.lineTo(exLeft + lw, ey);
                ctx.moveTo(exRight - lw, ey); ctx.lineTo(exRight + lw, ey);
                ctx.stroke();
            } else if (eyeMode === "tool") {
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
                // Idle / Thinking / Approval outer eye capsules + bright cursor-tracking pupils
                const ew = Math.max(2.6, vw * 0.17);
                const ehBase = Math.max(3.2, vh * 0.40);
                const eh = Math.max(1.2, ehBase * (st === "idle" ? buddy.blinkScale : 1.0));
                ctx.fillStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.32);
                ctx.beginPath();
                ctx.roundedRect(exLeft - ew / 2, ey - eh / 2, ew, eh, ew / 2, ew / 2);
                ctx.roundedRect(exRight - ew / 2, ey - eh / 2, ew, eh, ew / 2, ew / 2);
                ctx.fill();

                // Crisp bright pupil highlights inside eye capsules
                const pw = Math.max(1.4, ew * 0.62);
                const ph = Math.max(1.0, eh * 0.68);
                ctx.fillStyle = tint;
                ctx.beginPath();
                ctx.roundedRect(exLeft - pw / 2 + ox * 0.25, ey - ph / 2 + oy * 0.25, pw, ph, pw / 2, pw / 2);
                ctx.roundedRect(exRight - pw / 2 + ox * 0.25, ey - ph / 2 + oy * 0.25, pw, ph, pw / 2, pw / 2);
                ctx.fill();

                // Subtle thinking waveform dots under visor eyes
                if (st === "thinking") {
                    for (let d = 0; d < 3; d++) {
                        const dx = (d - 1) * (vw * 0.18);
                        const activeDot = !buddy.reducedMotion && Math.floor(buddy.waveDotPhase) === d;
                        ctx.beginPath();
                        ctx.arc(dx, vy + vh * 0.82, activeDot ? 1.5 : 1.0, 0, Math.PI * 2);
                        ctx.fillStyle = activeDot ? tint : Qt.rgba(tint.r, tint.g, tint.b, 0.35);
                        ctx.fill();
                    }
                }
            }

            // Busy vitals sweat drop when load is high
            if (!buddy.reducedMotion && buddy.busyLevel > 0.65 && st !== "sleeping") {
                const dy = -bodyH * 0.35 + buddy.sweatPhase * (bodyH * 0.55);
                const alpha = 1.0 - buddy.sweatPhase;
                ctx.beginPath();
                ctx.arc(bx - 1.5, dy, Math.max(1.2, w * 0.045), 0, Math.PI * 2);
                ctx.fillStyle = Qt.rgba(Tokens.teal.r, Tokens.teal.g, Tokens.teal.b, alpha * 0.9);
                ctx.fill();
            }

            // Floating Zzz when sleeping
            if (st === "sleeping") {
                const zp = buddy.reducedMotion ? 0.35 : buddy.zzzPhase;
                ctx.fillStyle = Qt.rgba(Tokens.accentLavender.r, Tokens.accentLavender.g, Tokens.accentLavender.b, Math.max(0.15, 1.0 - zp * 0.8));
                ctx.font = "bold " + Math.max(6, Math.round(w * 0.20)) + "px sans-serif";
                ctx.fillText("z", bx + bodyW * 0.72, by - 1 - zp * 5);
            }

            ctx.restore();
        }
    }
}
